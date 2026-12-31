import core.Bus
import core.Series
import rr.App
import rr.Cmd
import rr.Assets
import rr.Draw
import rr.Files
import rr.Sqlite
import rr.Text
import rr.Texture
import Board
import Career
import CareerRaces
import CareerWork
import Chrome
import Curve
import Db
import DbTrace
import Directive
import DisplayScale
import Glyphs
import Heat
import NavIcons
import Pane
import Platform
import Plan
import Ramp
import StateHealth
import StateCoach
import StateLifts
import StateMap
import StateSettings
import StateTrace
import Table
import Theme
import Trace
import Ui
import UpdateTrace
import Zones

Load :: [].{

	# the athlete's directory and the authority to reach it, together: every
	# loader below opens its own handle from these, because a Dir may be opened
	# in init! or in a task and never in update!, and each task does its own open.
	Access : { io : App.Io, dir : Str }

	# The database the engine writes, opened from the declared directory. Opening
	# creates nothing that matters: the directory is the athlete's own and the
	# engine made it long before the window ran.
	open_db! : Access => Try(Sqlite.Database, [NoStrideDir, Unreachable])
	open_db! = |acc|
		if (acc.dir == "") Err(NoStrideDir)
		else match acc.io.files().open_dir!(acc.dir) {
			Err(_) => Err(Unreachable)
			Ok(d) => match acc.io.sqlite().open!(d, { path: "db.sqlite", busy_timeout_ms: Pane.busy_ms }) {
				Ok(db) => Ok(db)
				Err(_) => Err(Unreachable)
			}
		}

	# a file the athlete's directory holds, or [] when it does not
	stride_bytes! : Access, Str => List(U8)
	stride_bytes! = |acc, rel|
		if (acc.dir == "") []
		else match acc.io.files().open_dir_read!(acc.dir) {
			Err(_) => []
			Ok(d) => match Files.RelativePath.from_str(rel) {
				Ok(p) => d.read_bytes!(p) ?? []
				Err(_) => []
			}
		}

	# a file the checkout holds, or [] when it does not
	checkout_bytes! : Access, Str, Str => List(U8)
	checkout_bytes! = |acc, sub, name|
		match acc.io.files().open_dir_read!(sub) {
			Err(_) => []
			Ok(d) => match Files.RelativePath.from_str(name) {
				Ok(p) => d.read_bytes!(p) ?? []
				Err(_) => []
			}
		}

	# One face compiled into the window (Glyphs.face_file), at one size, its
	# atlas baked with `glyphs` past ASCII. A face that decodes to the
	# platform's own face instead (Glyphs.is_face) is named, and init! stops
	# the window on it: raylib's own face has other widths, so a window
	# drawing in it lays out and measures text the athlete never sees.
	brand_font! : Glyphs.Shipped, I32, Str => Try(Text.Font, [FaceUnreadable(Str)])
	brand_font! = |face, size, glyphs| {
		f = Glyphs.face_file(face)
		builtin = Draw.read_builtin_font!()
		match Draw.decode_font!({ format: Ttf, bytes: f.bytes, size, glyphs }) {
			Ok(font) if Glyphs.is_face(font, builtin) => Ok(font)
			_ => Err(FaceUnreadable(f.name))
		}
	}

	# an authored PNG from img/: the repo's in a dev checkout, ~/.stride/img
	# when launched from a packaged app (each package's launcher seeds it).
	# Err when neither place has it or it does not decode.
	img_texture! : Access, Str => Try(Texture.Texture, [NoImage])
	img_texture! = |acc, name| {
		from_checkout = checkout_bytes!(acc, "img", name)
		bytes = if (!List.is_empty(from_checkout)) from_checkout else stride_bytes!(acc, Str.concat("img/", name))
		if (List.is_empty(bytes)) Err(NoImage)
		else match Assets.decode_texture!({ format: Png, bytes }) {
			Ok(t) => Ok(t)
			Err(_) => Err(NoImage)
		}
	}

	# The coach panel's emoji atlas (Emoji), read from img/ as every image
	# is, on a task the panel's first start spawns. It is sampled smoothly,
	# since its pictures are drawn at the sizes the screen asks for.
	emoji_atlas! : Access => Try(Texture.Texture, [NoImage])
	emoji_atlas! = |acc|
		match img_texture!(acc, "emoji.png") {
			Ok(t) => {
				Assets.set_texture_filter!(t, Bilinear)
				Ok(t)
			}
			Err(e) => Err(e)
		}

	# the mark is splash-only, so nothing loads it outside boot
	load_logo! : Access, Bool => [NoLogo, Logo(Texture.Texture)]
	load_logo! = |acc, boot|
		if (!boot) NoLogo
		else match img_texture!(acc, "splash-mark.png") {
			Ok(t) => Logo(t)
			Err(_) => NoLogo
		}

	# Every icon loads once at boot, the weather's and the rest (NavIcons),
	# and Reloaded carries the boot model's textures forward, so a later load
	# has nothing to read. An icon missing from both places is left out, and
	# its place shows its words alone.
	load_icons! : Access, Bool => List({ name : Str, tex : Texture.Texture })
	load_icons! = |acc, boot| {
		var $icons = []
		if boot {
			for name in List.concat(Plan.sky_files, NavIcons.files) {
				match img_texture!(acc, name) {
					Ok(tex) => {
						$icons = List.append($icons, { name, tex })
					}
					Err(_) => {}
				}
			}
		}
		$icons
	}

	# The empty shape every loader falls back to: the boot skeleton the splash
	# renders over, and the answer when there is no database to read. The series
	# error is the only part that varies, and it is what the board prints on its
	# face, so a window that cannot reach the athlete's data says why.
	skeleton : Str -> _
	skeleton = |err|
		{ s: { data: [], days: [], last: { c: 0, a: 0, t: 0 }, err }, e: { day: "", name: "", ahead: 0, err: "" }, tm: "0 minutes", c: [], cpv: [], st: 0, tr: [], sg: [], du: 1.0, rd: { day: "", name: "", ago: -1, err: "" }, tids: [], nts: [], dsc: [], pl: [], wk: Db.no_week_load, pw: { done: 0, total: 0 }, wx: Db.no_forecast, bn: NoDirective, ht: [], hev: [], zw: [], hz: Unread, zb: Db.no_basis, ph: "", pe: "", rw: [], csp: [], ctm: [], cs: [], cfm: [], fl: [], nl: [], sd: { seed: 0.0, first: "", age: 0 }, ff: [], prs: [], tcache: [], un: Metric, cf: "Ride", keys: { power: [], pace: [], settings: [] }, ep: [], ow: [], ub: 0, sv: Db.empty_strength_view, ls: -1, ly: Bus.default_layers, co: Off, pn: Pane.closed, bd: "female", sn: Db.no_settings, wr: [], rb: [] }

	# Everything the window knows, rebuilt from the local stride sources in one
	# call: the database for every series, plus the engine's power-curve
	# command for the CP fit. boot=True builds the instant skeleton the splash
	# renders over, with no database and no engine call, so the window opens
	# on frame one; the real load runs in a spawned task that answers with
	# Reloaded, at launch and again on R.
	load_model! : Access, Str, I64, Str, Bool => Try(Ui.Model, [FontUnavailable, ResourceLimit, FaceUnreadable(Str)])
	load_model! = |acc, cwd, curve_days, curve_family, boot| {
		loaded = if boot {
			skeleton("")
		} else match open_db!(acc) {
			Ok(db) if Db.unwritten((Db.table_names!(db)) ?? ["daily_load"]) => {
				# before the first setup: the empty state, which names it; the
				# frame publishes the bus's capabilities after this load as after
				# any other, so steering and captures work from the first launch
				skeleton("")
			}
			Ok(db) => {
				# the engine migrates a database an older engine wrote before the
				# loaders read the views the migration creates
				Db.migrate_first!(acc.io.commands(), db)
				s = Db.load_series!(db)
				e = Db.load_event!(db)
				tm = Db.today_mod!(acc.io.commands(), db)
				# the curve the window opens on: the one asked for, or at launch, and
				# on every reload while it shows no curve, so a sync that records
				# one finds it, the athlete's most-trained family's (Db.default_curve)
				keys = Db.load_curve_keys!(db)
				cf = if (curve_family == "" or curve_family == Db.no_curve) Db.default_curve(keys, Db.load_top_family!(db, tm)) else curve_family
				c = Db.load_curve!(db, curve_days, tm, cf)
				tids = Db.load_trace_ids!(db)
				# ONLY the newest session is cached by the load. The roc-ray
				# SQLite binding marshals result rows one at a time, and each
				# session's downsampled trace is a long run of rows, so caching
				# the whole picker would delay the load by every session's rows.
				# A switch or ghost summon to an uncached session falls through
				# to the one-session load the cache-miss path spawns (trace_task!
				# / ghost_task!), so the cost is paid per session looked at.
				un = Db.units!(db)
				tcache = load_tcache!(acc.io.commands(), db, un, List.take_first(tids, 1))
				tr = match List.first(tcache) {
					Ok(t0) => t0.tr
					Err(_) => []
				}
				sg = match List.first(tcache) {
					Ok(t0) => t0.sg
					Err(_) => []
				}
				du = match List.first(tcache) {
					Ok(t0) => t0.du
					Err(_) => 1.0
				}
				st = Db.load_stale!(db)
				pl = Plan.with_unlinked(Db.load_plan_at!(db, tm), Db.load_unlinked_at!(db, tm))
				wk = Db.load_week_tss!(db, tm)
				pw = Db.load_plan_week_at!(db, tm)
				wx = Db.load_forecast!(db, tm)
				bn = Db.load_bus_note!(db, tm)
				rd = Db.load_ridden!(db)
				ht = Db.load_heat!(db)
				hev = Db.load_event_days!(db)
				zw = Db.load_zone_weeks!(db)
				hz = Db.load_hr_zones!(db)
				zb = Db.load_zone_basis!(db)
				ph = Db.load_plan_horizon!(db)
				pe = Db.load_plan_end!(db)
				cs = Db.load_career_sports!(db)
				wr = Db.load_works!(db)
				rb = Db.load_race_bests!(db)
				sfs = Career.cycle_fams(Db.load_spine_fams!(db), cs, wr, rb)
				csp = Db.load_career_spines!(db, sfs, tm)
				ctm = List.concat(Db.load_test_months!(db), Db.load_told_months!(db))
				cfm = Db.load_fam_months!(db)
				fl = Db.load_filled!(db)
				sd = Db.load_seed!(db)
				ff = Db.load_family_today!(db)
				rw = Db.load_ramp_weeks!(db)
				prs = Db.load_prs!(db, cf)
				ub = Db.load_unbested!(db, cf)
				ds = Db.load_day_sessions!(db)
				nts = ds.notes
				dsc = ds.counts
				nl = Db.unloaded_days(dsc)
				cpv = Db.load_curve_prev!(db, curve_days, tm, cf)
				sv = Db.load_strength_view!(db, tm)
				ep = Db.load_estimated_power!(db)
				ow = Db.load_told_owed!(db)
				ls = Db.last_sync!(db)
				ly = Db.load_layers!(db)
				co = Db.load_coach!(db)
				sn = Db.load_settings!(db)
				pn = Db.load_pane!(db)
				bd = Db.load_demo_body!(db)
				{ s, e, tm, c, cpv, st, tr, sg, du, rd, tids, nts, dsc, pl, wk, pw, wx, bn, ht, hev, zw, hz, zb, ph, pe, rw, csp, ctm, cs, cfm, fl, nl, sd, ff, prs, tcache, un, cf, keys, ep, ow, ub, sv, ls, ly, co, pn, bd, sn, wr, rb }
			}
			Err(NoStrideDir) => skeleton("no stride directory — the launcher passes it as the first argument")
			Err(Unreachable) => skeleton("cannot open ${acc.dir}/db.sqlite")
		}
		# the curve on screen: what the load chose, which is no curve
		# (Db.no_curve) for an athlete who trains no sport the power view reads,
		# the ride power curve when the database could not answer, and still
		# unchosen while booting; then the fit, which runs the engine, so the
		# skeleton skips it
		cf = if (boot) curve_family else loaded.cf
		ft = if (boot) ({ fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.False }, test: { value: 0.0, kind: "none", date: "none" }, thr: 0.0, thr_known: Bool.False, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }) else Db.load_fit!(acc.io.commands(), curve_days, cf)
		# each career page's threshold as the engine reads it today, the reason
		# it is absent and what sets one, from the page's curve command
		cwhy = if (boot) [] else Db.load_career_why!(
			acc.io.commands(),
			List.map(
				List.keep_if(loaded.csp, |s| !(CareerWork.is_work(s.kind)) and !(CareerRaces.is_races(s.kind))),
				|s| {
					fam: s.fam,
					signal: match Career.threshold_how(s.fam, s.kind) {
						Power => "power"
						Pace => "pace"
						NoThreshold => ""
					},
				},
			),
		)
		# the projection runs to the day load_plan_horizon! names, the later of
		# the written plan's last day and the next event, and the numbers and
		# the day-by-day series are the engine's own walk. The board holds the
		# walk through the plan's last session (Board.plan_span), and each range
		# draws its own share of that (Board.drawn)
		proj = if (boot or loaded.ph == "") Db.no_projection else Db.load_projection!(acc.io.commands(), loaded.ph)
		proj_days = if (proj.ok) Board.plan_span(proj.days, loaded.pe) else []
		# the event tile reads the engine's projection to the next event's own
		# date, the same walk when the horizon is that date and its own call
		# when the plan runs past it
		ev_proj =
			if (boot or loaded.e.day == "") Db.no_projection
			else if (loaded.e.day == loaded.ph) proj
			else Db.load_projection!(acc.io.commands(), loaded.e.day)
		ranges = [30.U64, 60, 90]
		# the event marker finds its day among the measured days and then the
		# projected ones, so an event the plan reaches is marked where it falls
		ev = Db.find_idx(List.concat(loaded.s.days, List.map(proj_days, |d| d.day)), loaded.e.day)
		# Quicksand carries prose; JetBrains Mono carries data. Small labels
		# use an atlas close to their displayed size: shrinking title-sized
		# glyphs to captions loses thin strokes between samples. Titles and
		# KPI digits have their own larger atlases. The two 24 px faces draw
		# every fresh text, so the boot bakes the characters past ASCII the
		# window draws into them, and Reloaded carries those two forward; a
		# reload's own copies only prepare text, like the larger atlases, and
		# a prepared copy draws only ASCII itself (Scene.draw!).
		baked = if (boot) Glyphs.baked else ""
		head = brand_font!(Prose, 24, baked)?
		title_font = brand_font!(Prose, 48, "")?
		mono_big = brand_font!(Data, 48, "")?
		mono = brand_font!(Data, 24, baked)?
		mk! = |txt, sz| Text.Run.{ content: txt, font: if (sz >= 24) title_font else head, size: sz }.prepare!()
		mkm! = |txt, sz| Text.Run.{ content: txt, font: mono, size: sz }.prepare!()
		mkb! = |txt, sz| Text.Run.{ content: txt, font: mono_big, size: sz }.prepare!()
		# a prose copy that keeps the string and size it was prepared from
		mkt! = |txt, sz| mk!(txt, sz).map_ok(|p| { p, s: txt, size: sz })
		as_of = Board.as_of(loaded.s.days)
		# the event tile prefers the future; an event inside the last week still
		# gets its "done" moment, in words that fit any sport; otherwise the slot
		# says so
		ev_tile =
			if loaded.e.day != "" {
				{ top: loaded.e.name, sub: if (loaded.e.ahead == 0) ("today, ${loaded.e.day}") else "in ${I64.to_str(loaded.e.ahead)}d, ${loaded.e.day}" }
			} else if loaded.rd.ago >= 0 and loaded.rd.ago <= 7 {
				{ top: loaded.rd.name, sub: "done, ${I64.to_str(loaded.rd.ago)}d ago" }
			} else {
				{ top: "no event planned", sub: Board.no_event_sub }
			}
		ev_name = Board.ev_name(head, ev_tile.top)
		initial_layout = DisplayScale.layout(DisplayScale.default_percent, { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) })
		Ok({
			title: mk!(Chrome.wordmark, 30)?,
			subs: [
				{ p: mk!(Board.sub_text(30, as_of), 15)?, r: 30.U64, chip: mkm!("30d", 12)? },
				{ p: mk!(Board.sub_text(60, as_of), 15)?, r: 60.U64, chip: mkm!("60d", 12)? },
				{ p: mk!(Board.sub_text(90, as_of), 15)?, r: 90.U64, chip: mkm!("90d", 12)? },
			],
			board: {
				kpis: [
					{ v: mkb!(Board.kpi_value(loaded.s.data, 0), 27)?, cap: mk!(Board.kpi_caption(0), 11)?, sel: 0.U8 },
					{ v: mkb!(Board.kpi_value(loaded.s.data, 1), 27)?, cap: mk!(Board.kpi_caption(1), 11)?, sel: 1.U8 },
					{ v: mkb!(Board.kpi_value(loaded.s.data, 2), 27)?, cap: mk!(Board.kpi_caption(2), 11)?, sel: 2.U8 },
				],
				leg_fit: mk!("Fitness", 15)?,
				leg_fat: mk!("Fatigue", 15)?,
				leg_form: mk!("Form", 15)?,
				ev_label: mkt!(loaded.e.name, 13)?,
				ev_found: ev.found,
				ev_idx: ev.idx,
				ev_warn: mkt!(if (loaded.e.err != "") loaded.e.err else loaded.rd.err, 13)?,
				ev_warn_found: loaded.e.err != "" or loaded.rd.err != "",
				stale: mk!(Board.stale_text(loaded.s.days), 13)?,
				stale_found: loaded.st > 0,
				ev_tile_name: List.map_try!(ev_name.lines, |l| mkt!(l, ev_name.size))?,
				ev_tile_proj: List.map_try!(Board.tile_lines(loaded.e.day, loaded.ph, proj, ev_proj), |l| mkt!(l, 10))?,
				proj: proj_days,
				proj_keys: List.map_try!(ranges, |r| mkt!(Board.key_text(loaded.pe, Board.drawn(proj_days, r)), 11).map_ok(|t| { r, t }))?,
				proj_check: List.map_try!(Board.check_key_text(proj.check), |l| mkt!(l, 11))?,
				ev_tile_sub: mkt!(ev_tile.sub, 11)?,
				ev_short: Board.ev_short_of(loaded.e.day, loaded.e.name, loaded.e.ahead, loaded.rd.name, loaded.rd.ago),
				laid: Unlaid,
				zero_note: mk!(Board.zero_text, 11)?,
				ridden_found: loaded.rd.ago >= 0 and loaded.rd.ago <= 7 and loaded.e.day != "",
				ridden_note: mkt!(Board.ev_line(head, loaded.rd.name, " done, ${I64.to_str(loaded.rd.ago)}d ago", 10.0), 10)?,
				fam_fit: loaded.ff,
				hint: mk!(Board.hint_text, 13)?,
				empty: mk!(Board.empty_text, 16)?,
			},
			view: 0,
			curve: {
				pts: loaded.c,
				prev: loaded.cpv,
				title: mk!(Curve.title_text(cf), 15)?,
				days: curve_days,
				family: cf,
				shown: { fam: cf, days: curve_days },
				keys: loaded.keys,
				est_power: loaded.ep,
				owed: loaded.ow,
				unbested: loaded.ub,
				hint: mk!(Curve.hint_text, 13)?,
				empty: mk!("no rides in the selected window - the curve has nothing to draw", 16)?,
				bests_off: 0,
				info: ft,
				prs: loaded.prs,
			},
			trace: {
				..StateTrace.initial,
				samples: loaded.tr,
				segs: loaded.sg,
				dur: loaded.du,
				ids: loaded.tids,
				day: match List.first(loaded.tids) {
					Ok(x) => x.day
					Err(_) => ""
				},
				unit: match List.first(loaded.tcache) {
					Ok(t1) => t1.un
					Err(_) => "W"
				},
				splits: match List.first(loaded.tcache) {
					Ok(t2) => t2.sp
					Err(_) => []
				},
				laps: match List.first(loaded.tcache) {
					Ok(t2) => t2.lp
					Err(_) => Db.no_laps
				},
				sets: match List.first(loaded.tcache) {
					Ok(t2) => t2.st
					Err(_) => { rows: [], pasted: Bool.False }
				},
				hr: match List.first(loaded.tcache) {
					Ok(t3) => t3.hr
					Err(_) => []
				},
				wbal: match List.first(loaded.tcache) {
					Ok(t4) => t4.wb
					Err(_) => DbTrace.no_wbal
				},
				cadence: match List.first(loaded.tcache) {
					Ok(t5) => t5.cd
					Err(_) => DbTrace.no_cad
				},
				layers: loaded.ly,
				cache: loaded.tcache,
			},
			units: loaded.un,
			plan: {
				table_hint: mk!(Table.hint_text, 13)?,
				table_title: mk!(Table.title_text, 15)?,
				table_head: List.map_try!(Table.head_texts, |t| mk!(t, 13))?,
				week_off: Plan.at_today,
				rows: loaded.pl,
				week_tss: loaded.wk,
				week: loaded.pw,
				wx: loaded.wx,
				heat_events: loaded.hev,
				day_mod: loaded.tm,
				heat_title: mk!(Heat.title_text, 15)?,
				heat_hint: mk!(Heat.hint_text, 13)?,
				title: mk!(Plan.title_text, 15)?,
				hint: mk!(Plan.hint_text, 13)?,
				detail_day: "",
				detail: [],
			},
			quitting: Bool.False,
			quit_tick: 0.U64,
			focus_cleared: Bool.False,
			quit_mark_pending: -1.I64,
			lifts: { ..StateLifts.initial(loaded.sv), demo: { ..StateLifts.no_demo, body: loaded.bd } },
			weeks: {
				cursor: "",
				zones: loaded.zw,
				hr_zones: loaded.hz,
				basis: loaded.zb,
				ramp: loaded.rw,
				ramp_title: mk!(Ramp.title_text, 15)?,
				ramp_hint: mk!(Ramp.hint_text, 13)?,
				zones_title: mk!(Zones.title_text, 15)?,
				zones_hint: mk!(Zones.hint_text, 13)?,
			},
			data: loaded.s.data,
			days: loaded.s.days,
			stride_dir: acc.dir,
			cwd: if (boot) cwd else Db.working_dir!(acc.io.commands(), cwd),
			tick: 0,
			last_active: 0,
			view_anim: 0,
			bus_out: Bool.False,
			bus_clock: 0,
			last_focus: { view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", curve_short: -1, map_id: -1, weather: "", sync_state: "", sync_new: 0, layers: "", pane: "", week: "", setting: "", text_size: -1, place: "", places: "", lift: "", demo: "", demo_mistake: "", demo_form: "", demo_muscle: "", demo_why: "" },
			day_notes: loaded.nts,
			day_counts: loaded.dsc,
			bus_note: loaded.bn,
			heat: loaded.ht,
			career: {
				spines: loaded.csp,
				tests: loaded.ctm,
				why: cwhy,
				fam_months: loaded.cfm,
				races: loaded.rb,
				spine_idx: 0,
				laid: Unlaid,
			},
			health: StateHealth.initial,
			career_sports: loaded.cs,
			works: loaded.wr,
			filled: loaded.fl,
			unloaded: loaded.nl,
			seed: loaded.sd,
			rec_status: Idle,
			pending_capture: NoCapture,
			rec_path: "",
			rec_ext: if (boot) "" else Platform.recording_ext((Platform.system!(acc.io)).system),
			key_note: { text: "", bad: Bool.False, at: 0 },
			glow: Unbuilt,
			last_directive: { id: -1.I64, refused: "", result: "" },
			glow_on: Bool.False,
			map: StateMap.initial,
			coach: StateCoach.initial(loaded.co),
			pane: loaded.pn,
			pane_save: { busy: Bool.False, again: Bool.False, err: "" },
			publish: { busy: Bool.False, err: "", landed: 0, fails: 0, due: 0 },
			full: { w: initial_layout.w, h: initial_layout.h },
			shift: 0.0,
			settings: StateSettings.initial(loaded.sn),
			nav: List.map_try!(Chrome.nav_views, |v| Ok({ p: mk!(Chrome.nav_name(v), 12)?, v }))?,
			status: mkt!(if (boot) "" else loaded.s.err, 16)?,
			has_error: !boot and loaded.s.err != "",
			booting: boot,
			# a freshly loaded model is never mid-reload; the flag is raised in
			# update! when a chip/R spawns the next load and cleared when it lands
			reloading: Bool.False,
			# a load starts no sync; update! starts one once the boot load lands
			sync: Idle,
			last_sync: loaded.ls,
			now_secs: 0,
			still: Bool.False,
			focus_err: Clear,
			scale_at: 0,
			logo: load_logo!(acc, boot),
			icons: load_icons!(acc, boot),
			font: mono,
			prose: head,
			range: 90.U64,
			mouse_x: 0.0,
			mouse_y: 0.0,
			win: { w: initial_layout.w, h: initial_layout.h },
			ui_percent: DisplayScale.default_percent,
			ui_scale: initial_layout.scale,
			mouse_in: Bool.False,
			pointer_seen: Bool.False,
			list_wheel: { key: 0, rest: 0.0 },
			cursor: -1,
			cursor_ahead: 0,
		})
	}

	# What a curve change (its window or its family) depends on: the curve over
	# the window and over the window before it, the curve's record rungs, and
	# the engine's fit and threshold. Everything else the model holds (the
	# series, the heat, the career, the plan, the trace) is the same whatever
	# the window says, so a chip click reads only these. R still runs the full
	# loader, which is what R is for.
	CurveWindow : { days : I64, fam : Str, prs : List(Db.PrRung), c : List(Db.CurvePt), cpv : List(Db.CurvePt), unbested : I64, title : Text.Prepared, info : Db.CurveInfo }

	load_curve_window! : Access, I64, Str => Try(CurveWindow, [FontUnavailable, ResourceLimit, FaceUnreadable(Str)])
	load_curve_window! = |acc, curve_days, curve_family| {
		read = match open_db!(acc) {
			Ok(db) => {
				tm = Db.today_mod!(acc.io.commands(), db)
				{ c: Db.load_curve!(db, curve_days, tm, curve_family), cpv: Db.load_curve_prev!(db, curve_days, tm, curve_family), prs: Db.load_prs!(db, curve_family), ub: Db.load_unbested!(db, curve_family) }
			}
			Err(_) => { c: [], cpv: [], prs: [], ub: 0 }
		}
		ft = Db.load_fit!(acc.io.commands(), curve_days, curve_family)
		# the same face and size the full loader prepares the title with, so a
		# window switch cannot re-set it in a different type; a prepared copy
		# draws only ASCII itself (Scene.draw!), so it bakes nothing past it
		head = brand_font!(Prose, 24, "")?
		Ok({
			days: curve_days,
			fam: curve_family,
			prs: read.prs,
			c: read.c,
			cpv: read.cpv,
			unbested: read.ub,
			title: Text.Run.{ content: Curve.title_text(curve_family), font: head, size: 15 }.prepare!()?,
			info: ft,
		})
	}

	# One cache entry per picker row it is given, in the same order: trace,
	# segments, duration, unit, splits, sets and W' balance. The load passes
	# only the newest row. Recursion because an effectful body cannot
	# reassign an outer var.
	load_tcache! : Cmd.Runner, Sqlite.Database, [Metric, Imperial], List(UpdateTrace.TraceId) => List({ tr : List(F32), hr : List(F32), sg : List(Db.Seg), du : F32, un : Str, sp : List(Series.Split), lp : Db.LapPanel, st : Db.StrengthLog, wb : DbTrace.Wbal, cd : DbTrace.Cad })
	load_tcache! = |runner, db, units, ids|
		match List.first(ids) {
			Err(_) => []
			Ok(te) => {
				tr9 = Db.load_trace!(db, te.id, te.chan)
				hr9 = Db.load_trace_hr!(db, te.id, te.chan)
				wb9 = DbTrace.load_wbal!(runner, db, te.id, te.chan)
				sg9 = Db.load_segs!(db, te.id)
				du9 = Db.load_dur!(db, te.id)
				cd9 = DbTrace.load_cad!(db, te.id, te.sport, sg9)
				# splits only where a pace trace draws them - the panel is the
				# pace channel's companion, and the arrays are only read once
				sp9 = if (te.chan == Db.pace_chan) (Db.load_splits!(db, te.id, Db.split_len_for(units, te.sport))) else []
				lp9 = if (te.chan == Db.pace_chan) (Db.load_lap_panel!(db, te.id)) else Db.no_laps
				st9 = if (Trace.strength_session(te.sport)) (Db.load_sets!(db, te.id)) else { rows: [], pasted: Bool.False }
				# the unit travels with the samples so a cache read needs no second
				# lookup into the picker row; prepend so picker order survives
				# without List.reverse, which this stdlib lacks
				List.prepend(load_tcache!(runner, db, units, List.drop_first(ids, 1)), { tr: tr9, hr: hr9, sg: sg9, du: du9, un: Db.trace_unit(te.chan, units, te.sport), sp: sp9, lp: lp9, st: st9, wb: wb9, cd: cd9 })
			}
		}

	# The window's capabilities, published from this binary's tables with
	# whether the window offers the coach panel (StateCoach.on), on a
	# connection of its own (Db.atomically! may close it): "" once they
	# land, else why they did not, which the header chip says until a later
	# publish lands. The frame publishes after every load and whenever what
	# it offers changes (StateCoach.publish_due), one publish at a time.
	publish! : Access, Bool => Str
	publish! = |acc, coach|
		match open_db!(acc) {
			Err(_) => "the database could not be opened"
			Ok(db) =>
				match Db.publish_caps!(db, Directive.caps_views, Directive.caps_fields, coach) {
					Ok(_) => ""
					Err(WriteFailed(why)) => why
				}
		}
}
