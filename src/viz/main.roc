## Stride — the viz suite's window over ~/.stride/db.sqlite, read
## at launch. The modules beside this file carry the parts: Theme (geometry +
## palette), Db (every query and its types), Ui (the Model), one module per
## view, and beside a view the input and update its frame runs (Update<View>,
## and UpdateCoach for the coach panel). Load reads the database into the
## model; Directive holds what the bus accepts and refuses, and its
## view_basename enumerates the views, which Chrome's nav orders; Captures,
## Still and Frame hold the capture, still-window and clock rules. This file
## owns the app contract and its wiring: the platform pin and the grants,
## Model/Msg, init!, the tasks, update!, which folds the tasks' answers in,
## runs each view's step and spawns the tasks they ask for, and render!.
##
## The header names no compiler, and neither does roc-ray: the window builds on
## the repo's one compiler pin, the same release the engine builds on. It names
## the http package roc-ray's requests and responses are written in, and the
## net package the street map's tile fetches go through, handed roc-ray's
## send function.
app [Model, program] { core: "../core/package.roc", http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst", map: "../map/package.roc", net: "../net/package.roc", rr: platform "https://github.com/lukewilliamboswell/roc-ray/releases/download/0.15.0-rc.1/default-57XMBNWkMbrJugagk7AmwncFSxomvjf2SpJX8uhtQkym.tar.zst" }

import rr.App
import rr.Assets
import rr.Camera
import rr.Color
import rr.Draw
import rr.Files
import rr.Mouse
import rr.Shader
import rr.Sqlite
import rr.Task
import rr.Text
import rr.Texture
import rr.Time
import rr.Window
import core.Bus
import core.Series
import core.Units
import Platform
import net.Client
import http.Response
import map.Mvt
import map.Tiles
import Board
import Heat
import Health
import Map
import Motion
import Pane
import Plan
import Ramp
import Zones
import Table
import Curve
import Career
import Chrome
import Days
import Weeks
import Db
import DbTrace
import LiftFacts
import LiftPage
import LiftPicks
import Strength
import Sync
import DisplayScale
import Hud
import Labels
import Glyphs
import Agent
import Scene
import Segmented
import Settings
import Theme
import Term
import TermKeys
import TermView
import Trace
import StateCareer
import StateHealth
import StateCoach
import StateLifts
import StateCurve
import StateMap
import StatePlan
import StateSettings
import StateTrace
import Ui
import Captures
import Directive
import Frame
import Load
import Still
import UpdateBoard
import UpdateCoach
import UpdateCurve
import UpdateLifts
import UpdateDemo
import DemoCatalog
import DemoData
import DemoDraw
import LiftStage
import UpdateList
import UpdateLists
import UpdateMap
import UpdateSettings
import UpdateTrace

Model : Ui.Model

program = { init!, update!, render! }

# What the window may touch, declared in the source the way this platform
# requires. The athlete's own directory is the one grant that cannot be
# written here as a literal: it lives under a home directory known only at
# run time, and a declaration is decided from the text of the path. So the
# launcher resolves it and passes it as the first argument, and the config is
# built from argv. Launched without one, the window still opens — it declares
# nothing beyond the launch directory, the programs, the tile origin, the
# helper's loopback ports and the clipboard's read, and says on its face that
# it has no database.
#
# The launch-directory grant is read-only: for `just viz` that is the checkout
# (the dev-run img), and for the packaged launchers, which change to the home
# directory before they exec, it is the athlete's home.
# The engine is named exactly, and `sh` beside it for the one script that asks
# `date` for the zone offset under the configured timezone; the same `sh`
# reports the working directory a capture's path is reported under, asks
# `uname` which system the window runs on (Platform.system!), which decides the
# coach's paste chord and which program answers the coach terminal's
# questions, reads that terminal's token and nonces from /dev/urandom, asks
# `command -v` whether the PATH holds stride-term (Term) and which of Claude
# Code, Codex and Antigravity it holds (Agent). `powershell` asks Windows for
# that offset where the tz database is absent (core.Platform), and asks the
# coach terminal's questions on Windows, which has no `sh` of its own: the
# token and nonces from Windows' random number generator, and stride-term
# and the agents
# from `Get-Command`. roc-ray names no operating system to grant by, so both
# programs are declared on every system, and the window runs `powershell`
# only when `sh` yields no offset for a name CLDR maps to a Windows zone, or
# when `uname` names Windows or there is no `sh` to run. stride-term, the
# coach terminal's helper (ADR 0027), is declared twice: by name, which the
# PATH resolves and which a package's launcher points at the package's own
# helper, and as the build `just term` leaves in a dev checkout, which the
# launch directory holds and which runs only when the PATH holds no
# stride-term (Term.helper_choice); Windows runs either name's .exe. The
# window runs it, and asks the PATH for an agent, only while the coach
# panel's flag is on. The agent itself is the helper's child on its
# terminal, never the window's, so no grant names it. The clipboard is read
# only on the coach's paste chord, which only the flag's panel takes, and
# never written. Captures need no grant: the platform writes them beneath the
# configured output directory, `capture_dir`, relative to the working
# directory. The one HTTP origin is OpenFreeMap's, which serves the street
# map's TileJSON and its tiles (Tiles); a redirect to any other origin is
# refused. The window's TCP connections go only to the sixteen loopback
# ports stride-term may serve the terminal on (Term.ports), each granted by
# its address and port rather than by TcpLoopback, which would grant every
# port on the machine: the helper listens on the first of them free and
# names it in its session file, so two windows or test runs on one machine
# never ask for the same port, and no address off this machine is granted.
stride_dir_of : List(Str) -> Str
stride_dir_of = |args| match List.get(args, 1) {
	Ok(a) => a
	Err(_) => ""
}

# the directory the window was launched from, as the launcher passed it
# second, read in init! (the one place argv may be read). It is the model's
# cwd until load asks `pwd` for the real working directory, and stays the
# cwd if that fails; "" when the launcher passed none
launch_dir_of : List(Str) -> Str
launch_dir_of = |args| match List.get(args, 2) {
	Ok(a) => a
	Err(_) => ""
}

# The one environment variable the window reads, in init!, the only phase
# roc-ray reads one in: set to 1, the window runs still (Ui.Model's `still`),
# as tools/viz-shapes.sh and tools/viz-pane.sh start it. The launchers exec
# the window with their own environment, so the variable reaches it through
# a package's launcher as through a bare binary.
still_var : Str
still_var = "STRIDE_VIZ_STILL"

config_for_args : List(Str) -> App.Config
config_for_args = |args| {
	dir = stride_dir_of(args)
	fixed = List.join([
		[WorkingDirectory(ReadOnly), Command("stride")],
		List.map(Platform.programs, |prog| Command(prog)),
		[
			HttpOrigin("https://tiles.openfreemap.org"),
			Command("stride-term"),
			Command("term/zig-out/bin/stride-term"),
		],
		List.map(Term.ports, |port| TcpConnect(Term.address_of(port))),
		[
			ClipboardRead,
			EnvVar(still_var),
		],
	])
	{
		title: "Stride",
		size: { width: Theme.win_w, height: Theme.win_h },
		frame_pacing: Capped(60),
		resizing: Resizable,
		# four-sample anti-aliasing on the window's own framebuffer, where the
		# driver grants it; a driver that refuses it draws the same frame with
		# hard edges. The map and the glow render into textures first, which
		# stay single-sampled either way.
		antialiasing: PreferMsaa4x,
		# ESC is handled by update!, not by raylib's own exit key: quitting first
		# clears the focus row so a coach never reads a closed window as live, and
		# only a frame the window drives can spawn that write before it exits
		exit_key: NoExitKey,
		min_size: AtLeast({ width: DisplayScale.min_width, height: DisplayScale.min_height }),
		output_dir: Captures.capture_dir,
		permissions: List.join([fixed, if (dir == "") [] else [Directory({ path: dir, mode: ReadWrite })], if (demo_arg_of(args) == "") [] else [Directory({ path: demo_arg_of(args), mode: ReadOnly })]]),
	}
}

# the launcher's two arguments land where the loaders read them, and the
# config grants exactly the facilities the window uses: the athlete's
# directory read-write, the launch directory read-only, the five programs,
# the system's by the very names Platform runs and stride-term by both
# names Term runs it by, the tile origin, whose URL is the one Tiles fetches
# from, a TCP connection to each of the sixteen loopback ports Term may
# reach and to no other port, the clipboard's read and not its write, and
# the one environment variable that starts the window still, and the
# demo library's folder read-only when a launcher names one: twenty-six,
# twenty-five launched with no directory, twenty-seven with a library
expect {
	args = ["stride-viz", "/h/.stride", "/h"]
	p = config_for_args(args).permissions
	stride_dir_of(args) == "/h/.stride" and launch_dir_of(args) == "/h"
		and stride_dir_of(["stride-viz"]) == "" and launch_dir_of(["stride-viz", "/h/.stride"]) == ""
		and List.contains(p, Command("stride")) and List.all(Platform.programs, |prog| List.contains(p, Command(prog)))
		and List.contains(p, Directory({ path: "/h/.stride", mode: ReadWrite })) and List.contains(p, WorkingDirectory(ReadOnly))
		and List.contains(p, HttpOrigin("https://tiles.openfreemap.org")) and Tiles.origin_url == "https://tiles.openfreemap.org"
		and List.contains(p, Command(Term.helper)) and List.contains(p, Command(Term.dev_helper)) and Term.helper == "stride-term" and Term.dev_helper == "term/zig-out/bin/stride-term"
		and List.len(Term.ports) == 16 and List.all(Term.ports, |port| List.contains(p, TcpConnect(Term.address_of(port)))) and !(List.contains(p, TcpConnect({ host: "127.0.0.1", port: 47837 }))) and !(List.contains(p, TcpConnect({ host: "127.0.0.1", port: 47820 }))) and !(List.contains(p, TcpLoopback)) and !(List.contains(p, TcpAny))
		and List.contains(p, ClipboardRead) and !(List.contains(p, ClipboardWrite))
		and List.contains(p, EnvVar("STRIDE_VIZ_STILL")) and still_var == "STRIDE_VIZ_STILL"
		and List.len(p) == 26 and List.len(config_for_args(["stride-viz"]).permissions) == 25
		and List.contains(config_for_args(List.append(args, "--demo=/a/demo/data")).permissions, Directory({ path: "/a/demo/data", mode: ReadOnly }))
		and List.len(config_for_args(List.append(args, "--demo=/a/demo/data")).permissions) == 27
}

# the path a capture reports is the working directory joined to the very
# output dir the platform is configured with, so the two cannot name
# different directories
expect {
	out = config_for_args(["stride-viz", "/h/.stride", "/elsewhere"]).output_dir
	Captures.capture_path("/w", "form-board.png") == Str.concat("/w/", Str.concat(out, "/form-board.png"))
		and Captures.capture_path("", "form-board.png") == Str.concat(out, "/form-board.png")
}

init! : App.Init(Model, [FontUnavailable, ResourceLimit])
init! = App.init_for_args(
	config_for_args,
	|io| {
		args = io.read_args!()
		if List.contains(args, "--check-demo") {
			return Err(Exit(check_demo!(io, demo_dir_of(args))))
		}
		still = still_of(io.environment().read!(still_var))
		# the boot builds every face the window draws in, so a face that does
		# not decode stops the window here, naming it, before the first frame
		match Load.load_model!({ io, dir: stride_dir_of(args) }, launch_dir_of(args), 90, "", Bool.True) {
			Ok(m) => Ok({ ..m, still, lifts: { ..m.lifts, demo: { ..m.lifts.demo, dir: demo_arg_of(args) } }, coach: { ..m.coach, typing: { ..m.coach.typing, paste_from: UpdateCoach.paste_from!(io, args), script: UpdateCoach.pointer_script_of(args) } } })
			Err(FaceUnreadable(name)) => {
				_ = io.stderr().line!(Glyphs.unreadable(name))
				Err(Exit(1))
			}
			Err(FontUnavailable) => Err(FontUnavailable)
			Err(ResourceLimit) => Err(ResourceLimit)
		}
	},
)

# the variable's answer: still only when it reads exactly 1, so an unset,
# empty or other value, or a read the host refuses, runs the window live
still_of : Try(Str, [NotFound, PermissionDenied]) -> Bool
still_of = |read|
	match read {
		Ok(v) => v == "1"
		Err(_) => Bool.False
	}

expect still_of(Ok("1")) and !(still_of(Ok("0"))) and !(still_of(Ok(""))) and !(still_of(Err(NotFound))) and !(still_of(Err(PermissionDenied)))

# The offscreen pipeline for the glow pass: a window-sized framebuffer, a
# 25-tap bloom shader compiled from source (no asset to ship), and its two
# resolution uniforms. Any refusal degrades to Unavailable, and the window
# then draws without the glow.
glow_frag : Str
glow_frag = Str.join_with(
	[
		"#version 330",
		"in vec2 fragTexCoord;",
		"in vec4 fragColor;",
		"uniform sampler2D texture0;",
		"uniform float res_x;",
		"uniform float res_y;",
		"out vec4 finalColor;",
		"void main() {",
		"    vec2 px = vec2(2.0 / res_x, 2.0 / res_y);",
		"    vec3 sum = vec3(0.0);",
		"    for (int i = -2; i <= 2; i++) {",
		"        for (int j = -2; j <= 2; j++) {",
		"            vec3 c = texture(texture0, fragTexCoord + vec2(float(i), float(j)) * px).rgb;",
		"            float l = dot(c, vec3(0.299, 0.587, 0.114));",
		"            sum += c * step(0.22, l) * (1.0 - smoothstep(0.68, 0.82, l));",
		"        }",
		"    }",
		"    finalColor = vec4(sum / 25.0 * 0.40, 1.0);",
		"}",
	],
	"\n",
)

build_glow! : { w : F32, h : F32 } => [Unbuilt, Unavailable({ gw : F32, gh : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ res_x : F32, res_y : F32 }), gw : F32, gh : F32 })]
build_glow! = |win|
	# a size that will not convert cleanly is a size we refuse to guess at -
	# the pass exists only window-sized, so failure here degrades like any
	# other refusal instead of allocating a wrong-sized target
	match (F32.round_to_u64_try(win.w), F32.round_to_u64_try(win.h)) {
		(Ok(wu), Ok(hu)) =>
			match (U64.to_i32_try(wu), U64.to_i32_try(hu)) {
				(Ok(wi), Ok(hi)) =>
					match Draw.RenderTexture.load!({ width: wi, height: hi }) {
						Err(_) => Unavailable({ gw: win.w, gh: win.h })
						Ok(rt) =>
							match Shader.compile!(Fragment(glow_frag), { res_x: win.w, res_y: win.h }) {
								Err(_) => Unavailable({ gw: win.w, gh: win.h })
								Ok(shader) => Ready({ rt, shader, gw: win.w, gh: win.h })
							}
					}
				_ => Unavailable({ gw: win.w, gh: win.h })
			}
		_ => Unavailable({ gw: win.w, gh: win.h })
	}

# An offscreen target of the given pixels, for the map's picture and
# heat's texture. A refusal is remembered at its size, and the view then
# draws every line straight to the frame.
build_map_rt! : { w : F32, h : F32 } => [NoTarget, Refused({ w : F32, h : F32 }), Target({ rt : Draw.RenderTexture, w : F32, h : F32 })]
build_map_rt! = |px|
	match (F32.round_to_u64_try(px.w), F32.round_to_u64_try(px.h)) {
		(Ok(wu), Ok(hu)) =>
			match (U64.to_i32_try(wu), U64.to_i32_try(hu)) {
				(Ok(wi), Ok(hi)) =>
					match Draw.RenderTexture.load!({ width: wi, height: hi }) {
						Ok(rt) => Target({ rt, w: px.w, h: px.h })
						Err(_) => Refused({ w: px.w, h: px.h })
					}
				_ => Refused({ w: px.w, h: px.h })
			}
		_ => Refused({ w: px.w, h: px.h })
	}

# The lift demo's picture: the body box's pixels times the display's scale,
# so it has the framebuffer's own pixels, and twice that across and down
# while the picture stays under demo_most pixels in all, sampled bilinearly
# where it is laid into the box, so each pixel shown is the mean of four
# drawn and the body's edges are smooth. Keyed by the box's size in window
# pixels, which is what a resize changes.
demo_most : F32
demo_most = 16000000

demo_ss : { w : F32, h : F32 }, { x : F32, y : F32 } -> F32
demo_ss = |px, dpi| {
	real = px.w * dpi.x * px.h * dpi.y
	if (real <= 0.0) 1.0 else F32.max(1.0, F32.min(2.0, F32.sqrt(demo_most / real)))
}

expect demo_ss({ w: 1000, h: 900 }, { x: 2, y: 2 }) == 2.0
expect demo_ss({ w: 3000, h: 2000 }, { x: 2, y: 2 }) == 1.0
expect demo_ss({ w: 0, h: 0 }, { x: 1, y: 1 }) == 1.0

build_demo_rt! = |px, dpi| {
	k = demo_ss(px, dpi)
	match (F32.round_to_u64_try(px.w * dpi.x * k), F32.round_to_u64_try(px.h * dpi.y * k)) {
		(Ok(wu), Ok(hu)) =>
			match (U64.to_i32_try(wu), U64.to_i32_try(hu)) {
				(Ok(wi), Ok(hi)) if wi > 0 and hi > 0 =>
					match Draw.RenderTexture.load!({ width: wi, height: hi }) {
						Ok(rt) => {
							Assets.set_texture_filter!(rt.texture(), Bilinear)
							Target({ rt, w: px.w, h: px.h })
						}
						Err(_) => Refused({ w: px.w, h: px.h })
					}
				_ => Refused({ w: px.w, h: px.h })
			}
		_ => Refused({ w: px.w, h: px.h })
	}
}

# The picture's target and the shader its names are blended in through
# (Map.text_frag), the shader a resized picture already holds kept; a GPU
# that refuses the shader gets its names blended the usual way.
picture_rt! : { w : F32, h : F32 }, [NoText, Text(Shader({ gain : F32 }))] => [NoTarget, Refused({ w : F32, h : F32 }), Target({ rt : Draw.RenderTexture, w : F32, h : F32, text : [NoText, Text(Shader({ gain : F32 }))] })]
picture_rt! = |px, kept|
	match build_map_rt!(px) {
		Target(t) => {
			text = match kept {
				Text(s) => Text(s)
				NoText =>
					match Shader.compile!(Fragment(Map.text_frag), { gain: 1.0 }) {
						Ok(s) => Text(s)
						Err(_) => NoText
					}
			}
			Target({ rt: t.rt, w: t.w, h: t.h, text })
		}
		NoTarget => NoTarget
		Refused(r) => Refused(r)
	}

# Heat's texture of summed passes, window-sized, and the shader that
# tone-maps it (Motion.heat_frag). A refusal of either is remembered at
# its size, and heat mode then draws the routes as routes mode does.
build_map_heat! : { w : F32, h : F32 } => [Unbuilt, Unavailable({ w : F32, h : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ top : F32 }), w : F32, h : F32 })]
build_map_heat! = |px|
	match build_map_rt!(px) {
		Target(t) =>
			match Shader.compile!(Fragment(Motion.heat_frag), { top: Motion.heat_top }) {
				Ok(shader) => Ready({ rt: t.rt, shader, w: px.w, h: px.h })
				Err(_) => Unavailable({ w: px.w, h: px.h })
			}
		_ => Unavailable({ w: px.w, h: px.h })
	}

# Runs INSIDE a spawned task (Sqlite parks there legally): loads the ghost
# session's trace and duration (no segments - the ghost is a line, not a
# block chart). The caller already cleared the drawn overlay when the
# selection moved, so a failure leaves no ghost, never a stale one.
ghost_task! : Load.Access, List(UpdateTrace.TraceId), I64, U64 => Msg
ghost_task! = |acc, ids, gsel, gen|
	if (acc.dir == "") GhostSwitchFailed(gen)
	else match I64.to_u64_try(gsel) {
		Err(_) => GhostSwitchFailed(gen)
		Ok(gu) => match List.get(ids, gu) {
			Err(_) => GhostSwitchFailed(gen)
			Ok(entry) =>
				match Load.open_db!(acc) {
					Err(_) => GhostSwitchFailed(gen)
					Ok(db) => {
						tr = Db.load_trace!(db, entry.id, entry.chan)
						du = Db.load_dur!(db, entry.id)
						GhostSwitched({ tr, du, gen, day: entry.day })
					}
				}
		}
	}

# The picker row of a session the map's card opens, read off the frame loop
# when the picker does not hold it: the picker holds the newest sessions,
# and a route can be older than all of them.
map_open_task! : Load.Access, I64 => Msg
map_open_task! = |acc, id|
	match Load.open_db!(acc) {
		Ok(db) => MapOpened({ id, row: Db.load_trace_one!(db, id) })
		Err(_) => MapOpened({ id, row: Err(NoTrace) })
	}

# Every route, read off the main loop: a full backfill is
# hundreds of megabytes of stored answers to decode, which would hold every
# view behind the splash. A database the task cannot open answers with
# the reason, so the map names it.
map_task! : Load.Access, U64 => Msg
map_task! = |acc, gen|
	match Load.open_db!(acc) {
		Ok(db) => MapLoaded({ map: Db.load_map!(db), gen })
		Err(NoStrideDir) => MapLoaded({ map: { ..Db.no_map, err: "no stride directory" }, gen })
		Err(Unreachable) => MapLoaded({ map: { ..Db.no_map, err: "cannot open ${acc.dir}/db.sqlite" }, gen })
	}

# One street-map tile's bytes, as a task: from the cache when the copy
# there is younger than Tiles.max_age_secs, else from OpenFreeMap by the
# template the source named, with the stale copy beside them; a stale copy
# stands in when the network does not answer, and is given as it is when
# no template is known yet, the answer saying so. Its reads and its fetch
# are parked off the frame loop. The task neither decodes the tile nor
# stores it: tasks run on the frame thread, so a decode there would hold
# the frame it ran in, and the frames decode it instead, a share of each
# (decode_frame!), storing a tile from the network once it has decoded
# (keep_task!). Bytes whose layers cannot be found (Mvt.start) are not a
# copy. The database is closed before the fetch, so a slow network never
# holds one of the window's connections.
tile_task! : Load.Access, Tiles.Key, Str => Msg
tile_task! = |acc, k, template| {
	cached = match Load.open_db!(acc) {
		Ok(db) => {
			c = Db.read_tile!(db, k)
			_ = db.close!()
			c
		}
		Err(_) => Err(Absent)
	}
	copy = match cached {
		Ok(c) => if (Mvt.start(c.data).is_ok()) Ok({ bytes: c.data, fresh: Tiles.fresh(c.age) }) else Err(Unreadable)
		Err(_) => Err(Absent)
	}
	cached_raw = |cp, tried| TileAnswer(Bytes({ key: k, bytes: cp.bytes, fresh: cp.fresh and !tried, tried, from: Cache }))
	match copy {
		Ok(cp) if cp.fresh => cached_raw(cp, Bool.False)
		_ =>
			if template == "" {
				match copy {
					Ok(cp) => cached_raw(cp, Bool.False)
					Err(_) => TileAnswer(Missing({ key: k, tried: Bool.False }))
				}
			} else {
				match fetch_tile!(acc, template, k) {
					Ok(body) => TileAnswer(
						Bytes({
							key: k,
							bytes: body,
							fresh: Bool.True,
							tried: Bool.True,
							from: Network({
								build: Tiles.build_of(template),
								copy: match copy {
									Ok(cp) => Ok(cp.bytes)
									Err(_) => Err(NoCopy)
								},
							}),
						}),
					)
					Err(_) =>
						match copy {
							Ok(cp) => cached_raw(cp, Bool.True)
							Err(_) => TileAnswer(Missing({ key: k, tried: Bool.True }))
						}
				}
			}
	}
}

# The frame's share of the window's one tile decode (UpdateMap.decode_once):
# steps while there is a tile to read, until decode_budget_ms of the wall
# clock have gone, each tile that is read landing in the frame it is done
# in. However slowly the build decodes, a frame spends no more than that
# share and one step decoding. The decode is taken out of the model for
# the loop (UpdateMap.taken), so each step adds to what it has gathered
# where it lies.
decode_frame! : Ui.Model, U64 => Ui.Model
decode_frame! = |model, tick| {
	from = wall_ms!()
	var $t = UpdateMap.taken(model)
	var $go = UpdateMap.decoding($t)
	while $go {
		$t = UpdateMap.decode_once($t, tick)
		$go = UpdateMap.decoding($t) and wall_ms!() < from + decode_budget_ms
	}
	UpdateMap.put($t)
}

# What the cache is to do once a decode has ended: keep a tile from the
# network that decoded, or forget a cached copy that did not, so the tile
# is fetched again. How it went comes back to be named on the map.
keep_task! : Load.Access, [Store({ key : Tiles.Key, build : Str, bytes : List(U8) }), Forget(Tiles.Key)] => Msg
keep_task! = |acc, job|
	match Load.open_db!(acc) {
		Ok(db) => {
			done = match job {
				Store(s) => Db.store_tile!(db, s.key, s.build, s.bytes)
				Forget(k) => Db.forget_tile!(db, k)
			}
			_ = db.close!()
			TileKept(
				match (job, done) {
					(Store(_), Ok(_)) => Stored
					(Forget(_), Ok(_)) => Untouched
					(_, Err(e)) => Failed(e)
				},
			)
		}
		Err(_) => TileKept(Failed("could not keep a street-map tile: cannot open ${acc.dir}/db.sqlite"))
	}

# the wall clock in milliseconds, 0 when the host cannot read it, which
# ends no share early
wall_ms! : () => U64
wall_ms! = ||
	match Time.now!() {
		Ok(t) => (I64.to_u64_try(Time.Timestamp.seconds_since_epoch(t)) ?? 0) * 1000 + U32.to_u64(Time.Timestamp.subsecond_nanoseconds(t)) // 1_000_000
		Err(_) => 0
	}

# the share of a frame the tile decode takes, in milliseconds
decode_budget_ms : U64
decode_budget_ms = 4

# A tile's body from the network, its answer read by Tiles.body_of, given
# only when its layers can be found.
fetch_tile! : Load.Access, Str, Tiles.Key => Try(List(U8), [NotFetched])
fetch_tile! = |acc, template, k|
	match Client.get!(|req| acc.io.http().send!(req), Tiles.url(template, k)) {
		Ok(resp) =>
			match Tiles.body_of(Response.status(resp), Response.body(resp)) {
				Ok(body) => if (Mvt.start(body).is_ok()) Ok(body) else Err(NotFetched)
				Err(_) => Err(NotFetched)
			}
		Err(_) => Err(NotFetched)
	}

# the TileJSON, read once a tile needs the network, for the template of
# the current planet build (Tiles.template_of)
source_task! : Load.Access => Msg
source_task! = |acc|
	match Client.get!(|req| acc.io.http().send!(req), Tiles.tilejson_url) {
		Ok(resp) =>
			if Response.status(resp) == 200 {
				match Tiles.template_of(Str.from_utf8_lossy(Response.body(resp))) {
					Ok(t) => SourceRead(Ok(t))
					Err(_) => SourceRead(Err(NoTemplate))
				}
			} else {
				SourceRead(Err(NoTemplate))
			}
		Err(_) => SourceRead(Err(NoTemplate))
	}

# Same task lane, the live session: re-reads one session's trace, segments
# and duration and reports back as a message. Any failure keeps the session
# the window already had.
trace_task! : Load.Access, [Metric, Imperial], List(UpdateTrace.TraceId), U64, U64 => Msg
trace_task! = |acc, units, ids, sel, gen|
	if (acc.dir == "") TraceSwitchFailed(gen)
	else match List.get(ids, sel) {
		Err(_) => TraceSwitchFailed(gen)
		Ok(entry) =>
			match Load.open_db!(acc) {
				Err(_) => TraceSwitchFailed(gen)
				Ok(db) => {
					tr = Db.load_trace!(db, entry.id, entry.chan)
					hr = Db.load_trace_hr!(db, entry.id, entry.chan)
					wb = DbTrace.load_wbal!(acc.io.commands(), db, entry.id, entry.chan)
					sg = Db.load_segs!(db, entry.id)
					du = Db.load_dur!(db, entry.id)
					cd = DbTrace.load_cad!(db, entry.id, entry.sport, sg)
					sp = if (entry.chan == Db.pace_chan) (Db.load_splits!(db, entry.id, Db.split_len_for(units, entry.sport))) else []
					lp = if (entry.chan == Db.pace_chan) (Db.load_lap_panel!(db, entry.id)) else Db.no_laps
					st = if (Trace.strength_session(entry.sport)) (Db.load_sets!(db, entry.id)) else { rows: [], pasted: Bool.False }
					TraceSwitched({ tr, hr, sg, du, gen, day: entry.day, un: Db.trace_unit(entry.chan, units, entry.sport), sp, lp, st, wb, cd })
				}
			}
	}

# Same task lane: keeps the trace's layers in config for the next
# launch. A database that cannot be opened or written keeps nothing, and
# the layers on screen stay as the athlete set them.
layers_task! : Load.Access, Bus.Layers => Msg
layers_task! = |acc, ls|
	match Load.open_db!(acc) {
		Ok(db) => {
			_ = Db.store_layers!(db, ls)
			LayersStored
		}
		Err(_) => LayersStored
	}

# Same task lane: keeps the coach panel's open state and split in the
# window's own table for the next launch (Db.store_pane!), and answers
# whether they were kept. A save that fails leaves its reason in the same
# table for `stride viz`, and the answer carries it to the header chip; the
# panel on screen stays as it is. The save and the record each open a
# connection of their own, since Db.atomically! may close the save's.
# a save's answer as the header reads it: why it failed, "" once it landed
save_why : Try({}, Str) -> Str
save_why = |r|
	match r {
		Ok(_) => ""
		Err(why) => why
	}

expect save_why(Ok({})) == "" and save_why(Err("database is locked")) == "database is locked"

# an S or V answer's note, stamped with the tick it landed at, so the
# recording badge's place shows it for Chrome.note_ticks
noted : Ui.Model, [ShotAnswer(Str, Try({}, Captures.ShotError)), RecAnswered(Captures.RecAnswer), RecWaits] -> Ui.Model
noted = |model, answer|
	match Captures.key_note(answer) {
		Ok(n) => { ..model, key_note: { text: n.text, bad: n.bad, at: model.tick } }
		Err(Quiet) => model
	}

# keeps the body the movement is shown on for the next launch; whether the
# write landed
demo_body_task! : Load.Access, Str => Bool
demo_body_task! = |acc, body|
	match Load.open_db!(acc) {
		Ok(db) => Db.store_demo_body!(db, body)
		Err(_) => Bool.False
	}

pane_task! : Load.Access, Pane.State => Msg
pane_task! = |acc, s|
	match Load.open_db!(acc) {
		Ok(db) =>
			match Db.store_pane!(db, s) {
				Ok(_) => PaneStored(Ok({}))
				Err(WriteFailed(why)) => {
					_ = match Load.open_db!(acc) {
						Ok(rdb) => Db.record_pane_error!(rdb, why)
						Err(_) => Bool.False
					}
					PaneStored(Err(why))
				}
			}
		Err(_) => PaneStored(Err("the database could not be opened"))
	}

# the capabilities, published off the frame loop with whether the window
# offers the coach panel; the answer names the tick the try started at
# (Sync.answered) and the value it published
publish_task! : Load.Access, U64, Bool => Msg
publish_task! = |acc, started, coach| Published({ started, why: Load.publish!(acc, coach), coach })

# One day's story, fetched when a table row is clicked. Units come from the
# model, not a fresh config read: the window's setting is what launch (or R)
# loaded, and one panel re-reading it mid-session would disagree with every
# other surface until the next reload.
detail_task! : Load.Access, [Metric, Imperial], Str => Msg
detail_task! = |acc, units, day|
	if (acc.dir == "") DayDetail({ day, lines: [{ title: "no database path", stats: "", extra: "", zones: [] }] })
	else match Load.open_db!(acc) {
		Err(_) => DayDetail({ day, lines: [{ title: "cannot open the database", stats: "", extra: "", zones: [] }] })
		Ok(db) => DayDetail({ day, lines: Db.load_day_detail!(db, units, day) })
	}

# The coach's poll: read and consume the newest directive, at the period
# bus_period_ms names, from a spawned task, where Sqlite may wait. Every
# poll also refreshes the coach corner's note, so the plan view shows the
# directive that arrived last rather than the one read at launch. `last_id`
# is the directive the window last applied: a row polled again before its
# acknowledgement landed carries that id, and is not applied again, so it
# needs no picker read. `today_mod` is the athlete's zone the last load
# read (StatePlan.day_mod), so a poll runs no zone lookup of its own.
poll_task! : Load.Access, I64, Str => Msg
poll_task! = |acc, last_id, today_mod|
	if (acc.dir == "") DirectiveNone
	else match Load.open_db!(acc) {
		Err(_) => DirectiveNone
		Ok(db) => {
			note = Db.load_bus_note!(db, today_mod)
			# the coach's last picks, read on every poll, so a set stored while
			# the window runs opens on the lifts tab (LiftPicks.landed)
			picks = Db.load_picks!(db)
			match Db.poll_directive!(db) {
				Some(dv) => {
					# one picker read, only when a session is named - 'none'
					# dismisses the ghost and names nothing - and only on
					# first delivery
					names_session = dv.trace_day != "" or dv.trace_id >= 0 or dv.ghost_id >= 0 or (dv.ghost_day != "" and dv.ghost_day != "none")
					ids = if (names_session and dv.id != last_id) (Fresh(Db.load_trace_ids!(db))) else Kept
					Directive({ dv, note, ids, picks })
				}
				None => Polled({ note, picks })
			}
		}
	}

# A set of picks a poll read, landed on the model: a set unlike the last
# one read opens the coach's picks on the lifts tab, whatever view is open
# (LiftPicks.landed); the pane and its keyboard are left as they are, so
# an ask typed in the coach panel keeps the keyboard there; while `held`
# the set waits for the next poll (UpdateLifts.steer_held).
picks_landed : Ui.Model, Db.PickSet, Bool -> Ui.Model
picks_landed = |model, set, held| {
	l = LiftPicks.landed(model.lifts, set, held)
	{ ..model, lifts: l.st, view: if (l.steer) 9 else model.view }
}

# A directive's screenshot, and whether it is the file the row will name:
# the host parks the task until its write is done, then a stat must find a
# file there that the stat before the shot did not, since a host with no
# framebuffer answers Ok without writing and a file an earlier capture left
# would otherwise pass for this one's
dir_shot_task! : App.Io, I64, Str => Msg
dir_shot_task! = |io, id, name| DirShot({ id, res: shot_file!(io, name) })

# The S key's screenshot, judged the same way, so the note it leaves on
# screen names a file only once one is there
key_shot_task! : App.Io, Str => Msg
key_shot_task! = |io, name| Shot({ name, res: shot_file!(io, name) })

shot_file! : App.Io, Str => Try({}, Captures.ShotError)
shot_file! = |io, name| {
	rel = Captures.capture_path("", name)
	before = Captures.file_seen!(io, rel)
	match Files.RelativePath.from_str(name) {
		Err(_) => Err(Host(PathInvalid))
		Ok(p) =>
			match io.capture().screenshot!(p) {
				Ok(_) => if (Captures.shot_wrote(before, Captures.file_seen!(io, rel))) Ok({}) else Err(NoFile)
				Err(e) => Err(Host(e))
			}
	}
}

# Reports a directive's terminal outcome from the task lane.
# the note on a directive held while the athlete types (Db.note_held!)
hold_task! : Load.Access, I64, Str => Msg
hold_task! = |acc, did, note| {
	_ = match Load.open_db!(acc) {
		Err(_) => {}
		Ok(db) => Db.note_held!(db, did, note)
	}
	HoldNoted
}

mark_task! : Load.Access, I64, Str, Str => I64
mark_task! = |acc, did, refused, result| {
	_ = match Load.open_db!(acc) {
		Err(_) => {}
		Ok(db) => Db.mark_directive!(db, did, refused, result)
	}
	did
}

# After ESC the window leaves once the focus clear (and the mark of a
# capture ESC closed) has landed, or once half a second has passed without
# it: a database that will not answer must not hold the window open. Ticks
# only grow, so the difference cannot wrap.
exits_now : Bool, U64, U64 -> Bool
exits_now = |cleared, tick, quit_tick| cleared or tick - quit_tick >= Frame.ticks_per_second / 2

# the clear landing ends the wait at once; without it the wait ends half a
# second (30 ticks) after ESC and not before
expect exits_now(Bool.True, 100, 100)
expect !exits_now(Bool.False, 129, 100)
expect exits_now(Bool.False, 130, 100)
expect exits_now(Bool.False, 5000, 100)

# The window's last word: delete the focus row on the way out. Either
# outcome ends the quit - a clear that failed changes nothing the staleness
# window will not retire on its own.
clear_focus_task! : Load.Access => Msg
clear_focus_task! = |acc|
	match Load.open_db!(acc) {
		Err(_) => FocusCleared
		Ok(db) => match Db.clear_focus!(db) {
			Ok(_) => FocusCleared
			Err(_) => FocusCleared
		}
	}

# whether a sync that landed this frame changed what the views read, so
# the window reloads them
sync_changed : List(Msg) -> Bool
sync_changed = |msgs|
	List.any(
		msgs,
		|msg|
			match msg {
				SyncDone(sd) => sd.outcome.changed
				_ => Bool.False
			},
	)

# whether a settings write that landed this frame stored or removed a
# value, which every view may read, so the window reloads them
setting_changed : List(Msg) -> Bool
setting_changed = |msgs|
	List.any(
		msgs,
		|msg|
			match msg {
				SettingWritten(sw) =>
					match sw.answer {
						Refused(_) => Bool.False
						_ => Bool.True
					}
				_ => Bool.False
			},
	)

expect setting_changed([SettingWritten({ key: "units", tried: "imperial", was: "", answer: Stored("imperial") })]) and !(setting_changed([SettingWritten({ key: "age", tried: "210", was: "41", answer: Refused("age takes whole years") })])) and !(setting_changed([FocusWritten]))

expect sync_changed([FocusWritten, SyncDone({ outcome: { new: 2, changed: Bool.True, end: Done }, last: 9 })]) and !(sync_changed([SyncDone({ outcome: { new: 0, changed: Bool.False, end: Done }, last: 9 })])) and !(sync_changed([FocusWritten]))

# The health tab's answer, off the frame loop: `stride doctor --json` under
# its own deadline (Db.load_health!), tagged with the run it answers.
health_task! : Load.Access, U64 => Msg
health_task! = |acc, gen| HealthLoaded({ gen, health: Db.load_health!(acc.io.commands()) })

# A change from the settings view, off the frame loop: the engine's own
# `stride config set`, or `config unset` for an empty value, through the
# window's Command("stride") grant (Db.write_setting!), so the engine checks
# the value exactly as on the command line. The answer carries the key, the
# value tried and the value held before, which the view says it was.
setting_task! : Load.Access, UpdateSettings.Ask => Msg
setting_task! = |acc, a| SettingWritten({ key: a.key, tried: a.value, was: a.was, answer: Db.write_setting!(acc.io.commands(), a.key, a.value) })

# The window's update, off the frame loop: the engine's own sync, given
# Sync.timeout_ms, then the last sync on record it left. A run that gave no
# exit status says why in words; a database the task cannot open leaves the
# last sync the window already knew.
sync_task! : Load.Access => Msg
sync_task! = |acc| {
	outcome = match acc.io.commands().run_utf8!(Sync.command) {
		Ok(o) => Sync.envelope(o.stdout)
		Err(Timeout(_)) => Sync.no_run(Timeout)
		Err(CommandNotFound) => Sync.no_run(NotFound)
		Err(Busy) => Sync.no_run(HostBusy)
		Err(_) => Sync.no_run(Refused)
	}
	last = match Load.open_db!(acc) {
		Ok(db) => Db.last_sync!(db)
		Err(_) => -1
	}
	SyncDone({ outcome, last })
}

# The window's answer: upsert what the human is looking at. `known` is the
# failure already on record (Sync.recorded_why), "" when none is. A write
# that fails is recorded in viz_focus_error in its own statement, unless
# its words are the ones on record; a record that cannot be written either
# leaves the header chip as the only sign, which the answer says. A write
# that lands after a recorded failure deletes the record, since within one
# second a reader cannot tell which came last.
focus_task! : Load.Access, Db.Focus, Str => Msg
focus_task! = |acc, f, known|
	if (acc.dir == "") FocusWriteFailed({ why: "no database to write", recorded: Bool.False })
	else match Load.open_db!(acc) {
		Err(_) => FocusWriteFailed({ why: "the database could not be opened", recorded: Bool.False })
		Ok(db) => match Db.write_focus!(db, f) {
			Ok(_) => {
				_ = if (known == "") Bool.True else Db.clear_focus_error!(db)
				FocusWritten
			}
			Err(WriteFailed(why)) => {
				recorded = if (why == known) Bool.True else Db.record_focus_error!(db, why)
				FocusWriteFailed({ why, recorded })
			}
		}
	}

# Reload work is Cmd, Sqlite and text preparation: all of it legal in a
# task and none of it in update!, where the platform panics on Cmd.
# update! only ever spawns; results come back through these messages.
Msg : [
	# a window change's answer, carrying the window it answers so a reply
	# that arrives after the athlete has already clicked another chip is
	# recognised as stale and dropped rather than painted over the newer one
	CurveReloaded(Load.CurveWindow),
	CurveReloadFailed(I64, Str),
	# a fetch reply names the generation it was spawned under, not the picker
	# index it read: the model applies it only while that generation is still
	# current, so a reply for a superseded switch lands nowhere
	GhostSwitched({ tr : List(F32), du : F32, gen : U64, day : Str }),
	GhostSwitchFailed(U64),
	# the S key's screenshot answer, with the file it was asked to write
	Shot({ name : Str, res : Try({}, Captures.ShotError) }),
	# a directive's screenshot answer, tagged with its row so the S key's cannot close it
	DirShot({ id : I64, res : Try({}, Captures.ShotError) }),
	RecCmd(Captures.RecAnswer),
	MarkDone(I64),
	HoldNoted,
	# the layers kept in config for the next launch; a write that failed
	# leaves the layers on screen as they are, and the next change writes again
	LayersStored,
	# the panel's save, kept or why it was not
	PaneStored(Try({}, Str)),
	# the capabilities' publish: the tick its try started at, "" once landed
	# or why it did not, and whether it said the window offers the coach panel
	Published({ started : U64, why : Str, coach : Bool }),
	Reloaded(Ui.Model),
	HealthLoaded({ gen : U64, health : Db.HealthRead }),
	ReloadFailed,
	TraceSwitched({ tr : List(F32), hr : List(F32), sg : List(Db.Seg), du : F32, gen : U64, day : Str, un : Str, sp : List(Series.Split), lp : Db.LapPanel, st : Db.StrengthLog, wb : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str }, cd : DbTrace.Cad }),
	MapLoaded({ map : Db.MapData, gen : U64 }),
	# the picker row of a session the map opened that the picker did not
	# hold, or NoTrace when its stream holds nothing the trace can plot
	MapOpened({ id : I64, row : Try(UpdateTrace.TraceId, [NoTrace]) }),
	TileAnswer(UpdateMap.Fetched),
	TileKept(UpdateMap.CacheWrite),
	SourceRead(Try(Str, [NoTemplate])),
	TraceSwitchFailed(U64),
	# `ids` is the picker as the database holds it at poll time, read only when
	# the directive names a session: what a session-naming directive is judged
	# against, so a session synced since boot is steerable and one deleted
	# since is refused, rather than either being judged against a boot-time
	# cache. Kept means the directive named no session and nothing was read.
	Directive({ dv : Db.Directive, note : Db.BusNote, ids : [Kept, Fresh(List(UpdateTrace.TraceId))], picks : Db.PickSet }),
	Polled({ note : Db.BusNote, picks : Db.PickSet }),
	DirectiveNone,
	FocusWritten,
	# a focus write that failed: its words, and whether its record is on
	# the bus for `stride viz` to read
	FocusWriteFailed({ why : Str, recorded : Bool }),
	FocusCleared,
	DayDetail({ day : Str, lines : List(Db.DayLine) }),
	# a sync's answer and the last sync on record after it, -1 when the
	# database could not be read
	SyncDone({ outcome : Sync.Outcome, last : I64 }),
	# the search of the PATH for a coaching agent, whether it found one
	# (Agent.found!)
	AgentsSearched(Agent.Found),
	# the coach terminal's start, a session or why there is none, the line
	# that says which agent runs when the panel has not said it before, the
	# next frame its helper sent, and whether a write to it went out (Term)
	TermStarted({ started : Try(Term.Session, Str), who : Str, began : Agent.Began, told : Str }),
	TermRead(Term.Answer),
	# a settings write's answer: the key, the value tried, the value held
	# before it, and what the engine said
	SettingWritten({ key : Str, tried : Str, was : Str, answer : Db.Written }),
	TermTyped(Try({}, Str)),
	# the coach panel's emoji atlas, read on the panel's first start, or
	# why there is none (StateCoach.Atlas)
	EmojiRead(Try(Texture.Texture, [NoImage])),
	# the lift demo library's catalogue, read once, and a lift's clip opened
	# for the lift it was asked for (UpdateDemo)
	DemoCatalogRead(Try(List(DemoCatalog.Entry), Str)),
	DemoOpened({ lift : Str, clip : Str, res : Try(DemoDraw.Loaded, Str) }),
	DemoBodyStored(Bool),
]

# the focus row's view code, a pure top-level function: on the pinned
# compiler a multi-arm conditional built inline inside a task closure
# miscompiles, and a call compiles correctly
focus_view_code : U8 -> I64
focus_view_code = |v|
	if (v == 0) (0) else if (v == 1) (1) else if (v == 2) (2) else if (v == 3) (3) else if (v == 4) (4) else if (v == 5) (5) else if (v == 6) (6) else if (v == 7) (7) else if (v == 8) (8) else if (v == 9) (9) else if (v == 10) (10) else if (v == 11) (11) else if (v == 12) (12) else if (v == 14) (14) else 15

# The first load asks for no family, so load_model! opens the curve on the
# athlete's most-trained family (Db.default_curve) rather than a fixed sport.
boot_curve_family : Str
boot_curve_family = ""

expect boot_curve_family == ""

update! : Model, App.Input(Msg), App.Io => Try(Model, [Exit(I64)])
update! = |model0, program_input, io| {
	# While the coach has the keyboard the views see only the window's keys
	# (Pane.gate); the raw input is kept for the panel's own handling. There
	# Control with Right Alt is AltGr, which Windows reports as both, so it
	# composes a character for the shell and makes no window chord
	# (TermKeys.window_ctrl). Control is read as the window's chords read it,
	# held when their key went down (Pane.chord_ctrl).
	d0 = program_input.devices
	coach_has_keys = model0.coach.on and Pane.coach_keys(model0.pane)
	ctrl_down = Pane.chord_ctrl(d0)
	ctrl0 = if (coach_has_keys) TermKeys.window_ctrl({ ..TermKeys.none, ctrl: ctrl_down, right_alt: d0.is_key_down(KeyRightAlt) }) else ctrl_down
	# While a settings field is typed into, the map's list of places is open
	# or the lifts page's find field is, the views see the same: the field or
	# the list takes the text and its own keys (UpdateSettings.step,
	# UpdateList.list_step, UpdateLifts.step), and ESC never quits
	typing0 = UpdateSettings.typing(model0) or Map.list_open(model0) or UpdateLifts.finding(model0)
	# a steer to the coach's picks waits while a field takes the typing or
	# a recording runs (UpdateLifts.steer_held)
	recording0 = UpdateLifts.athlete_recording(
		match program_input.capture {
			Active(_) => Bool.True
			_ => Bool.False
		},
		model0.rec_by_key,
	)
	steer_flags = { settings: UpdateSettings.typing(model0), map_list: Map.list_open(model0), lifts_find: UpdateLifts.finding(model0), recording: recording0 }
	steer_hold = UpdateLifts.steer_held(steer_flags)
	dk = if (coach_has_keys or typing0) Pane.gate(d0, ctrl0) else d0
	# never behind the last cycle's tick: every age below is a U64 difference
	# against a stamp taken from an earlier tick
	tick = U64.max(Frame.tick_at(program_input.time), model0.tick)
	# the wall clock, which the update chip counts the last sync's age
	# against and the opening check compares it with, and which times the
	# bus poll in milliseconds (bus_due). A still window holds the first two
	# at the last sync on record (still_now), so its chip reads the same and
	# its opening starts no sync; the bus poll keeps the wall's time.
	wall = Time.now!()
	now = Still.still_now(
		model0,
		match wall {
			Ok(t) => Time.Timestamp.seconds_since_epoch(t)
			Err(_) => model0.now_secs
		},
	)
	bus_clock = match wall {
		Ok(t) => (I64.to_u64_try(Time.Timestamp.seconds_since_epoch(t)) ?? 0) * 1000 + U32.to_u64(Time.Timestamp.subsecond_nanoseconds(t)) // 1_000_000
		Err(_) => model0.bus_clock
	}
	# task answers land as messages; fold them in before this frame's input.
	# A finished reload keeps the UI state the user has moved since spawning.
	folded = List.fold(
		program_input.messages,
		model0,
		|acc, msg|
			match msg {
				Shot(s) => noted(acc, ShotAnswer(s.name, s.res))
				DirShot(_) => acc
				RecCmd(r) => noted(acc, RecAnswered(r))
				MarkDone(mid) => if (mid == acc.quit_mark_pending) ({ ..acc, quit_mark_pending: -1 }) else acc
				HoldNoted => acc
				# also the boot task's failure exit: the splash must never spin
				# forever, so a dead load hands over to the skeleton's own screens.
				# A failed reload lowers the reloading flag as a landed one does, so
				# the power view's loading note never stays on screen after it.
				ReloadFailed => { ..acc, booting: Bool.False, reloading: Bool.False }
				# only the answer to the newest doctor run lands
				HealthLoaded(h) => if (h.gen == acc.health.gen) ({ ..acc, health: { ..acc.health, read: h.health } }) else acc
				# only the answer to the CURRENT window and family lands: a click
				# moves curve.days or curve.family first, so an older reply no
				# longer matches and is dropped whole, its reloading flag
				# included, which the newer request still owns; a failure is
				# matched the same way
				CurveReloaded(w) =>
					if (w.days != acc.curve.days or w.fam != acc.curve.family) acc
					else { ..acc, reloading: Bool.False, curve: { ..acc.curve, shown: { fam: w.fam, days: w.days }, prs: w.prs, pts: w.c, prev: w.cpv, unbested: w.unbested, title: w.title, info: w.info } }
				CurveReloadFailed(days, fam) => if (days != acc.curve.days or fam != acc.curve.family) acc else { ..acc, reloading: Bool.False }
				# a failed fetch lowers the loading flag only if it was the current
				# fetch: a failure for a superseded switch must not clear the flag
				# the newer fetch still owns
				TraceSwitchFailed(g) => if (g != acc.trace.gen) acc else { ..acc, trace: { ..acc.trace, loading: Bool.False } }
				GhostSwitchFailed(gg) => if (gg != acc.trace.ghost_gen) acc else { ..acc, trace: { ..acc.trace, ghost_loading: Bool.False } }
				# only the reply for the current ghost generation lands: a slow load
				# for a pick since replaced, or since dismissed, applies nowhere
				GhostSwitched(gw) => if (gw.gen == acc.trace.ghost_gen) ({ ..acc, trace: { ..acc.trace, ghost: gw.tr, ghost_dur: gw.du, ghost_day: gw.day, ghost_loading: Bool.False } }) else acc
				DirectiveNone => acc
				LayersStored => acc
				PaneStored(r) => { ..acc, pane_save: { ..acc.pane_save, busy: Bool.False, err: save_why(r) } }
				Published(pb) => { ..acc, publish: Sync.answered(acc.publish, pb.started, pb.why, acc.tick, Frame.ticks_per_second), coach: (if (pb.why == "") { ..acc.coach, published: Published(pb.coach) } else acc.coach) }
				AgentsSearched(found) => { ..acc, coach: StateCoach.searched_for(acc.coach, found) }
				Polled(p) => { ..acc, bus_note: p.note }
				# a write that landed clears the header chip's failure
				FocusWritten => { ..acc, focus_err: Sync.focus_answer(acc.focus_err, Landed, acc.now_secs) }
				FocusCleared => { ..acc, focus_cleared: Bool.True }
				# only the answer for the day still open lands; a result for a day
				# the user closed or switched away from is dropped
				DayDetail(dd) => if (dd.day == acc.plan.detail_day) ({ ..acc, plan: { ..acc.plan, detail: dd.lines } }) else acc
				# a dropped write must not leave the coach stale: resetting
				# last_focus makes the next throttle tick try again, and the
				# failure stays in the model for the header chip to say
				FocusWriteFailed(ff) => { ..acc, focus_err: Sync.focus_answer(acc.focus_err, Refused(ff), acc.now_secs), last_focus: { view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", curve_short: -1, map_id: -1, weather: "", sync_state: "", sync_new: 0, layers: "", pane: "", week: "", setting: "", text_size: -1, place: "", places: "", lift: "", demo: "", demo_mistake: "", demo_form: "", demo_muscle: "", demo_why: "" } }
				# a session-naming directive replaces the picker with the one it
				# was read against, so the refusal below and the selection it
				# resolves both see the database as it is. The trace cache is
				# index-aligned to the picker, so it empties with the re-read,
				# and the selection follows the shown session by id rather than
				# by position, since a session synced since boot shifts every
				# position after it. The shown samples stay unless the shown
				# session itself is gone: the header names sessions by index, so
				# leaving those samples under the index the selection fell to
				# would label one session with another's name - trace.refetch
				# makes the next frame fetch what the selection now names. A
				# redelivered directive (its id already applied) changes nothing.
				Directive(d2) =>
					match d2.ids {
						Kept => { ..acc, bus_note: d2.note }
						Fresh(fresh) =>
							if (d2.dv.id == acc.last_directive.id) { ..acc, bus_note: d2.note }
							else {
								r = UpdateTrace.sel_following_id(acc.trace.ids, acc.trace.sel, fresh)
								# refetch only when the shown session is gone: the fallback
								# is a different session whose samples are not in memory.
								# A session merely moved to another index needs nothing -
								# a fetch still in flight for it is matched by generation,
								# not by index, and its samples land under the new index;
								# samples already drawn are that session's by id.
								# The ghost follows its session by id the same way, and a
								# ghost whose session is gone is dismissed - its samples,
								# day and duration cleared together - rather than left
								# pointing at whatever session now holds its old index.
								# A dismissal here opens a new ghost generation exactly as
								# a keyboard dismissal does, so a ghost fetch still in
								# flight for the vanished session lands nowhere instead
								# of resurrecting its samples beside a cleared selection.
								g = UpdateTrace.ghost_after_reread(acc.trace.ghost_sel, acc.trace.ids, fresh)
								{ ..acc, bus_note: d2.note, trace: { ..acc.trace, ids: fresh, cache: [], sel: r.sel, refetch: !r.found and !(List.is_empty(fresh)), ghost_sel: g.sel, ghost_loading: (if (g.keep) acc.trace.ghost_loading else Bool.False), ghost: (if (g.keep) acc.trace.ghost else []), ghost_day: (if (g.keep) acc.trace.ghost_day else ""), ghost_dur: (if (g.keep) acc.trace.ghost_dur else 0.0), ghost_gen: (if (g.keep) acc.trace.ghost_gen else acc.trace.ghost_gen + 1) } }
							}
					}
				# a finished reload takes the fresh model but for what each view
				# keeps of its own state (the on_reload of its State<View> module)
				# and the frame's own fields; while the power view keeps the curve
				# it asked for (StateCurve.keeps_asked), the reloading flag stays
				# the one its chip raised, since that request may still be in flight
				Reloaded(fresh) => { ..fresh, curve: StateCurve.on_reload(acc.curve, fresh.curve), reloading: (if (StateCurve.keeps_asked(acc.curve, fresh.curve)) acc.reloading else fresh.reloading), map: StateMap.on_reload(acc.map, fresh.map), range: acc.range, view: acc.view, pane: (if (acc.booting) fresh.pane else acc.pane), pane_save: acc.pane_save, publish: acc.publish, full: acc.full, shift: acc.shift, cursor: acc.cursor, cursor_ahead: acc.cursor_ahead, mouse_x: acc.mouse_x, mouse_y: acc.mouse_y, mouse_in: acc.mouse_in, pointer_seen: acc.pointer_seen, tick: acc.tick, last_active: acc.last_active, last_focus: acc.last_focus, bus_out: acc.bus_out, bus_clock: acc.bus_clock, win: acc.win, ui_percent: acc.ui_percent, ui_scale: acc.ui_scale, view_anim: acc.view_anim, pending_capture: acc.pending_capture, rec_path: acc.rec_path, rec_by_key: acc.rec_by_key, rec_status: acc.rec_status, key_note: acc.key_note, last_directive: acc.last_directive, quit_mark_pending: acc.quit_mark_pending, icons: acc.icons, font: acc.font, prose: acc.prose, sync: acc.sync, now_secs: acc.now_secs, still: acc.still, focus_err: acc.focus_err, scale_at: acc.scale_at, trace: StateTrace.on_reload(acc.trace, fresh.trace, acc.booting), coach: StateCoach.on_reload(acc.coach, fresh.coach), settings: StateSettings.on_reload(acc.settings, fresh.settings), health: StateHealth.on_reload(acc.health, fresh.health, acc.booting), career: StateCareer.on_reload(acc.career, fresh.career), plan: StatePlan.on_reload(acc.plan, fresh.plan), lifts: StateLifts.on_reload(acc.lifts, fresh.lifts, acc.booting) }
				# only the reply for the current trace generation lands: two switches
				# faster than the first fetch resolves would otherwise let the first,
				# stale answer overwrite the second. A dropped stale reply leaves the
				# loading flag up, since the newer fetch is still coming. The reply
				# carries samples, never a selection - trace.sel belongs to the frame
				# that switches, and a picker re-read may have moved the session
				# since the fetch read its index; the samples are still that
				# session's, so they land under whatever index it holds now.
				TraceSwitched(sw) => if (sw.gen != acc.trace.gen) acc else { ..acc, trace: { ..acc.trace, samples: sw.tr, hr: sw.hr, wbal: sw.wb, cadence: sw.cd, segs: sw.sg, dur: sw.du, day: sw.day, unit: sw.un, splits: sw.sp, laps: sw.lp, sets: sw.st, loading: Bool.False } }
				# the map lands only from the newest load (UpdateMap.landed)
				MapLoaded(ml) => if (ml.gen != acc.map.gen) acc else { ..acc, map: UpdateMap.landed(acc.map, ml.map) }
				# a session the map opened joins the picker where newest-first
				# order puts it (with_opened); the frame body opens a card still
				# waiting on it, and a card whose session has no trace says so
				MapOpened(mo) =>
					match mo.row {
						Ok(row) => UpdateTrace.with_opened(acc, row)
						Err(_) =>
							match acc.map.card {
								Open(o) => if (o.id == mo.id) { ..acc, map: { ..acc.map, card: Open({ ..o, state: NoTrace }) } } else acc
								Closed => acc
							}
					}
				# a sync's answer leaves the state its end names, and the last sync
				# on record it read, unless the database could not say
				SyncDone(sd) => { ..acc, sync: Sync.finish(sd.outcome, tick), last_sync: (if (sd.last >= 0) sd.last else acc.last_sync) }
				TileAnswer(got) => UpdateMap.tile_fetched(acc, got, tick)
				# how a write to the cache went, named on the map until a store succeeds
				TileKept(cache) => UpdateMap.cache_landed(acc, cache)
				# the template a tile fetch needs, or the tick the TileJSON could
				# not be read at, after which it is asked for again
				SourceRead(Ok(t)) => { ..acc, map: { ..acc.map, source: Known(t), plan_due: Bool.True } }
				SourceRead(Err(_)) => { ..acc, map: { ..acc.map, source: Unreachable(tick), plan_due: Bool.True } }
				# the coach terminal's start and its frames (Term.started, Term.landed)
				TermStarted(st) => { ..acc, coach: { ..acc.coach, link: Term.started(st.started), who: st.who, began: st.began, telling: st.told } }
				TermRead(ans) => { ..acc, coach: { ..acc.coach, link: Term.landed(acc.coach.link, ans) } }
				EmojiRead(Ok(t)) => { ..acc, coach: { ..acc.coach, emoji: Read(t) } }
				EmojiRead(Err(_)) => { ..acc, coach: { ..acc.coach, emoji: Unreadable } }
				DemoCatalogRead(r) => { ..acc, lifts: { ..acc.lifts, demo: UpdateDemo.catalog_landed(acc.lifts.demo, r) } }
				DemoOpened(o) => { ..acc, lifts: { ..acc.lifts, demo: UpdateDemo.opened(acc.lifts.demo, o.lift, o.clip, o.res, DemoDraw.look, demo_box_px(acc).px) } }
				DemoBodyStored(_) => acc
				# the next write may go; a write that failed loses the helper, and
				# the input queued behind it is dropped (UpdateCoach.typed_link)
				TermTyped(r) => { ..acc, coach: { ..acc.coach, typing: UpdateCoach.typed_answer(acc.coach.typing, r), link: UpdateCoach.typed_link(acc.coach.link, r) } }
				# a settings write's answer, landed at this tick
				SettingWritten(sw) => { ..acc, settings: { ..acc.settings, ui: { ..acc.settings.ui, outcomes: UpdateSettings.landed(acc.settings.ui.outcomes, sw.key, sw.tried, sw.was, sw.answer, tick) } } }
			},
	)
	# the coach's picks every poll read: a set unlike the last opens the
	# coach's picks on the lifts tab, the keyboard staying where it is
	# (LiftPicks.landed)
	picked = List.fold(
		program_input.messages,
		folded,
		|acc, msg|
			match msg {
				Directive(d2) => picks_landed(acc, d2.picks, steer_hold)
				Polled(p) => picks_landed(acc, p.picks, steer_hold)
				_ => acc
			},
	)
	# a glide of the map lands at once on a press, a directive or a capture
	# waiting (UpdateMap.lands), before anything reads the camera; then the
	# frame takes its share of the tile decode (decode_frame!)
	landing = UpdateMap.lands(
		picked,
		UpdateMap.presses(program_input.devices, ctrl_down),
		Captures.capture_is_pending(picked.pending_capture) or List.any(
			program_input.messages,
			|msg| match msg {
				Directive(_) => Bool.True
				_ => Bool.False
			},
		),
	)
	decoded = decode_frame!(landing.model, tick)
	# what the cache is to do once a decode has ended, each in a task
	_ = if decoded.stride_dir != "" {
		accj = { io, dir: decoded.stride_dir }
		List.for_each!(decoded.map.decode.keep, |job| Task.spawn!(program_input, || keep_task!(accj, job)))
	}
	model = UpdateMap.jobs_sent(decoded)
	# the coach's word arrives beside the human's input and steers only what
	# it names: view, range, a day for the crosshair, a session for the trace
	directive0 = List.fold(
		program_input.messages,
		{ has_d: Bool.False, id: -1.I64, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" },
		|acc, msg|
			match msg {
				Directive(d2) => { has_d: Bool.True, id: d2.dv.id, view: d2.dv.view, range: d2.dv.range, cursor_day: d2.dv.cursor_day, trace_day: d2.dv.trace_day, ghost_day: d2.dv.ghost_day, trace_id: d2.dv.trace_id, ghost_id: d2.dv.ghost_id, capture: d2.dv.capture, family: d2.dv.family, short: d2.dv.short, layers: d2.dv.layers, pane: d2.dv.pane, setting: d2.dv.setting, place: d2.dv.place, map_id: d2.dv.map_id, lift: d2.dv.lift, mistake: d2.dv.mistake, form: d2.dv.form, muscle: d2.dv.muscle, exercise: d2.dv.exercise }
				_ => acc
			},
	)
	# every poll answers with one of these three, so a poll is out until one lands
	bus_answered = List.any(
		program_input.messages,
		|msg|
			match msg {
				Directive(_) => Bool.True
				Polled(_) => Bool.True
				DirectiveNone => Bool.True
				_ => Bool.False
			},
	)
	bus_out = model.bus_out and !bus_answered
	# a re-delivered id means the mark was lost to a busy database (the row
	# stayed pending and was polled again): re-report the recorded outcome
	# and apply NOTHING, since applying it again would undo the athlete's own
	# input every second for as long as a CLI write transaction held the lock
	is_redelivery = directive0.has_d and directive0.id == model.last_directive.id
	# ...unless the outcome is a capture's, still waiting on the host: the
	# row stays pending until the file is known. The re-mark carries the
	# result the capture produced, so a capture whose mark was lost does not
	# close as a plain applied
	_ = if is_redelivery and model.stride_dir != "" and !Captures.capture_is_pending(model.pending_capture) {
		accr = { io, dir: model.stride_dir }
		rid = model.last_directive.id
		rref = model.last_directive.refused
		rres = model.last_directive.result
		Task.spawn!(program_input, || MarkDone(mark_task!(accr, rid, rref, rres)))
	}
	# the pending capture's step for this frame: the directive's own
	# screenshot answer (the S key's is untagged and cannot close it), the
	# recorder's status, and whether the view has settled
	shot_done = List.fold(
		program_input.messages,
		NoShot,
		|acc9, msg9| match msg9 {
			DirShot(r9) => ShotDone(r9.id, r9.res)
			_ => acc9
		},
	)
	cap_step = Captures.capture_step(model.pending_capture, { shot: shot_done, rec: program_input.capture, settled: Captures.view_settled({ view: model.view, view_anim: model.view_anim, tick, trace_loading: model.trace.loading, ghost_loading: model.trace.ghost_loading, reloading: model.reloading, map_loading: UpdateMap.map_unread(model.map.load) or (Captures.capture_is_pending(model.pending_capture) and !(Map.tiles_settled(model))) }) and Still.still_settled(model), tick })
	pending1 = cap_step.next
	_ = match cap_step.act {
		Nothing => {}
		TakeShot(t1) => {
			_ = Task.spawn!(program_input, || dir_shot_task!(io, t1.id, t1.name))
			{}
		}
		Mark(m1) => {
			_ = if model.stride_dir != "" {
				accs = { io, dir: model.stride_dir }
				Task.spawn!(program_input, || MarkDone(mark_task!(accs, m1.id, m1.refused, m1.result)))
			}
			{}
		}
	}
	# the outcome a re-delivery re-reports, once the capture has answered
	last_directive1 = Captures.last_directive_after(model.last_directive, cap_step.act)
	# A directive asking the stage for a mistake or a muscle while the
	# catalogue is unread or being read is held whole: not marked, not
	# recorded, none of its fields applied; the frame starts the read and the
	# next poll brings it back (UpdateDemo.holds). One that moves the page or
	# the field typed in is held the same way while a steer waits
	# (UpdateLifts.steer_held, Directive.steers), and its row says why, so a
	# coach waiting on it, or reading it gone stale, knows to send it again.
	typing_held = directive0.has_d and !is_redelivery and steer_hold and Directive.steers(directive0, U8.to_i64(model.view))
	held = directive0.has_d and !is_redelivery and (UpdateDemo.holds(model.lifts.demo.catalog, { mistake: directive0.mistake, form: directive0.form, muscle: directive0.muscle }) or typing_held)
	_ = if typing_held and directive0.id >= 0 and model.stride_dir != "" {
		acch = { io, dir: model.stride_dir }
		hid = directive0.id
		note = UpdateLifts.held_note(steer_flags)
		Task.spawn!(program_input, || hold_task!(acch, hid, note))
	}
	directive = if (is_redelivery or held) ({ has_d: Bool.False, id: -1.I64, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }) else directive0
	if model.quitting {
		# the wait for the focus clear is short, and answered at full rate; a
		# panel change queued behind a save in flight is sent once that save
		# answers, and the window waits for both (Pane.quit_save)
		_ = Window.set_target_fps!(Capped(Frame.full_fps))
		qs = Pane.quit_save(model.pane_save, (tick - model.quit_tick) // Frame.ticks_per_second)
		sent = qs.send and model.stride_dir != ""
		_ = if sent {
			accp = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || pane_task!(accp, model.pane))
		}
		if (exits_now(model.focus_cleared and model.quit_mark_pending < 0, tick, model.quit_tick) and qs.settled) (Err(Exit(0)))
		else Ok({ ..model, tick, pending_capture: pending1, last_directive: last_directive1, pane_save: Pane.saving(model.pane_save, Bool.False, sent) })
	} else if dk.is_key_pressed(KeyEscape) and !(Map.card_up(model)) {
		if (model.stride_dir == "") (Err(Exit(0)))
		else {
			accq = { io, dir: model.stride_dir }
			_ = Task.spawn!(program_input, || clear_focus_task!(accq))
			# a capture still waiting closes now, by name: the window will not
			# be here to answer for it
			quit_mark = match Captures.capture_abandon(pending1) {
				Mark(mq) => {
					_ = Task.spawn!(program_input, || MarkDone(mark_task!(accq, mq.id, mq.refused, mq.result)))
					mq.id
				}
				_ => -1.I64
			}
			Ok({ ..model, quitting: Bool.True, quit_tick: tick, tick, pending_capture: NoCapture, last_directive: last_directive1, quit_mark_pending: quit_mark })
		}
	} else {
		pixels = { w: I32.to_f32(program_input.window.size.width), h: I32.to_f32(program_input.window.size.height) }
		ctrl = ctrl0
		ui_action = if (!ctrl) Keep else if (dk.is_key_pressed(KeyEqual)) Larger else if (dk.is_key_pressed(KeyMinus)) Smaller else if (dk.is_key_pressed(Key0)) Reset else Keep
		ui_percent = DisplayScale.adjust(model.ui_percent, ui_action)
		# a press that asks for a new scale stamps this tick, and the chip names
		# the scale for a few seconds (Chrome.scale_text)
		scale_at2 =
			match ui_action {
				Keep => model.scale_at
				_ => U64.max(tick, 1)
			}
		{ panel_on, raw, on_div, dragging, pane2, lay, full, shift, win, layout, d, pointer, seen, m0, clicks, save_now, pane_save2 } = UpdateCoach.pane_step({ model, d0, dk, ctrl, ui_percent, pixels, tick, directive })
		_ = if save_now {
			accp = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || pane_task!(accp, pane2))
		}
		# the capabilities go out after every load and whenever what the window
		# offers changes, once it knows (StateCoach.publish_due); one that did
		# not land is tried again when Sync.retries says, one publish at a
		# time, until one lands
		publish_now = model.stride_dir != "" and !(model.booting) and StateCoach.known(model.coach) and Sync.retries(model.publish, StateCoach.publish_due(model.coach), tick)
		_ = if publish_now {
			accb = { io, dir: model.stride_dir }
			coachb = model.coach.on
			Task.spawn!(program_input, || publish_task!(accb, tick, coachb))
		}
		publish2 = if (publish_now) { ..model.publish, busy: Bool.True } else model.publish
		map_landed = List.fold(
			program_input.messages,
			-1,
			|acc, msg|
				match msg {
					MapOpened(mo) =>
						match mo.row {
							Ok(_) => mo.id
							Err(_) => acc
						}
					_ => acc
				},
		)
		{ map_step, map_act, map_listed, map_open, map_card2 } = UpdateMap.press_step({ model, d, win, m0, clicks, map_landed })
		_ = if map_act.open >= 0 and !map_listed {
			acco = { io, dir: model.stride_dir }
			oid = map_act.open
			Task.spawn!(program_input, || map_open_task!(acco, oid))
		}
		# the rows the wheel moves the list under the pointer by, which every
		# list reads (UpdateLists.wheel_rows)
		{ rows: wheel_by, list_wheel2 } = UpdateLists.wheel_rows({ model, d, win, m0 })
		# the map's list of places: the row's button or a typed slash opens
		# it, it reads the raw keys while the views hold the keyboard, and it
		# opens the place picked from it (UpdateList.list_step); opening it asks
		# for the naming of every place still named by its sports
		listing = UpdateList.list_step({ model: { ..model, win, tick }, d, keys: if (coach_has_keys) dk else d0, m0, moved_pointer: m0.x != model.mouse_x or m0.y != model.mouse_y, measure: Scene.measure_of(model), wheel_by, clicks })
		naming2 = if (listing.opened) UpdateList.naming_asked(model) else model.map.naming
		# the map's places: a directive's place or session, the list, a click
		# on a place's segment or N opens another place (UpdateMap.place_pick),
		# which closes the card and the list, and a session opens its card;
		# the list opening closes the card too
		map_pick = UpdateMap.place_pick({ model, press: d.mouse.is_button_pressed(Left), next_key: d.is_key_pressed(KeyN) and !ctrl, m0, asked_place: if (directive.has_d) directive.place else -1, asked_map: if (directive.has_d) directive.map_id else -1, listed: listing.open_place })
		list2 = match map_pick {
			Keep => listing.list
			_ => StateMap.list_closed
		}
		map_card3 = if (listing.opened) Closed else UpdateMap.card_after(map_card2, map_pick, model)
		# nav clicks mirror the render geometry exactly (right-anchored pills)
		nav_click =
			if d.mouse.is_button_pressed(Left) {
				match Chrome.tab_at(win.w, model.nav, m0) {
					Ok(v) => U8.to_i64(v)
					Err(_) => -1
				}
			} else -1
		# the tabs' mode chips: week, log and year switch the day tab between
		# the plan, table and heat views, and zones and load switch the weeks
		# tab the same way, without leaving the tab
		day_mode = if (Days.is_day(model.view) and d.mouse.is_button_pressed(Left)) (Days.mode_at(model.win.w, m0.x, m0.y)) else if (Weeks.is_week(model.view) and d.mouse.is_button_pressed(Left)) (Weeks.mode_at(model.win.w, m0.x, m0.y)) else if (Map.is_map(model.view) and d.mouse.is_button_pressed(Left)) (Map.mode_at(model.win.w, m0.x, m0.y)) else -1
		view_input =
			if (nav_click >= 0) (
				match I64.to_u8_try(nav_click) {
					Ok(v9) => if (v9 == 6) (Weeks.from_pill(v9, model.view)) else if (v9 == 10) (Map.from_pill(v9, model.view)) else Days.from_pill(v9, model.view)
					Err(_) => model.view
				}
			)
			else if (day_mode >= 0) (
				match I64.to_u8_try(day_mode) {
					Ok(dm) => dm
					Err(_) => model.view
				}
			)
			else if (map_open >= 0) 2
			else if (d.is_key_pressed(KeyTab) and !(model.coach.on and ctrl)) (Days.next_view(model.view)) else model.view
		# a directive's place or session opens the map when it names no view
		# and the athlete is on another
		map_asked = match map_pick {
			Keep => Bool.False
			_ => !(Map.is_map(view_input))
		}
		# a directive's lift opens the lifts tab when it names no view and
		# the window holds that lift (UpdateLifts.asked)
		# a directive's mistake or muscle, judged in what it names: its lift
		# and that lift's refusal, its view, and the movement (UpdateDemo.judge);
		# only one that would be taken moves the athlete to the lifts tab
		asked9 = { mistake: directive.mistake, form: directive.form, muscle: directive.muscle }
		# a directive's exercise opens the coach's picks on it, as its lift
		# opens the athlete's own (LiftPicks.takes)
		exercise_asked = directive.has_d and LiftPicks.takes(directive.exercise, directive.lift)
		sub_pre =
			if exercise_asked {
				{ lift: "", exercise: directive.exercise }
			} else {
				match UpdateLifts.asked(model, directive.lift) {
					Ok(n) => { lift: n, exercise: "" }
					Err(_) => LiftPage.subject(model)
				}
			}
		ctx9 = {
			lift: sub_pre.lift,
			exercise: sub_pre.exercise,
			lift_why: if (directive.has_d) Directive.join_refusal(UpdateLifts.refusal(model, directive.lift), LiftPicks.refusal(directive.exercise, directive.lift)) else "",
			view: if (directive.has_d) directive.view else -1,
			shown: UpdateDemo.shown_for(model.lifts.demo, sub_pre),
		}
		lift_asked = directive.has_d and (UpdateLifts.asked(model, directive.lift).is_ok() or exercise_asked or UpdateDemo.would_take(model.lifts.demo.catalog, ctx9, asked9))
		view = if (directive.has_d and directive.view >= 0 and directive.view <= Directive.last_view) (
			match I64.to_u8_try(directive.view) {
				Ok(v8) => v8
				Err(_) => view_input
			}
		) else if (map_asked) 10 else if (lift_asked) 9 else view_input
		{ clicked_chip, range, walked, cursor } = UpdateBoard.range_step({ model, d, view, win, m0, directive, wheel_by })
		{ bests_off2, week_off2, health_off2, week_cursor2 } = UpdateLists.scroll_step({ model, d, win, m0, wheel_by })
		# the lifts page: a row's click, the keys, the find field's typing,
		# the wheel over the list, and a directive's lift (UpdateLifts.step)
		lifts1 = UpdateLifts.step({ model: { ..model, win }, d, keys: if (coach_has_keys) dk else d0, m0, view, wheel_by, lift: if (directive.has_d) directive.lift else "", exercise: if (exercise_asked) directive.exercise else "", measure: Scene.measure_of(model) })
		# the open lift's movement: its keys, the pointer over the stage, the
		# clock, and the catalogue and clip it asks for (UpdateDemo)
		demo_model = { ..model, win, full, shift, ui_scale: layout.scale, lifts: lifts1 }
		demo_at = demo_box_px(demo_model)
		demo_scale = if (layout.scale > 0.0) layout.scale else 1.0
		# The movement plays while its page shows and the window is not
		# minimised, and rests a minute after the last sign of life on the
		# page: a key, a click, the pointer over the stage, or a directive the
		# window applied, focused or not (UpdateDemo.plays_on). Its frames
		# judge the machine only while it plays and no recording paces the
		# window; a recording, whose frames come in fixed thirtieths of a
		# second, keeps it awake and works a whole pose out each frame; and a
		# still window holds its first pose.
		demo_plays = UpdateDemo.plays_on(lifts1.demo, { on_page: view == 9, minimized: program_input.window.minimization == Minimized })
		demo_recording = match program_input.capture {
			Active(_) => Bool.True
			_ => Bool.False
		}
		demo_pointer = { x: m0.x, y: m0.y, dx: (d.mouse.delta()).x / demo_scale, dy: (d.mouse.delta()).y / demo_scale, down: d.mouse.is_button_down(Left), wheel: (d.mouse.wheel_delta()).y }
		stage_box = (LiftFacts.page(demo_model)).stage
		over_stage = m0.x >= stage_box.x and m0.x <= stage_box.x + stage_box.w and m0.y >= stage_box.y and m0.y <= stage_box.y + stage_box.h
		demo_touched = UpdateDemo.touched({ directive: directive.has_d, on_page: view == 9, input: !(List.is_empty(d.events)) or List.any(d.keys, |k| k != 0) or d.mouse.is_button_pressed(Left) or (over_stage and (demo_pointer.dx != 0 or demo_pointer.dy != 0 or demo_pointer.wheel != 0)) })
		demo_sub = LiftPage.subject(demo_model)
		demo_step = UpdateDemo.step({
			demo: lifts1.demo,
			lift: demo_sub.lift,
			exercise: demo_sub.exercise,
			box: demo_at.pt,
			box_px: demo_at.px,
			keys: if (coach_has_keys or typing0) dk else d0,
			pointer: demo_pointer,
			dt: if (model.still) 0 else program_input.time.elapsed_seconds,
			active: view == 9,
			wants: held or (directive.has_d and (directive.mistake != "" or directive.muscle != "")),
			typing: lifts1.find.on,
			paced: demo_plays and !(model.still) and !demo_recording,
			live: view == 9 and program_input.window.minimization != Minimized and !(model.still),
			touched: demo_touched or demo_recording,
			tick,
			split: lifts1.demo.full and !demo_recording,
			act: if (view == 9 and d.mouse.is_button_pressed(Left)) LiftStage.click(demo_model, Scene.measure_of(demo_model), m0.x, m0.y) else NoAct,
		})
		demo_folder = if (lifts1.demo.dir == "") demo_checkout else lifts1.demo.dir
		_ = if demo_step.want.catalog {
			Task.spawn!(program_input, || DemoCatalogRead(demo_catalog_task!(io, demo_folder)))
		}
		_ = match demo_step.want.open {
			OpenClip(o) => Task.spawn!(program_input, || DemoOpened({ lift: o.lift, clip: o.clip, res: demo_open_task!(io, demo_folder, o.clip, o.facts) }))
			NoOpen => {}
		}
		_ = if demo_step.demo.body != lifts1.demo.body and model.stride_dir != "" {
			accb = { io, dir: model.stride_dir }
			body = demo_step.demo.body
			Task.spawn!(program_input, || DemoBodyStored(demo_body_task!(accb, body)))
		}
		demo_px = { w: demo_at.px.w, h: demo_at.px.h }
		demo_open = match demo_step.demo.shown {
			Open(_, _) => view == 9 and demo_px.w >= 1.0 and demo_px.h >= 1.0
			_ => Bool.False
		}
		demo_target = match demo_step.demo.target {
			Target(t) if t.w == demo_px.w and t.h == demo_px.h => demo_step.demo.target
			Refused(r) if r.w == demo_px.w and r.h == demo_px.h => demo_step.demo.target
			_ => if (demo_open) build_demo_rt!(demo_px, Window.read_scale!()) else demo_step.demo.target
		}
		# a directive's mistake, form or muscle, judged against the open lift's
		# movement and taken after the step, so a lift the same directive opens
		# keeps it (UpdateDemo.judge)
		demo_judged = if (directive.has_d) UpdateDemo.judge(demo_step.demo.catalog, { ..ctx9, lift: demo_sub.lift, exercise: demo_sub.exercise, shown: UpdateDemo.shown_for(demo_step.demo, demo_sub) }, asked9) else { set: Keep, why: "" }
		lifts2 = { ..lifts1, demo: { ..UpdateDemo.with_asked(demo_step.demo, demo_judged), target: demo_target } }
		m = m0
		# the settings view: a directive's setting the view takes, the frame's
		# clicks and keys, and the write they ask for, run in a task of its own
		set_why = if (directive.has_d and directive.id >= 0) UpdateSettings.refusal(model, directive.setting) else ""
		{ ui: set_ui2, ask: set_ask } = UpdateSettings.step({ model, d, d0: if (coach_has_keys) dk else d0, view, m, setting: if (directive.has_d and set_why == "") directive.setting else "", wheel_by })
		_ = match set_ask {
			Ok(a) if model.stride_dir != "" => {
				accw = { io, dir: model.stride_dir }
				Task.spawn!(program_input, || setting_task!(accw, a))
			}

			_ => {}
		}
		# S writes a PNG of the CURRENT view into ./captures. Spawned rather
		# than called inline: a screenshot waits for the end of a frame, and
		# update! is not one. The file carries the view's own name, so view 1,
		# the power view, captures as power.png and power.webm.
		# img/power-curve.png in the docs is a committed illustration, not a
		# capture.
		_ = if d.is_key_pressed(KeyS) {
			shot_name = Str.concat(Directive.view_basename(view), ".png")
			Task.spawn!(program_input, || key_shot_task!(io, shot_name))
		}
		# V toggles a recording (start_recording!), named for the view it
		# started on, in the format the window's system records
		# (Platform.recording_ext); until the load has asked the system, V
		# says the recording waits rather than guess a format
		v_pressed = d.is_key_pressed(KeyV)
		v_rec = Captures.recording_name(Directive.view_basename(view), model.rec_ext)
		_ = if v_pressed {
			match (program_input.capture, v_rec) {
				(Active(_), _) => Task.spawn!(program_input, || RecCmd(io.capture().stop!().map_err(|e| StopRefused(e))))
				(_, Ok(rec_name)) => Task.spawn!(program_input, || RecCmd(Captures.start_recording!(io, rec_name)))
				(_, Err(_)) => {}
			}
		}
		key_note2 = match (v_pressed, program_input.capture, v_rec) {
			(Bool.True, Active(_), _) => model.key_note
			(Bool.True, _, Err(_)) => (noted(model, RecWaits)).key_note
			_ => model.key_note
		}
		{ want_days, want_family } = UpdateCurve.window_step({ model, d, view, directive, clicked_chip, win, m0 })
		{ want_sport, want_sel, want_ghost } = UpdateTrace.keys_step({ model, d, view })
		{ dir_cursor, cursor_dir, cursor_why, week_cursor3, week_why } = UpdateBoard.directive_step({ model, view, directive, week_cursor2 })
		view2 = view
		{ row_hit, detail_day2, cursor2, cursor3, ahead3 } = UpdateBoard.row_step({ model, d, view, view2, win, m, layout, cursor_dir, cursor, dir_cursor, walked })
		# spawn unconditionally: detail_task! answers "no database path" itself,
		# so a missing directory shows that instead of loading... forever
		_ = if row_hit.hit and detail_day2 != "" {
			accd = { io, dir: model.stride_dir }
			unitsd = model.units
			dayd = detail_day2
			Task.spawn!(program_input, || detail_task!(accd, unitsd, dayd))
		}
		{ want_sel2, moving, trace_fetch, trace_gen2, wheel, trace_zoom2, trace_swipe2, trace_pan2, want_ghost2, want_sport2, layers2, ghost_gen2, ghost_fetch, ghost_loading2, ghost2, ghost_day2, ghost_dur2, trace2, segs2m, trace_splits2, trace_laps2, trace_sets2, trace_hr2, trace_wbal2, trace_cad2, trace_dur2, trace_day2, trace_unit2 } = UpdateTrace.switch_step({ model, d, tick, view, ctrl, m, layout, win, directive, map_open, want_sel, want_ghost, want_sport })
		_ = if trace_fetch {
			acc2 = { io, dir: model.stride_dir }
			units2 = model.units
			ids2 = model.trace.ids
			Task.spawn!(program_input, || trace_task!(acc2, units2, ids2, want_sel2, trace_gen2))
		}
		_ = if layers2 != model.trace.layers and model.stride_dir != "" {
			acc4 = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || layers_task!(acc4, layers2))
		}
		_ = if ghost_fetch {
			acc3 = { io, dir: model.stride_dir }
			ids3 = model.trace.ids
			Task.spawn!(program_input, || ghost_task!(acc3, ids3, want_ghost2, ghost_gen2))
		}
		# the window's update: U any time, and once when the boot load lands
		# if the last sync is over an hour old, which a still window never
		# does, since a run would change what it draws; one run at
		# a time
		boot_landed = model0.booting and !(model.booting)
		sync_go = Sync.starts(model.sync, d.is_key_pressed(KeyU) or (boot_landed and !(model.still) and Sync.due_on_open(model.last_sync, now)), model.stride_dir != "")
		_ = if sync_go {
			accy = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || sync_task!(accy))
		}
		sync2 = if (sync_go) Running({ since: tick }) else model.sync
		# the health tab's doctor run, in a task of its own after every load
		# lands, so no view waits for it; a newer run supersedes an older one
		health_go = model.health.due and model.stride_dir != ""
		health_gen2 = if (health_go) model.health.gen + 1 else model.health.gen
		_ = if health_go {
			accd = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || health_task!(accd, health_gen2))
		}
		health2 = if (model.health.due and model.stride_dir == "") Unread("the window was started without a stride directory") else model.health.read
		now_ms = program_input.time.simulation_nanos // 1_000_000
		{ coach_size, coach_starts, typing_on, typed, coach_read, coach2, sending, typing2 } = UpdateCoach.step!({ model, model0, d0, io, panel_on, dragging, lay, raw, now_ms, cycle: program_input.time.cycle_count })
		_ = if coach_starts {
			accc = { io, dir: model.stride_dir }
			cwdc = model.cwd
			Task.spawn!(
				program_input,
				|| {
					settings = match Load.open_db!(accc) {
						Ok(db) => { agent: Db.config_read!(db, Bus.agent_key), resume: Db.config_read!(db, Bus.resume_key) }
						Err(NoStrideDir) => { agent: Err("the window has no stride directory"), resume: Ok("") }
						Err(Unreachable) => { agent: Err("cannot open ${accc.dir}/db.sqlite"), resume: Ok("") }
					}
					st = Agent.start!(io, accc.dir, cwdc, (if (cwdc == "") "" else "${cwdc}/${Captures.capture_dir}"), settings, coach_size)
					# the line that says which agent runs, said the first time an
					# agent starts in the panel and recorded so it is said once;
					# a record that cannot be read or written says it again
					told = if st.told == "" {
						""
					} else {
						match Load.open_db!(accc) {
							Ok(db) =>
								if Db.told!(db) {
									""
								} else {
									_ = Db.store_told!(db)
									st.told
								}
							Err(_) => st.told
						}
					}
					TermStarted({ ..st, told })
				},
			)
		}
		# the emoji atlas is read once, on the panel's first start, so a
		# window whose panel never opens never reads it
		emoji_asks = coach_starts and StateCoach.atlas_unasked(model.coach.emoji)
		_ = if emoji_asks {
			acce = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || EmojiRead(Load.emoji_atlas!(acce)))
		}
		_ = match coach_read {
			Ok(sess) => Task.spawn!(program_input, || TermRead(Term.read!(sess)))
			Err(_) => {}
		}
		_ = match Term.session_of(model.coach.link) {
			Ok(sess) if !(List.is_empty(sending.send)) => {
				bytes = sending.send
				Task.spawn!(program_input, || TermTyped(Term.send!(sess, bytes)))
			}
			_ => {}
		}
		# a new screen keeps the window at its full frame rate for a moment
		coach_fresh = List.any(
			program_input.messages,
			|msg|
				match msg {
					TermRead(Fresh(_)) => Bool.True
					_ => Bool.False
				},
		)
		# a run that changed what the views read reloads them, as R does, and so
		# does a setting the engine stored
		sync_reload = sync_changed(program_input.messages) or setting_changed(program_input.messages)
		reload_spawned = want_days != model.curve.days or want_family != model.curve.family or d.is_key_pressed(KeyR) or sync_reload
		# The search of the window's PATH for a coaching agent, which offers the
		# panel while its flag is unset (core Bus.coach_offered): a task on the
		# first cycle, beside the first load, and again on R and after a
		# setting the window wrote, so an agent installed meanwhile is found;
		# never a frame's work, and a frame never waits on it.
		_ = if (model.booting and program_input.time.cycle_count == 0) or d.is_key_pressed(KeyR) or setting_changed(program_input.messages) {
			Task.spawn!(program_input, || AgentsSearched(Agent.found!(io, (Platform.system!(io)).system)))
		}
		# R is the full reload: every table, for an athlete who just synced,
		# and a sync that changed them runs it too. A chip is a curve change,
		# and takes load_curve_window!'s path.
		_ = if d.is_key_pressed(KeyR) or sync_reload {
			acc2r = { io, dir: model.stride_dir }
			cwd2 = model.cwd
			Task.spawn!(
				program_input,
				|| match Load.load_model!(acc2r, cwd2, want_days, want_family, Bool.False) {
					Ok(m2) => Reloaded(m2)
					Err(_) => ReloadFailed
				},
			)
		} else if want_days != model.curve.days or want_family != model.curve.family {
			acc3r = { io, dir: model.stride_dir }
			Task.spawn!(
				program_input,
				|| match Load.load_curve_window!(acc3r, want_days, want_family) {
					Ok(w) => CurveReloaded(w)
					Err(_) => CurveReloadFailed(want_days, want_family)
				},
			)
		}
		# per-chip, not one wide band: the gaps between chips are not
		# clickable and must not claim the pointer
		over_chip = (view2 == 0 and Segmented.hit(Board.range_control(model), m.x, m.y).is_ok()) or (view2 == 1 and (Curve.range_at(model, m.x, m.y).is_ok() or Curve.family_at(Curve.row_of(model), m.x, m.y) != "")) or m.y >= Theme.chip_top and m.y <= Theme.chip_bottom and ((view2 == 8 and Career.kind_chip_at(Career.kind_chips(model), m.x, m.y).is_ok()) or (Days.is_day(view2) and Days.mode_at(model.win.w, m.x, m.y) >= 0) or (Weeks.is_week(view2) and Weeks.mode_at(model.win.w, m.x, m.y) >= 0) or (Map.is_map(view2) and (Map.mode_at(model.win.w, m.x, m.y) >= 0 or Map.place_at(model, m.x, m.y) >= 0)))
		over_row = view2 == 3 and m.x >= 36.0 and m.x < Table.table_edge(win.w, detail_day2) and (
			match Table.row_at(Table.page_for(model, cursor2), m.y) {
				Row(_) => Bool.True
				None => Bool.False
			}
		)
		over_nav =
			match Chrome.tab_at(win.w, model.nav, m) {
				Ok(_) => Bool.True
				Err(_) => Bool.False
			}
		_ = Mouse.set_cursor!(if (on_div or dragging) ResizeEastWest else if (over_chip or over_row or over_nav or UpdateList.over_dot({ ..model, win, tick, map: { ..model.map, list: list2 } }, Scene.measure_of(model), m)) PointingHand else Default)
		{ spine_idx } = UpdateLists.career_step({ model, d, view, m })
		# a view switch stamps this tick, and render fades the new view in
		# from it; a click on the career view settles its sweep at once, since
		# zero means "no animation" to every consumer of view_anim
		view_anim = if (view != model.view) (tick) else if (view == 8 and d.mouse.is_button_pressed(Left)) (0) else model.view_anim
		# the first cycle of a boot: the window is already on screen showing
		# the splash, so the real load starts here, once, as the task R runs
		_ = if model.booting and program_input.time.cycle_count == 0 {
			acc0r = { io, dir: model.stride_dir }
			cwd0 = model.cwd
			Task.spawn!(
				program_input,
				|| match Load.load_model!(acc0r, cwd0, 90, boot_curve_family, Bool.False) {
					Ok(m2) => Reloaded(m2)
					Err(_) => ReloadFailed
				},
			)
		}
		# focus mirrors the screen: view, range, the crosshair day (a
		# projected one when the cursor has walked on into them), the session
		cur_day =
			if (cursor3 < 0) ""
			else if (ahead3 > 0) Board.ahead_day(model, ahead3)
			else {
				total3 = List.len(model.days)
				match I64.to_u64_try(cursor3) {
					Err(_) => ""
					Ok(cb3) =>
						if (cb3 >= total3) ""
						else match List.get(model.days, total3 - 1 - cb3) {
							Ok(dy) => dy
							Err(_) => ""
						}
				}
			}
		# the map's camera and open place, ahead of the focus row that names it
		{ map_drag2, map_cam2, map_moved2, map_place2, map_shown, map_rest, map_glide2, map_swipe2 } = UpdateMap.camera_step({ model, d, ctrl, win, m, layout, view2, tick, wheel, map_step, pane2, pick: map_pick, glides: UpdateMap.glides_on({ still: model.still, directive: directive.has_d, capture: Captures.capture_is_pending(model.pending_capture) }) })
		map_rests = Map.glide_rests(map_glide2, tick)
		map_jumped = Map.is_map(view2) and UpdateMap.jump_paints({ landed: landing.landed, glide: map_glide2, tick, painted: model.map.painted, shown: map_shown, r: Map.rect_of({ ..model, win }) })
		seen9 = if (view2 == 9) UpdateDemo.seen(lifts2.demo) else { exercise: "", mistake: "", form: "", muscle: "", why: "" }
		focus_now = {
			view: focus_view_code(view2),
			# the curve view's window IS its range; the other views report the
			# form board's
			range: if (view2 == 1) want_days
			else match U64.to_i64_try(range) {
				Ok(ri) => ri
				Err(_) => 90
			},
			cursor_day: cur_day,
			# both frame-true: a cached switch or summon lands this frame, and
			# the coach's readout must not trail it by one write
			trace_day: trace_day2,
			ghost_day: ghost_day2,
			# the ids answer "which session" where a day cannot, on a day that
			# carries two; -1 (no session) writes as NULL
			trace_id: UpdateTrace.id_at(model.trace.ids, want_sel2),
			ghost_id: (
				match I64.to_u64_try(want_ghost2) {
					Ok(gu5) => UpdateTrace.id_at(model.trace.ids, gu5)
					Err(_) => -1
				}
			),
			# beyond the session: the table's open panel day (drawn on the table
			# view only, so named there only), the trace's sport
			# filter and the career view's family, each '' (NULL) when none
			detail_day: (if (view2 == 3) detail_day2 else ""),
			sport: want_sport2,
			family: Career.spine_at(model.career.spines, spine_idx).fam,
			curve_family: want_family,
			curve_short: Curve.focus_short,
			# the session the map's card is up for, named while a map mode shows it
			map_id: Map.map_focus({ ..model, view: view2, map: { ..model.map, card: map_card3 } }),
			# what the plan's weather column says for today, named while the
			# plan view shows it
			weather: (if (view2 == 4) Plan.weather_focus(model) else ""),
			# the update: what the window's sync is doing, and the new
			# activities a finished run brought
			sync_state: Sync.focus_state(sync2),
			sync_new: Sync.focus_new(sync2),
			# the trace's layers the athlete has on, on every view, as the
			# sport filter is
			layers: Bus.layers_text(layers2),
			# the side with the keyboard while the coach panel is open
			pane: Pane.reported(pane2, model.coach.on),
			# the week picked on the weeks tab, by its Monday, named while the
			# tab shows; the bar under the pointer is not a pick
			week: (if (Weeks.is_week(view2)) week_cursor3 else ""),
			# the settings view's selected setting and what became of its last
			# write, named while the view shows
			setting: (if (view2 == Settings.view) Settings.focus_text({ ..model, settings: { ..model.settings, ui: set_ui2 } }) else ""),
			# the text size asked for, as a percent, on every view
			text_size: ui_percent,
			# the place the map is open on and every place, each as its row
			# writes it, named while a map mode shows two places or more
			place: Map.focus_place({ ..model, view: view2, map: { ..model.map, place: map_place2 } }),
			places: Map.focus_places({ ..model, view: view2 }),
			# the lift open on the lifts tab, named while it shows
			lift: (if (view2 == 9 and !(LiftPage.suggested({ ..model, lifts: lifts2 }))) (LiftPage.open_lift({ ..model, lifts: lifts2 })).map_ok(|l| l.exercise) ?? "" else ""),
			# what the lift's stage shows, named while the lifts tab shows: the
			# exercise the body does, the mistake and form in view, the muscle
			# shown alone, or why no movement shows (UpdateDemo.seen)
			demo: seen9.exercise,
			demo_mistake: seen9.mistake,
			demo_form: seen9.form,
			demo_muscle: seen9.muscle,
			demo_why: seen9.why,
		}
		# written when what the human sees changed, at most twice a second,
		# and on a heartbeat regardless: updated_at is the coach's liveness
		# signal, and a window idle on one view for an hour is still a window
		last_focus =
			if model.stride_dir != "" and ((focus_now != model.last_focus and Frame.crossed(model.tick, tick, Frame.ticks_per_second / 2)) or Frame.crossed(model.tick, tick, Frame.focus_beat_ticks)) {
				accf = { io, dir: model.stride_dir }
				known = Sync.recorded_why(model.focus_err)
				_ = Task.spawn!(program_input, || focus_task!(accf, focus_now, known))
				focus_now
			} else model.last_focus
		# the directive's outcome, reported by THIS frame - the one that
		# applied it. Every refusable field is named on refusal; a fully
		# honoured directive closes with none. "applied" means the frame
		# accepted and acted; async completions it started (a reload, a
		# cache-miss fetch) may still fail and recover by their own rules.
		rec_active = match program_input.capture {
			Active(_) => Bool.True
			_ => Bool.False
		}
		cap_pending = Captures.capture_is_pending(pending1)
		# a directive's recording is named for the view it lands on, in the
		# format the window's system records, and is refused by name until
		# the load has asked the system
		cap_name = Directive.view_basename(view2)
		dir_rec = Captures.recording_name(cap_name, model.rec_ext)
		rec_why = match dir_rec {
			Err(_) if directive.capture == "webm_start" => "capture webm_start: the window has not finished loading"
			_ => ""
		}
		refused9 = if (directive.has_d and directive.id >= 0) (Directive.join_refusal(Directive.refusals_for(UpdateCoach.judged(directive, model.coach.on), cursor_why, want_sel2, model.trace.sel, model.trace.ids, rec_active, cap_pending), Directive.join_refusal(UpdateCurve.curve_refusal(model.curve.keys, directive.family), Directive.join_refusal(UpdateCoach.pane_off_refusal(model.coach.on, directive.pane), Directive.join_refusal(UpdateLists.week_refusal(directive.cursor_day, week_why), Directive.join_refusal(rec_why, Directive.join_refusal(set_why, Directive.join_refusal(UpdateMap.place_refusal(model, directive.place, directive.map_id), Directive.join_refusal(UpdateLifts.refusal(model, directive.lift), Directive.join_refusal(LiftPicks.refusal(directive.exercise, directive.lift), demo_judged.why)))))))))) else ""
		# a capture the refusals let through waits on the host for its mark;
		# the test is the predicate that produced the refusal, so refusal text
		# elsewhere in the row cannot suppress it. The file is named for the
		# view the directive lands on; the start is called from this frame,
		# so the frame after it reads the host's answer
		cap_ok = directive.has_d and directive.id >= 0 and directive.capture != "" and Directive.capture_refusal_for(directive.capture, rec_active, cap_pending) == "" and rec_why == ""
		dir_rec_name = dir_rec ?? ""
		_ = if cap_ok and directive.capture == "webm_start" {
			_ = Captures.start_recording!(io, dir_rec_name)
			{}
		}
		_ = if (cap_ok and directive.capture == "webm_stop") (Task.spawn!(program_input, || RecCmd(io.capture().stop!().map_err(|e| StopRefused(e)))))
		rec_path2 =
			if (cap_ok and directive.capture == "webm_start") (Captures.capture_path(model.cwd, dir_rec_name))
			else match (v_pressed and !rec_active, v_rec) {
				(Bool.True, Ok(v_name)) => Captures.capture_path(model.cwd, v_name)
				_ => model.rec_path
			}
		# who started the recording that runs: the athlete's V or a directive
		rec_by_key2 =
			if (cap_ok and directive.capture == "webm_start") Bool.False
			else if (v_pressed and !rec_active) v_rec.is_ok()
			else model.rec_by_key
		wait9 = |name9, path9| { id: directive.id, refused: refused9, path: path9, name: name9, since: tick }
		pending2 =
			if (cap_ok and directive.capture == "png") (ArmedShot(wait9(Str.concat(cap_name, ".png"), Captures.capture_path(model.cwd, Str.concat(cap_name, ".png")))))
			else if (cap_ok and directive.capture == "webm_start") (AwaitingStart(wait9(dir_rec_name, rec_path2)))
			else if (cap_ok and directive.capture == "webm_stop") (AwaitingStop(wait9("", model.rec_path)))
			else pending1
		# the bus poll, at the panel's period (polls_bus says when)
		bus_polls = Directive.polls_bus({ due: Directive.bus_due(model.bus_clock, bus_clock, Directive.bus_period_ms(panel_on)), has_dir: model.stride_dir != "", out: bus_out, capture_pending: Captures.capture_is_pending(pending2), booting: model.booting })
		_ = if bus_polls {
			accp = { io, dir: model.stride_dir }
			lastp = model.last_directive.id
			tmodp = model.plan.day_mod
			Task.spawn!(program_input, || poll_task!(accp, lastp, tmodp))
		}
		# every other directive is marked by this frame, the one that applied it
		_ = if directive.has_d and directive.id >= 0 and model.stride_dir != "" and !cap_ok {
			accm = { io, dir: model.stride_dir }
			did = directive.id
			refm = refused9
			Task.spawn!(program_input, || MarkDone(mark_task!(accm, did, refm, "")))
		}
		# the picture is allocated the first time the map shows and follows
		# the framebuffer's pixels, the window's size times the display's
		# scale (Map.paint_picture!); it is repainted whenever what it holds
		# is not what the view shows, except mid-drag, where the old picture
		# slides with the cursor and the release repaints it, and mid-swipe,
		# where it is laid back scaled until the zoom is a notch from it or
		# the wheel rests (UpdateMap.tiles_step)
		dpi = Window.read_scale!()
		picture_px = { w: pixels.w * dpi.x, h: pixels.h * dpi.y }
		map_rt2 =
			if !(Map.is_map(view2)) {
				model.map.rt
			} else {
				match model.map.rt {
					Target(t) => if (t.w == picture_px.w and t.h == picture_px.h) model.map.rt else picture_rt!(picture_px, t.text)
					Refused(r) => if (r.w == picture_px.w and r.h == picture_px.h) model.map.rt else picture_rt!(picture_px, NoText)
					NoTarget => picture_rt!(picture_px, NoText)
				}
			}
		map_fresh = match (model.map.rt, map_rt2) {
			(Target(a), Target(b)) => a.w != b.w or a.h != b.h
			(_, Target(_)) => Bool.True
			_ => Bool.False
		}
		{ map_zoomed, map_resized, map_idle, map_spawn, map_gen2, planning, tile_plan, template } = UpdateMap.tiles_step({ model, win, layout, view2, tick, map_drag2, map_shown, map_rest, map_rests, map_swipe2 })
		_ = if map_spawn {
			accm2 = { io, dir: model.stride_dir }
			Task.spawn!(program_input, || map_task!(accm2, map_gen2))
		}
		List.for_each!(
			tile_plan.start,
			|k| {
				acct = { io, dir: model.stride_dir }
				Task.spawn!(program_input, || tile_task!(acct, k, template))
			},
		)
		map_source2 =
			if tile_plan.ask {
				accs2 = { io, dir: model.stride_dir }
				Task.spawn!(program_input, || source_task!(accs2))
				Asking
			} else {
				model.map.source
			}
		# heat's texture and shader are built the first time heat shows and
		# follow the window's pixels; a refusal is kept at its size
		map_heat2 =
			if view2 != 11 {
				model.map.heat
			} else {
				match model.map.heat {
					Ready(h) => if (h.w == pixels.w and h.h == pixels.h) model.map.heat else build_map_heat!(pixels)
					Unavailable(u) => if (u.w == pixels.w and u.h == pixels.h) model.map.heat else build_map_heat!(pixels)
					Unbuilt => build_map_heat!(pixels)
				}
			}
		{ map2, map_speed2, map_play2, map_marks2, map_paint2 } = UpdateMap.paint_step({ model, model0, d, win, view2, tick, map_heat2, map_fresh, map_zoomed, map_resized, map_idle, map_rests, map_jumped, map_shown, map_card2: map_card3 })
		glow2 =
			match model.glow {
				Ready(g9) => if (g9.gw == pixels.w and g9.gh == pixels.h) (model.glow) else build_glow!(pixels)
				Unbuilt => build_glow!(pixels)
				# a refusal is sticky at the size it happened; a resize retries
				Unavailable(u9) => if (u9.gw == pixels.w and u9.gh == pixels.h) (model.glow) else build_glow!(pixels)
			}
		glow_on2 = if (d.is_key_pressed(KeyG)) (!model.glow_on) else model.glow_on
		# full rate while anything on screen still moves: the splash, a
		# loading note, a view's arrival, a capture, a recording, playback
		# running, or a street-map tile on its way; a lift's movement asks its
		# own rate on top (UpdateDemo.frame_rate)
		busy = UpdateList.moving({ ..model, map: { ..model.map, list: list2 } }, tick) or Map.gliding(map_glide2, tick) or UpdateMap.waiting(model) or (view2 == 12 and !(map_play2.paused)) or Tiles.running(tile_plan.slots) > 0 or model.booting or reload_spawned or model.reloading or trace_fetch or model.trace.loading or ghost_loading2 or rec_active or Captures.capture_is_pending(pending2) or (view_anim > 0 and tick - view_anim < Frame.view_anim_ticks)
		# the athlete at work: any key, click, wheel notch or pointer move,
		# a resize, a directive from the coach, or a new screen on the coach
		# terminal
		# a key typed into the coach, a key held for repeat or input still on
		# its way to the helper counts as use as well
		typing_used = (typing_on and !(List.is_empty(d0.events))) or TermKeys.holding(typed.held) or !(List.is_empty(sending.out.queued)) or sending.out.busy
		used = !List.is_empty(d.events) or typing_used or List.any(d.keys, |k| k != 0) or pointer.x != 0.0 or pointer.y != 0.0 or wheel.x != 0.0 or wheel.y != 0.0 or d.mouse.is_button_down(Left) or d.mouse.is_button_down(Right) or win.w != model.win.w or win.h != model.win.h or directive.has_d or coach_fresh or pane2.open != model.pane.open or pane2.focus != model.pane.focus or dragging
		last_active = if (used) tick else model.last_active
		fps = UpdateDemo.frame_rate({ base: Frame.frame_rate({ busy, tick, last_active }), plays: UpdateDemo.plays_on(lifts2.demo, { on_page: view2 == 9, minimized: program_input.window.minimization == Minimized }), moving: demo_step.moving, full: Frame.full_fps })
		_ = Window.set_target_fps!(Capped(fps))
		Ok({ ..model, map: { ..model.map, data: map2, speed: map_speed2, marks: map_marks2, tiles: tile_plan.slots, source: map_source2, planned: (if (planning) { cam: map_rest, tick } else model.map.planned), plan_due: (model.map.plan_due and !planning) or listing.opened, list: list2, naming: naming2, heat: map_heat2, play: map_play2, painted_view: (if (map_paint2) view2 else model.map.painted_view), load: (if (map_spawn) Loading else model.map.load), gen: map_gen2, cam: map_cam2, moved: map_moved2, glide: map_glide2, place: map_place2, drag: map_drag2, swipe: map_swipe2, card: map_card3, rt: map_rt2, paint: map_paint2, painted: (if (map_paint2) map_shown else model.map.painted), sharpen: model.map.sharpen and !map_paint2, paint_tick: (if (map_paint2) tick else model.map.paint_tick) }, last_active, reloading: (if (reload_spawned) Bool.True else model.reloading), range, view: view2, cursor: cursor3, cursor_ahead: ahead3, rec_status: program_input.capture, pending_capture: pending2, rec_path: rec_path2, rec_by_key: rec_by_key2, key_note: key_note2, glow: glow2, glow_on: glow_on2, last_directive: (if (directive.has_d and directive.id >= 0) ({ id: directive.id, refused: refused9, result: "" }) else last_directive1), tick, view_anim, last_focus, bus_out: bus_out or bus_polls, bus_clock, win, ui_percent, ui_scale: layout.scale, mouse_x: m.x, mouse_y: m.y, pointer_seen: seen, list_wheel: list_wheel2, sync: sync2, now_secs: now, scale_at: scale_at2, pane: pane2, pane_save: pane_save2, publish: publish2, full, shift, mouse_in: m.y > (if (view2 == 0) (Board.geom(model)).top else if (view2 == 1) Curve.plot_top else Theme.pad_t) and m.y < win.h - Theme.pad_b, trace: { ..model.trace, zoom: trace_zoom2, swipe: trace_swipe2, pan: trace_pan2, sel: want_sel2, refetch: Bool.False, gen: trace_gen2, loading: (if (trace_fetch) Bool.True else if (moving) Bool.False else model.trace.loading), ghost_sel: want_ghost2, ghost_gen: ghost_gen2, ghost_loading: ghost_loading2, ghost: ghost2, ghost_day: ghost_day2, ghost_dur: ghost_dur2, samples: trace2, segs: segs2m, dur: trace_dur2, day: trace_day2, unit: trace_unit2, splits: trace_splits2, laps: trace_laps2, sets: trace_sets2, hr: trace_hr2, wbal: trace_wbal2, cadence: trace_cad2, layers: layers2, sport: want_sport2 }, curve: { ..model.curve, bests_off: bests_off2, days: want_days, family: want_family }, coach: { ..model.coach, link: coach2, typing: typing2, telling: (if (panel_on) model.coach.telling else ""), emoji: (if (emoji_asks) Reading else model.coach.emoji) }, settings: { ..model.settings, ui: set_ui2 }, health: { ..model.health, off: health_off2, read: health2, due: Bool.False, gen: health_gen2 }, career: { ..model.career, spine_idx: spine_idx }, lifts: { ..lifts2, demo: { ..lifts2.demo, full: fps == Frame.full_fps } }, weeks: { ..model.weeks, cursor: week_cursor3 }, plan: { ..model.plan, week_off: week_off2, detail_day: detail_day2, detail: (if (detail_day2 != model.plan.detail_day) [] else model.plan.detail) } })
	}
}

scene! : Model, Draw.Frame => Try({}, [Exit(I64)])
scene! = |model, frame| {
	# the recording badge's red dot while filming, rec_dot_room short of
	# its words at the footer's right end (Chrome.rec_text)
	_ = match Chrome.rec_text(model, Scene.measure_of(model)) {
		Ok(r) => if r.dot {
			frame.circle!({ center: { x: r.at.x - 10.0, y: r.at.y + 6.0 }, radius: 4.0, style: Draw.filled(Theme.alarm_c) })
		}
		Err(_) => {}
	}
	# the nav: one pill per tab, each visible and clickable, the active
	# tab's pill filled; TAB walks the same pills from the keyboard
	List.for_each!(
		Chrome.pills(model.win.w, model.nav),
		|x| {
			pill = x.box
			on2 = x.v == Map.group(Weeks.group(Days.group(model.view)))
			hov2 = model.mouse_x >= pill.x and model.mouse_x <= pill.x + pill.w and model.mouse_y >= pill.y and model.mouse_y <= pill.y + pill.h
			style2 = if (on2) (Draw.filled(Color.with_alpha(Theme.on_c, Theme.a_toggle_on))) else if (hov2) (Draw.filled(Color.with_alpha(Theme.ink, Theme.a_toggle_hot))) else Draw.filled(Theme.card)
			frame.rounded_rectangle!({ x: pill.x, y: pill.y, width: pill.w, height: pill.h, radius: 7.0, segments: 6, style: style2 })
			# the tab's Lucide icon, tinted in its pill's ink
			Chrome.nav_icon!(model, frame, x.v, pill, on2)
		},
	)
	# the health tab's gold dot, while doctor finds an area to check, on
	# the health pill drawn above
	_ = match Chrome.health_dot(model) {
		Ok(dot) => frame.circle!({ center: { x: dot.x + dot.w / 2.0, y: dot.y + dot.h / 2.0 }, radius: dot.w / 2.0, style: Draw.filled(Theme.gold_c) })
		Err(_) => {}
	}
	# the update chip under its words, which the chrome's text below writes;
	# a stacked title row's chip is the strip's (overlay!)
	if !(Chrome.stacked(model.win.w)) {
		Chrome.draw_sync!(model, frame)
	}
	# the chrome's text, over the shapes above, from the same definitions
	# every view registers as fixed text
	Scene.draw!(frame, model, Chrome.placed(model, Scene.measure_of(model)))
	# a tab's mode chips, under the view, which writes their labels
	if Days.is_day(model.view) {
		Days.draw_chips!(model, frame)
	}
	if Weeks.is_week(model.view) {
		Weeks.draw_chips!(model, frame)
	}
	drawn =
		if Map.is_map(model.view) {
			Map.draw!(model, frame)
		} else if model.view == Health.view {
			Health.draw!(model, frame)
		} else if model.view == Settings.view {
			Settings.draw!(model, frame)
		} else if model.view == 9 {
			Strength.draw!(model, frame)
		} else if model.view == 8 {
			Career.draw!(model, frame)
		} else if model.view == 7 {
			Ramp.draw!(model, frame)
		} else if model.view == 6 {
			Zones.draw!(model, frame)
		} else if model.view == 5 {
			Heat.draw!(model, frame)
		} else if model.view == 4 {
			Plan.draw!(model, frame)
		} else if model.view == 3 {
			Table.draw!(model, frame)
		} else if model.view == 2 {
			Trace.draw!(model, frame)
		} else if model.view == 1 {
			Curve.draw!(model, frame)
		} else {
			Board.draw!(model, frame)
		}
	# the XP rail rides the panel's left edge on every view - under the
	# crossfade veil, so it arrives with the view rather than over it
	Hud.rail!(model, frame)
	# the crossfade: for ten ticks after a switch, a panel-colored veil
	# fades off the incoming view - ease-out, cheap, and one rectangle
	age = model.tick - model.view_anim
	if model.view_anim > 0 and age < 10 {
		fade = 10 - age
		a = match U64.to_u8_try(fade * fade * 2) {
			Ok(v) => v
			Err(_) => 0
		}
		frame.rectangle!({ x: 16.0, y: 16.0 - model.shift, width: model.win.w - 32.0, height: model.win.h + model.shift - 32.0, style: Draw.filled(Color.with_alpha(Theme.panel, a)) })
	}
	drawn
}

# The boot splash, shown while the real load runs in its task and until
# Reloaded lands: the mark, img/splash-mark.png, above the words
# Chrome.splash places. The mark carries no ground of its own, every pixel
# off its strokes transparent, so it floats on the splash's clear, the
# Theme.bg the app views clear to, with no tile edge around it. It fades in
# over the first moments and breathes gently while the load works; the
# glow shader has nothing to add here. Without the PNG the splash is the
# words alone on the same ground: nothing is drawn in the mark's place.
splash! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
splash! = |model, frame| {
	frame.rectangle!({ x: 0.0, y: 0.0, width: model.win.w, height: model.win.h, style: Draw.filled(Theme.bg) })
	_ = match model.logo {
		Logo(lt) => {
			cx = model.win.w / 2.0
			cy = model.win.h / 2.0 - 30.0
			tf = U64.to_f32(model.tick)
			ar = if (tf > 42.0) (255.0) else tf * 6.0
			a8 = match F32.to_u8_try(ar) {
				Ok(av) => av
				Err(_) => 255.U8
			}
			sc = 1.0 + 0.015 * F32.sin(tf / 25.0)
			side = 264.0 * sc
			frame.texture!({ texture: lt, placement: Into({ x: cx - side / 2.0, y: (cy - 16.0) - side / 2.0, width: side, height: side }), tint: Color.with_alpha(Color.white, a8) })
			{}
		}
		NoLogo => {}
	}
	Scene.draw!(frame, model, Chrome.splash(model, Scene.measure_of(model), splash_slow_note(model.tick)))
	Ok({})
}

# A boot load that outlives splash_slow_secs says so on the splash and names
# the way out, so a stuck load never reads as a window still working. The
# boot task cannot be cancelled from the frame loop; R spawns a fresh load and
# ESC quits.
splash_slow_secs : U64
splash_slow_secs = 20

splash_slow_note : U64 -> Str
splash_slow_note = |tick|
	if (tick < splash_slow_secs * Frame.ticks_per_second) "" else "still loading after ${U64.to_str(tick // Frame.ticks_per_second)} s - R retries, ESC quits"

expect splash_slow_note(0) == ""
expect splash_slow_note(splash_slow_secs * Frame.ticks_per_second - 1) == ""
expect splash_slow_note(splash_slow_secs * Frame.ticks_per_second) == "still loading after 20 s - R retries, ESC quits"

# the camera that scales logical units by the UI scale; a scale the
# platform refuses, zero or not finite, draws at 1
zoomed : F32 -> Camera.Camera2D
zoomed = |k| Camera.default.with_zoom(k) ?? Camera.default

# UI zoom transforms geometry directly into the framebuffer. The optional
# bloom target uses window coordinates, with the same camera inside it;
# only the additive halo is sampled from a texture, never the base text.
scaled_scene! : Model, Draw.Frame => Try({}, [Exit(I64), ScopeLimit])
scaled_scene! = |model, frame| {
	_ = frame.with_camera!(zoomed(model.ui_scale), |f| Ok(backdrop!(model, f)))?
	_ = frame.with_camera!(shifted(model.ui_scale, model.shift), |f| scene!(model, f))?
	paint_demo!(model, frame)
	# the movement's chips, bars and words over its picture
	_ = if model.view == 9 {
		frame.with_camera!(shifted(model.ui_scale, model.shift), |f| Strength.draw_layer!(model, f))?
	} else {}
	frame.with_camera!(zoomed(model.ui_scale), |f| Ok(overlay!(model, f)))
}

# the UI scale's camera with the views moved down by a stacked title row's
# shift; with none it is the UI scale's camera
shifted : F32, F32 -> Camera.Camera2D
shifted = |k, dy| (zoomed(k).with_target({ x: 0.0, y: 0.0 - dy })) ?? zoomed(k)

# The window's ground and the views' panel, in the whole window's units,
# so a stacked title row's strip sits on the views' panel
backdrop! : Model, Draw.Frame => {}
backdrop! = |model, frame| {
	frame.rectangle!({ x: 0.0, y: 0.0, width: model.full.w, height: model.full.h, style: Draw.filled(Theme.bg) })
	panel!(frame, { x: 16.0, y: 16.0, w: model.win.w - 32.0, h: model.full.h - 32.0 })
}

# a panel of the window: its rounded ground, and depth without shaders, a
# whisper of vertical gradient over it and a falloff at its bottom edge,
# two gradient strips standing in for a vignette
panel! : Draw.Frame, Labels.Rect => {}
panel! = |frame, p| {
	frame.rounded_rectangle!({ x: p.x, y: p.y, width: p.w, height: p.h, radius: 14.0, segments: 10, style: Draw.filled(Theme.panel) })
	frame.rectangle_gradient_v!({ x: p.x, y: p.y, width: p.w, height: p.h * 0.4, color_top: Color.with_alpha(Theme.glow_c, 40), color_bottom: Color.with_alpha(Theme.panel, 0) })
	frame.rectangle_gradient_v!({ x: p.x, y: p.y + p.h - 80.0, width: p.w, height: 80.0, color_top: Color.with_alpha(Theme.bg, 0), color_bottom: Color.with_alpha(Theme.bg, 90) })
}

# Over the views, in the whole window's units: a stacked title row's
# wordmark and update chip, and while the coach panel is open, the coach's
# panel, the divider's handle, brighter while it is dragged, and a ring in
# the lit ink round the panel with the keyboard
overlay! : Model, Draw.Frame => {}
overlay! = |model, frame| {
	if Chrome.stacked(model.win.w) {
		Chrome.draw_sync!(model, frame)
		Scene.draw!(frame, model, Chrome.strip_placed(model, Scene.measure_of(model)))
	}
	if model.coach.on and model.pane.open {
		c = Pane.coach_of(model.full, model.win.w)
		coach_focus = Pane.coach_keys(model.pane)
		panel!(frame, c)
		TermView.draw!(model, c, coach_focus, frame)
		h = Pane.handle_of(model.full, model.win.w)
		frame.rounded_rectangle!({ x: h.x, y: h.y, width: h.w, height: h.h, radius: 2.0, segments: 4, style: Draw.filled(Color.with_alpha(Theme.ink_faint, if (model.pane.drag) Theme.a_focus else Theme.a_base)) })
		ring = if (coach_focus) c else { x: 16.0, y: 16.0, w: model.win.w - 32.0, h: model.full.h - 32.0 }
		frame.rounded_rectangle!({ x: ring.x + 1.0, y: ring.y + 1.0, width: ring.w - 2.0, height: ring.h - 2.0, radius: 13.0, segments: 10, style: Draw.outlined(Color.with_alpha(Theme.on_c, Theme.a_toggle_on), 2.0) })
	}
}

# The map's picture, repainted on the frames update! marks, before anything
# draws to the screen: a scope opened inside the glow's own offscreen pass
# would nest one target in another. In heat mode the routes are drawn on the
# same frames into heat's own texture with added colours, so a pixel's count
# is the segments drawn over it. A refused scope leaves the last picture
# standing.
paint_map! : Model, Draw.Frame => {}
paint_map! = |model, frame|
	if Map.is_map(model.view) and model.map.paint {
		match model.map.rt {
			Target(t) => {
				_ = frame.with_render_texture!(
					t.rt,
					|f| {
						f.clear!(Color.transparent)
						Ok(Map.paint_picture!(model, f))
					},
				)
				{}
			}
			_ => {}
		}
		match model.map.heat {
			Ready(h) if model.view == 11 => {
				_ = frame.with_render_texture!(
					h.rt,
					|f| {
						f.clear!(Color.transparent)
						f.with_blend_mode!(AddColors, |g| g.with_camera!(zoomed(model.ui_scale), |k| Ok(Map.paint_heat!(model, model.map.painted, k))))
					},
				)
				{}
			}
			_ => {}
		}
	}

# every frame draws the model still_frame gives, which is the model itself
# unless the window runs still
render! : Model, Draw.Frame => Try({}, [Exit(I64), ScopeLimit])
render! = |live, frame| {
	model = Still.still_frame(live)
	if !(model.booting) {
		paint_map!(model, frame)
	}
	if model.booting {
		frame.with_camera!(zoomed(model.ui_scale), |f| splash!(model, f))
	} else match model.glow {
		Ready(g) =>
			if model.glow_on {
				scaled_scene!(model, frame)?
				# a refused scope leaves the sharp base standing alone -
				# glow degrades, never the image under it
				_ = match frame.with_render_texture!(g.rt, |f| scaled_scene!(model, f)) {
					Err(_) => {}
					Ok(_) => {
						td : Draw.TextureDraw
						td = { texture: g.rt.texture(), source: Region(g.rt.source()), placement: Into({ x: 0.0, y: 0.0, width: g.gw, height: g.gh }) }
						_ = frame.with_blend_mode!(
							Additive,
							|f2|
								f2.with_shader!(
									g.shader,
									|f3| {
										f3.texture!(td)
										Ok({})
									},
								),
						)
					}
				}
				Ok({})
			} else scaled_scene!(model, frame)
		_ => scaled_scene!(model, frame)
	}
}

# ── the lift demo ─────────────────────────────────────────────────────────
# The lift demo library's folder: the one a package's launcher names with
# --demo=, an absolute path the window is granted to read, or else
# assets/demo/data under the launch directory, as in a checkout.
demo_arg_of : List(Str) -> Str
demo_arg_of = |args| (List.find_first(args, |a| Str.starts_with(a, "--demo="))).map_ok(|a| Str.drop_prefix(a, "--demo=")) ?? ""

demo_checkout : Str
demo_checkout = "assets/demo/data"

demo_dir_of : List(Str) -> Str
demo_dir_of = |args| if (demo_arg_of(args) == "") demo_checkout else demo_arg_of(args)

expect demo_dir_of(["stride-viz", "/h/.stride", "/h"]) == "assets/demo/data"
	and demo_dir_of(["stride-viz", "/h/.stride", "/h", "--demo=/Applications/Stride.app/Contents/Resources/demo/data"]) == "/Applications/Stride.app/Contents/Resources/demo/data"

# With --check-demo the window reads its library as a lift opens it, the
# catalogue, the goblet squat on the woman's body, its dumbbell and its
# skin picture, decoded, without drawing, says what it read or why it
# could not, and ends: the packages' check that each finds its library
# where its launcher says. The host ends an app that stops here with
# status 1 whatever code it gives, so the check reads the line.
check_demo! : App.Io, Str => I64
check_demo! = |io, dir_name| {
	said = match io.files().open_dir_read!(dir_name) {
		Err(_) => Err("the lift demo library is not at ${dir_name}")
		Ok(dir) =>
			match DemoDraw.read_text!(dir, "catalog.json") {
				Err(why) => Err(DemoData.say(why))
				Ok(text) =>
					match DemoCatalog.read(text) {
						Err(Corrupt(why)) => Err(why)
						Ok(entries) =>
							match DemoCatalog.find(entries, "dumbbell-goblet-squat") {
								Err(_) => Err("the catalogue has no goblet squat")
								Ok(e) =>
									match DemoDraw.check!(dir, DemoCatalog.clip_file(e, "female"), "female") {
										Err(why) => Err(DemoData.say(why))
										Ok(r) =>
											match Assets.decode_texture!({ format: Png, bytes: r.skin }) {
												Err(_) => Err("the skin picture does not decode")
												Ok(_) => Ok("opens the goblet squat from a catalogue of ${U64.to_str(List.len(entries))}: ${U64.to_str(r.frames)} frames on a body of ${U64.to_str(r.joints)} joints, ${U64.to_str(r.kits)} piece of equipment, the skin decoded")
											}
									}
							}
					}
			}
	}
	match said {
		Ok(s) => {
			_ = io.stdout().line!("check-demo: ${dir_name} ${s}")
			0
		}
		Err(why) => {
			_ = io.stderr().line!("check-demo: ${dir_name}: ${why}")
			1
		}
	}
}

demo_catalog_task! : App.Io, Str => Try(List(DemoCatalog.Entry), Str)
demo_catalog_task! = |io, dir_name| {
	dir = io.files().open_dir_read!(dir_name) ? |_| "the lift demo library is not at ${dir_name}"
	text = DemoDraw.read_text!(dir, "catalog.json") ? |why| DemoData.say(why)
	DemoCatalog.read(text).map_err(|Corrupt(s)| s)
}

# A clip opened on a task, and a line on the window's output saying which
# clip opened from which folder, or why it did not: the packages' shapes
# check reads it to know the launcher's folder is the one drawn from.
demo_open_task! : App.Io, Str, Str, DemoDraw.Facts => Try(DemoDraw.Loaded, Str)
demo_open_task! = |io, dir_name, clip, facts| {
	r = demo_load!(io, dir_name, clip, facts)
	_ = match r {
		Ok(_) => io.stdout().line!("lift demo: ${clip} opened from ${dir_name}")
		Err(why) => io.stdout().line!("lift demo: ${clip} did not open from ${dir_name}: ${why}")
	}
	r
}

demo_load! : App.Io, Str, Str, DemoDraw.Facts => Try(DemoDraw.Loaded, Str)
demo_load! = |io, dir_name, clip, facts| {
	dir = io.files().open_dir_read!(dir_name) ? |_| "the lift demo library is not at ${dir_name}"
	store = Assets.open!(dir, IgnoreManifest) ? |_| "the lift demo library's pictures cannot be opened"
	DemoDraw.load!(dir, store, clip, facts).map_err(DemoData.say)
}

# The body's room on the stage, in points as the scene places it and in
# the window's pixels as the 3D camera draws it: the scene's camera scales
# by the UI scale and moves the views down by a stacked title row's shift.
demo_box_px : Model -> { pt : Labels.Rect, px : Labels.Rect, fit : Labels.Rect }
demo_box_px = |model| {
	r = LiftStage.demo_rect(LiftStage.stage(model, Scene.measure_of(model)))
	pt = r.picture
	k = model.ui_scale
	# the body's box as a share of the picture, which the picture's pixels scale
	share = |a, b| if (b > 0.0) a / b else 0.0
	fit = { x: share(r.fit.x - pt.x, pt.w), y: share(r.fit.y - pt.y, pt.h), w: share(r.fit.w, pt.w), h: share(r.fit.h, pt.h) }
	{ pt, px: { x: pt.x * k, y: (pt.y + model.shift) * k, w: pt.w * k, h: pt.h * k }, fit }
}

# the open lift's movement over the stage, on the lifts view only
paint_demo! : Model, Draw.Frame => {}
paint_demo! = |model, frame|
	if model.view == 9 {
		match model.lifts.demo.shown {
			Open(_, run) if LiftPage.shows_body(model) =>
				match model.lifts.demo.target {
					Target(t) => {
						ground = run.look.ground
						at = demo_box_px(model)
						tw = (t.rt.texture()).width
						th = (t.rt.texture()).height
						# the ground left clear, so the stage's columns show beside the body
						_ = frame.with_render_texture!(
							t.rt,
							|f| {
								f.clear!(Color.with_alpha(Color.rgb(ground.r, ground.g, ground.b), 0))
								DemoDraw.draw_in!(f, run, { x: at.fit.x * tw, y: at.fit.y * th, w: at.fit.w * tw, h: at.fit.h * th }, tw, th)
							},
						)
						frame.texture!({ texture: t.rt.texture(), source: Region(t.rt.source()), placement: Into({ x: at.px.x, y: at.px.y, width: at.px.w, height: at.px.h }), tint: Color.white })
					}
					_ => {}
				}
			_ => {}
		}
	} else {
		{}
	}
