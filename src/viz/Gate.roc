import core.Words
import Board
import Career
import Chart
import Chrome
import Curve
import Db
import GateBoard
import GateCareer
import GateChrome
import GateCoach
import GateCurve
import GateDays
import GateDemo
import GateEmpty
import GateKit
import GateLifts
import GateMap
import GatePlaces
import GateTrace
import GateWeeks
import Heat
import Labels
import Marks
import Plan
import Ramp
import Segmented
import Strength
import Table
import Theme
import Trace
import Ui
import Zones
import "../../docs/design.md" as design_doc : Str
import "Agent.roc" as agent_src : Str
import "Board.roc" as board_src : Str
import "BestsNote.roc" as bests_note_src : Str
import "Career.roc" as career_src : Str
import "CareerRaces.roc" as career_races_src : Str
import "CareerTiles.roc" as career_tiles_src : Str
import "CareerWork.roc" as career_work_src : Str
import "Chart.roc" as chart_src : Str
import "Chrome.roc" as chrome_src : Str
import "Curve.roc" as curve_src : Str
import "Glyphs.roc" as glyphs_src : Str
import "Days.roc" as days_src : Str
import "Db.roc" as db_src : Str
import "DbBoard.roc" as db_board_src : Str
import "DbBus.roc" as db_bus_src : Str
import "DbCareer.roc" as db_career_src : Str
import "DbCurve.roc" as db_curve_src : Str
import "DbDays.roc" as db_days_src : Str
import "DbHealth.roc" as db_health_src : Str
import "DbKit.roc" as db_kit_src : Str
import "DbLifts.roc" as db_lifts_src : Str
import "DbMap.roc" as db_map_src : Str
import "DbSettings.roc" as db_settings_src : Str
import "DbState.roc" as db_state_src : Str
import "DbTiles.roc" as db_tiles_src : Str
import "DbTrace.roc" as db_trace_src : Str
import "DbWeeks.roc" as db_weeks_src : Str
import "DemoCatalog.roc" as demo_catalog_src : Str
import "DemoChips.roc" as demo_chips_src : Str
import "DemoData.roc" as demo_data_src : Str
import "DemoDraw.roc" as demo_draw_src : Str
import "DemoLod.roc" as demo_lod_src : Str
import "DemoPack.roc" as demo_pack_src : Str
import "DemoPose.roc" as demo_pose_src : Str
import "DemoStage.roc" as demo_stage_src : Str
import "DemoView.roc" as demo_view_src : Str
import "DisplayScale.roc" as display_scale_src : Str
import "../map/Bands.roc" as bands_src : Str
import "../map/Geo.roc" as geo_src : Str
import "Heat.roc" as heat_src : Str
import "Health.roc" as health_src : Str
import "Hud.roc" as hud_src : Str
import "Labels.roc" as labels_src : Str
import "Map.roc" as map_src : Str
import "Marks.roc" as marks_src : Str
import "MapList.roc" as map_list_src : Str
import "MapPicker.roc" as map_picker_src : Str
import "MapNames.roc" as map_names_src : Str
import "MapPlaces.roc" as map_places_src : Str
import "Motion.roc" as motion_src : Str
import "../map/Mvt.roc" as mvt_src : Str
import "Notch.roc" as notch_src : Str
import "PlaceMap.roc" as place_map_src : Str
import "Pane.roc" as pane_src : Str
import "../map/Pbf.roc" as pbf_src : Str
import "Plan.roc" as plan_src : Str
import "Platform.roc" as platform_src : Str
import "Ramp.roc" as ramp_src : Str
import "Scene.roc" as scene_src : Str
import "Scroll.roc" as scroll_src : Str
import "Segmented.roc" as segmented_src : Str
import "Settings.roc" as settings_src : Str
import "Digest.roc" as digest_src : Str
import "Emoji.roc" as emoji_src : Str
import "EmojiSet.roc" as emoji_set_src : Str
import "Shapes.roc" as shapes_src : Str
import "LiftFacts.roc" as lift_facts_src : Str
import "LiftList.roc" as lift_list_src : Str
import "LiftPicks.roc" as lift_picks_src : Str
import "LiftPage.roc" as lift_page_src : Str
import "LiftStage.roc" as lift_stage_src : Str
import "Strength.roc" as strength_src : Str
import "Sync.roc" as sync_src : Str
import "Table.roc" as table_src : Str
import "Term.roc" as term_src : Str
import "TermGrid.roc" as term_grid_src : Str
import "TermKeys.roc" as term_keys_src : Str
import "TermView.roc" as term_view_src : Str
import "Theme.roc" as theme_src : Str
import "../map/Tiles.roc" as tiles_src : Str
import "Trace.roc" as trace_src : Str
import "Ui.roc" as ui_src : Str
import "Weeks.roc" as weeks_src : Str
import "Wrap.roc" as wrap_src : Str
import "Zones.roc" as zones_src : Str
import "Captures.roc" as captures_src : Str
import "Directive.roc" as directive_src : Str
import "Frame.roc" as frame_src : Str
import "Load.roc" as load_src : Str
import "NavIcons.roc" as nav_icons_src : Str
import "Still.roc" as still_src : Str
import "StateBoard.roc" as state_board_src : Str
import "StateCareer.roc" as state_career_src : Str
import "StateCoach.roc" as state_coach_src : Str
import "StateCurve.roc" as state_curve_src : Str
import "StateHealth.roc" as state_health_src : Str
import "StateLifts.roc" as state_lifts_src : Str
import "StateMap.roc" as state_map_src : Str
import "StatePlan.roc" as state_plan_src : Str
import "StateSettings.roc" as state_settings_src : Str
import "StateTrace.roc" as state_trace_src : Str
import "StateWeeks.roc" as state_weeks_src : Str
import "UpdateBoard.roc" as update_board_src : Str
import "UpdateCoach.roc" as update_coach_src : Str
import "UpdateCurve.roc" as update_curve_src : Str
import "UpdateDemo.roc" as update_demo_src : Str
import "UpdateLifts.roc" as update_lifts_src : Str
import "UpdateLists.roc" as update_lists_src : Str
import "UpdateList.roc" as update_list_src : Str
import "UpdateMap.roc" as update_map_src : Str
import "UpdateSettings.roc" as update_settings_src : Str
import "UpdateTrace.roc" as update_trace_src : Str
import "main.roc" as main_src : Str
import "pack.roc" as pack_src : Str

Gate :: [].{
	# ── the label gate ──────────────────────────────────────────────────────
	# A headless layout pass of every view over fixture athletes at the
	# minimum, default and wide window sizes. Every scene's placed text, the
	# chrome's, the splash's, the XP sheet's and every hover card's included,
	# must hold no two overlapping boxes, no box outside its region and no
	# character the window draws no glyph for (Labels.check); on
	# every view no text may cover a shape but the one it is written inside
	# (Labels.covers), and no text may call a load TSS (wording); the boot
	# splash and the XP rail's sheet run the first check and the wording
	# rule. The athletes come from the sport families in core.Sports, one
	# per family plus a mixed one carrying a single session of a sport no
	# family holds, and every pace family is also drawn in imperial units.
	# Text is measured with headless fonts carrying the shipped faces'
	# advances, so the gate needs no font file.
	#
	# The gate is this module and one module per view beside it: each
	# Gate<View> holds that view's fixtures and expects, GateKit the
	# athletes, faces, sizes and judges they share, and this module the
	# source guards and the rules that read every view at once. Importing
	# every Gate<View> here puts their expects in the window's test run.

	# The modules whose literals hold the window's words, as source text:
	# every module of src/viz but the gate's own (this module and the
	# Gate<View> modules), whose literals are fixtures. Db's SQL, the columns
	# its decoders read and the keys its json_ readers read are skipped by
	# core.Words.literals itself.
	sources : List({ name : Str, src : Str })
	sources = [
		{ name: "Agent", src: agent_src },
		{ name: "Board", src: board_src },
		{ name: "BestsNote", src: bests_note_src },
		{ name: "Career", src: career_src },
		{ name: "CareerRaces", src: career_races_src },
		{ name: "CareerTiles", src: career_tiles_src },
		{ name: "CareerWork", src: career_work_src },
		{ name: "Chart", src: chart_src },
		{ name: "Chrome", src: chrome_src },
		{ name: "Curve", src: curve_src },
		{ name: "Days", src: days_src },
		{ name: "Db", src: db_src },
		{ name: "DbBoard", src: db_board_src },
		{ name: "DbBus", src: db_bus_src },
		{ name: "DbCareer", src: db_career_src },
		{ name: "DbCurve", src: db_curve_src },
		{ name: "DbDays", src: db_days_src },
		{ name: "DbHealth", src: db_health_src },
		{ name: "DbKit", src: db_kit_src },
		{ name: "DbLifts", src: db_lifts_src },
		{ name: "DbMap", src: db_map_src },
		{ name: "DbSettings", src: db_settings_src },
		{ name: "DbState", src: db_state_src },
		{ name: "DbTiles", src: db_tiles_src },
		{ name: "DbTrace", src: db_trace_src },
		{ name: "DbWeeks", src: db_weeks_src },
		{ name: "DemoCatalog", src: demo_catalog_src },
		{ name: "DemoChips", src: demo_chips_src },
		{ name: "DemoData", src: demo_data_src },
		{ name: "DemoDraw", src: demo_draw_src },
		{ name: "DemoLod", src: demo_lod_src },
		{ name: "DemoPack", src: demo_pack_src },
		{ name: "DemoPose", src: demo_pose_src },
		{ name: "DemoStage", src: demo_stage_src },
		{ name: "DemoView", src: demo_view_src },
		{ name: "DisplayScale", src: display_scale_src },
		{ name: "Bands", src: bands_src },
		{ name: "Geo", src: geo_src },
		{ name: "Glyphs", src: glyphs_src },
		{ name: "Heat", src: heat_src },
		{ name: "Health", src: health_src },
		{ name: "Hud", src: hud_src },
		{ name: "Labels", src: labels_src },
		{ name: "Map", src: map_src },
		{ name: "Marks", src: marks_src },
		{ name: "MapList", src: map_list_src },
		{ name: "MapPicker", src: map_picker_src },
		{ name: "MapNames", src: map_names_src },
		{ name: "MapPlaces", src: map_places_src },
		{ name: "Motion", src: motion_src },
		{ name: "Mvt", src: mvt_src },
		{ name: "Notch", src: notch_src },
		{ name: "PlaceMap", src: place_map_src },
		{ name: "Pane", src: pane_src },
		{ name: "Pbf", src: pbf_src },
		{ name: "Plan", src: plan_src },
		{ name: "Platform", src: platform_src },
		{ name: "Ramp", src: ramp_src },
		{ name: "Scene", src: scene_src },
		{ name: "Scroll", src: scroll_src },
		{ name: "Segmented", src: segmented_src },
		{ name: "Settings", src: settings_src },
		{ name: "Digest", src: digest_src },
		{ name: "Emoji", src: emoji_src },
		{ name: "EmojiSet", src: emoji_set_src },
		{ name: "Shapes", src: shapes_src },
		{ name: "LiftFacts", src: lift_facts_src },
		{ name: "LiftList", src: lift_list_src },
		{ name: "LiftPicks", src: lift_picks_src },
		{ name: "LiftPage", src: lift_page_src },
		{ name: "LiftStage", src: lift_stage_src },
		{ name: "Strength", src: strength_src },
		{ name: "Sync", src: sync_src },
		{ name: "Table", src: table_src },
		{ name: "Term", src: term_src },
		{ name: "TermGrid", src: term_grid_src },
		{ name: "TermKeys", src: term_keys_src },
		{ name: "TermView", src: term_view_src },
		{ name: "Theme", src: theme_src },
		{ name: "Tiles", src: tiles_src },
		{ name: "Trace", src: trace_src },
		{ name: "Ui", src: ui_src },
		{ name: "Weeks", src: weeks_src },
		{ name: "Wrap", src: wrap_src },
		{ name: "Zones", src: zones_src },
		{ name: "Captures", src: captures_src },
		{ name: "Directive", src: directive_src },
		{ name: "Frame", src: frame_src },
		{ name: "Load", src: load_src },
		{ name: "NavIcons", src: nav_icons_src },
		{ name: "Still", src: still_src },
		{ name: "StateBoard", src: state_board_src },
		{ name: "StateCareer", src: state_career_src },
		{ name: "StateCoach", src: state_coach_src },
		{ name: "StateCurve", src: state_curve_src },
		{ name: "StateHealth", src: state_health_src },
		{ name: "StateLifts", src: state_lifts_src },
		{ name: "StateMap", src: state_map_src },
		{ name: "StatePlan", src: state_plan_src },
		{ name: "StateSettings", src: state_settings_src },
		{ name: "StateTrace", src: state_trace_src },
		{ name: "StateWeeks", src: state_weeks_src },
		{ name: "UpdateBoard", src: update_board_src },
		{ name: "UpdateCoach", src: update_coach_src },
		{ name: "UpdateCurve", src: update_curve_src },
		{ name: "UpdateDemo", src: update_demo_src },
		{ name: "UpdateLifts", src: update_lifts_src },
		{ name: "UpdateLists", src: update_lists_src },
		{ name: "UpdateList", src: update_list_src },
		{ name: "UpdateMap", src: update_map_src },
		{ name: "UpdateSettings", src: update_settings_src },
		{ name: "UpdateTrace", src: update_trace_src },
		{ name: "main", src: main_src },
		{ name: "pack", src: pack_src },
	]

	# the modules that draw through Marks: every source above that imports
	# it, Marks itself aside
	marked : List({ name : Str, src : Str })
	marked = List.keep_if(sources, |f| f.name != "Marks" and Str.contains(f.src, "\nimport Marks\n"))
	# the expects of the modules main.roc wires (Frame, Still and the Update
	# modules) read these fixtures through Gate; each is defined in the gate
	# module of its view, or in GateKit
	# gate module of its view, or in GateKit
	board_models : List({ name : Str, model : Ui.Model })
	board_models = GateBoard.board_models

	lifts_models : List({ name : Str, model : Ui.Model })
	lifts_models = GateLifts.lifts_models

	plan_models : List({ name : Str, model : Ui.Model })
	plan_models = GateDays.plan_models

	table_models : List({ name : Str, model : Ui.Model })
	table_models = GateDays.table_models

	map_fixture : Db.MapData
	map_fixture = GateMap.map_fixture

	trip_fixture : Db.MapData
	trip_fixture = GateMap.trip_fixture

	empty_model : { w : F32, h : F32 } -> Ui.Model
	empty_model = GateKit.empty_model

	default_size : { w : F32, h : F32 }
	default_size = GateKit.default_size
}

# a first run in both faces: the empty board and the empty career say the
# first run's step, `stride setup` without a coach, then U to sync; a board
# one day long and a career one ride long say the history is short, not that
# it is empty
expect {
	says = GateKit.writes
	boards = |name| List.keep_if(GateBoard.board_models, |f| Str.starts_with(f.name, name))
	careers = |name| List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, name))
	faces = [{ measure: GateKit.measure, font: GateKit.data_font }, { measure: GateKit.builtin_measure, font: GateKit.builtin_font }]
	List.all(
		faces,
		|f| {
			board = |m| Board.owned({ ..m, font: f.font }, f.measure)
			career = |m| Career.owned({ ..m, font: f.font }, f.measure)
			List.all(boards("form with no data"), |e| says(board(e.model), Chrome.first_run_text(Chrome.answers(e.model))))
				and List.all(boards("form with one day"), |e| says(board(e.model), Board.one_day_text) and !(says(board(e.model), Board.empty_text)))
				and List.all(careers("empty career"), |e| says(career(e.model), Chrome.first_run_text(Chrome.answers(e.model))))
				and List.all(careers("one ride career"), |e| says(career(e.model), Career.one_month_text) and !(says(career(e.model), Career.empty_text)))
		},
	)
		and List.len(boards("form with one day")) == List.len(GateKit.sizes)
		and List.len(careers("one ride career")) == List.len(GateKit.sizes)
		and List.all([Board.empty_text, Career.empty_text], |t| Str.contains(t, "stride setup") and Str.contains(t, "press U to sync"))
}

# the source guard: no string literal in a module that writes the window's
# words uses an internal term bare, so a string no fixture reaches is held
# to the rule too; every module of src/viz but the gate's own is read
expect List.join(List.map(Gate.sources, |f| Words.findings(f.name, f.src))) == []
expect List.len(Gate.sources) == 114

# the highlight guard: the highlight (Theme.highlight_c, Chart's Highlight
# role) is named only by Theme, which defines it, Chart, which maps the
# role, Career, the one view that draws a new best, a threshold change
# and a test result, and Settings, which marks a setting changed within
# the last minute
expect List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "highlight_c") or Str.contains(f.src, "Highlight")), |f| f.name) == ["Career", "Chart", "Settings", "Theme"]

# the design reference names every design token, so a token added to
# assets/design/tokens.json is shown and explained in docs/design.md
expect List.all(Theme.tokens, |t| Str.contains(design_doc, "`${t.path}`")) and List.len(Theme.tokens) > 0

# The marks guard: every module that draws through Marks reaches colour,
# opacity and shape only through Theme and Marks (Marks.findings), so every
# chart in them wears the one style Marks and Theme define. The modules
# are found by their imports, and the charted views are pinned among them,
# so a view that stops importing Marks fails here rather than leaving the
# guard.
expect {
	window = List.map(Gate.sources, |f| f.name)
	marked = List.map(Gate.marked, |f| f.name)
	# each finding with its file and the first line that carries what it names
	at_line = |f, msg| {
		needle = (List.last(Str.split_on(msg, ": "))) ?? ""
		lines = Str.split_on(f.src, "\n")
		match List.find_first_index(lines, |l| !(Str.starts_with(Str.trim(l), "#")) and Str.contains(l, needle)) {
			Ok(i) => "src/viz/${f.name}.roc:${U64.to_str(i + 1)}: ${msg}"
			Err(_) => "src/viz/${f.name}.roc: ${msg}"
		}
	}
	found = List.join(List.map(Gate.marked, |f| List.map(Marks.findings(f.name, f.src, window, marked), |m| at_line(f, m))))
	if List.is_empty(found) {
		Bool.True
	} else {
		dbg found
		Bool.False
	}
}
expect {
	marked = List.map(Gate.marked, |f| f.name)
	List.all(["Board", "Career", "Chrome", "Curve", "Days", "Heat", "Map", "Plan", "Ramp", "Scroll", "Strength", "Table", "Trace", "Weeks", "Zones"], |n| List.contains(marked, n)) and !(List.contains(marked, "main"))
}

# The choice-row guard: every module that draws through Marks draws its
# choice rows through Segmented, which is pinned among them, so none names
# a segment's width or the fill a chosen or hovered option wears; the
# views with a choice row are pinned among the importers of Segmented.
expect {
	marked = List.map(Gate.marked, |f| f.name)
	segmented = List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "\nimport Segmented\n")), |f| f.name)
	List.contains(marked, "Segmented")
		and List.join(List.map(Gate.marked, |f| Segmented.findings(f.name, f.src))) == []
		and List.all(["Board", "Career", "Curve", "Days", "Map", "Weeks"], |n| List.contains(segmented, n))
}

# Placing the lifts measures every lift's name, and laying the page out
# below Full measures the numbers card, so a frame's cost grows each time
# it does either. A lifts frame does each once: draw! takes one frame_with,
# frame_with one LiftFacts.page, one LiftList.view and one LiftStage.drawn,
# and nothing on the frame's path lays the page out or places them afresh.
expect {
	src = Str.join_with(List.map(List.keep_if(Gate.sources, |f| f.name == "Strength"), |f| f.src), "")
	body = |name| (List.first(Str.split_on((List.get(Str.split_on(src, "\n\t${name} = "), 1)) ?? "", "\n\n"))) ?? ""
	calls = |text, name| List.len(Str.split_on(text, "${name}(")) - 1
	path = ["draw!", "shapes_with", "scene_with", "texts", "obstacles", "key_shapes", "charts_of"]
	afresh = ["LiftList.view", "LiftStage.drawn", "LiftFacts.page", "LiftFacts.card", "scene", "shapes", "marks", "charts", "boxes"]
	calls_afresh = |text| List.any(afresh, |n| List.any([" ", "(", "[", "\t"], |p| Str.contains(text, "${p}${n}(")))
	List.all(path, |n| body(n) != "" and !(calls_afresh(body(n))))
		and calls(body("draw!"), "frame_with") == 1
		and List.all(List.drop_first(path, 1), |n| calls(body(n), "frame_with") == 0)
		and calls(body("frame_with"), "LiftList.view") == 1
		and calls(body("frame_with"), "LiftStage.drawn") == 1
		and calls(body("frame_with"), "LiftFacts.page") == 1
}

# The window's update lays the lifts list out, its foot included, only on
# a frame that clicks or turns the wheel over the list (UpdateLifts.step),
# and seeks the open row's offset only on a frame whose keys or directive
# moved the open lift; every other frame reads the state as it stands.
expect {
	src = Str.join_with(List.map(List.keep_if(Gate.sources, |f| f.name == "UpdateLifts"), |f| f.src), "")
	calls = |text, name| List.len(Str.split_on(text, "${name}(")) - 1
	calls(src, "LiftList.view") == 1 and Str.contains(src, "if acted {\n\t\t\t\t\tv = LiftList.view(m1, measure, card)")
		and calls(src, "LiftList.kept_off") == 1 and Str.contains(src, "if (moved) { ..s3, off: LiftList.kept_off(")
}

# The box rule (docs/viz.md, "Boxes"): over every fixture of the views
# that list their boxes, no card or tile a view draws sits inside another
# or overlaps one. The check is proved on a real board: a card laid inside
# its chart's card is named.
expect GateKit.failures(|m| Labels.nested(Board.boxes(m)), GateBoard.board_models) == []
expect GateKit.failures(|m| Labels.nested(Zones.boxes(m, GateKit.measure)), GateWeeks.weeks_models(6)) == []
expect GateKit.failures(|m| Labels.nested(Ramp.boxes(m, GateKit.measure)), GateWeeks.weeks_models(7)) == []
expect GateKit.failures(|m| Labels.nested(Trace.boxes(m, GateKit.measure)), GateTrace.trace_models) == []
expect GateKit.failures(|m| Labels.nested(Table.boxes(m)), GateDays.table_models) == []
expect GateKit.failures(|m| Labels.nested(Plan.boxes(m)), GateDays.plan_models) == []
expect GateKit.failures(|m| Labels.nested(Heat.boxes(m)), GateDays.heat_models) == []
expect GateKit.failures(|m| Labels.nested(Career.boxes(m)), GateCareer.career_models) == []
expect GateKit.failures(|m| Labels.nested(Strength.boxes(m)), GateLifts.lifts_models) == []
# the power view, the reference the rule is drawn from, pads its cards by
# the one padding every other card and tile takes
expect Curve.inset == Theme.card_pad
expect {
	m = GateBoard.board_model(GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), GateKit.first_athlete, 0, 30, 1)
	chart = Board.chart_card(m)
	stray = Marks.figure("stray", Marks.room(chart))
	Labels.nested(Board.boxes(m)) == [] and Labels.nested(List.append(Board.boxes(m), stray)) == ["the stray card sits inside the chart card"]
}

# ── the chart module (Chart) ──────────────────────────────────────────
# The views that draw through Chart are found by their imports, and the
# form board and the career view are pinned among them; none of them calls a Marks series
# primitive itself, so every line, fill, bar, grid and dash they draw is
# the module's. The guard finds a primitive in code and passes one named
# in a comment.
expect {
	charted = List.keep_if(Gate.sources, |f| f.name != "Chart" and Str.contains(f.src, "\nimport Chart\n"))
	List.contains(List.map(charted, |f| f.name), "Board") and List.contains(List.map(charted, |f| f.name), "Career")
		and List.join(List.map(charted, |f| Chart.findings(f.name, f.src))) == []
		and Chart.findings("V", "s = Marks.line(pts, Theme.ctl_c)") == ["V draws a chart outside Chart: Marks.line("]
		and Chart.findings("V", "s = Marks.stack(b, parts, Up)\nt = Marks.grid_h(0.0, 1.0, 2.0)") != []
		and Chart.findings("V", "# Marks.area( in a comment\nx = Marks.card(b)") == []
}

# The power view and the session trace draw through Chart too, so the
# guard above holds them; it finds a dash or a hollow ring drawn
# outside the module.
expect {
	charted = List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "\nimport Chart\n")), |f| f.name)
	List.contains(charted, "Curve") and List.contains(charted, "Trace")
		and Chart.findings("V", "s = Marks.dashed(pts, Theme.tsb_c)") == ["V draws a chart outside Chart: Marks.dashed("]
		and Chart.findings("V", "s = Marks.hollow(p, Theme.ink_faint)") == ["V draws a chart outside Chart: Marks.hollow("]
}

# The weeks and lifts views draw through Chart too: zones' stacks and
# 80/20 line, load's bars and zero line, and the lifts' sparklines,
# session stacks and tonnage, so none of them sets its own texture.
expect {
	charted = List.map(List.keep_if(Gate.sources, |f| f.name != "Chart" and Str.contains(f.src, "\nimport Chart\n")), |f| f.name)
	List.all(["Zones", "Ramp", "Strength"], |n| List.contains(charted, n))
		and Chart.findings("V", "s = Marks.chip(b, c, Bool.False)\nt = Marks.baseline(0.0, 1.0, 2.0)") == ["V draws a chart outside Chart: Marks.baseline(", "V draws a chart outside Chart: Marks.chip("]
		and Chart.findings("V", "s = Marks.stub(b)\nt = Marks.trend(0.0, 1.0, Up, c)") == ["V draws a chart outside Chart: Marks.stub(", "V draws a chart outside Chart: Marks.trend("]
}

# The plan, the year's heat calendar and the map draw through Chart too,
# so the guard above holds each of them; the heat calendar's steps are
# the volume ramp's, read through Chart.
expect {
	charted = List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "\nimport Chart\n")), |f| f.name)
	List.all(["Heat", "Map", "Plan"], |n| List.contains(charted, n))
		and Heat.levels == Theme.volume_ramp
		and List.map([0, 1, 2, 3, 7], |i| Chart.color(Volume(i))) == List.append(Theme.volume_ramp, (List.last(Theme.volume_ramp)) ?? Theme.ink)
}

# The filled note, on every view that writes it. Three walks and a hike
# filled at the usual load for their sport on the board's last days, a lift
# scored from scaled heart rate among them, and a walk filled in September:
# the board counts every sport between the first and last day its range
# draws, the career page counts its own family over the whole arc, the load
# mode counts from its first drawn week, a lift from scaled heart rate
# beside sessions at the usual load is one count naming both, and each
# writes nothing when it holds none.
gate_filled : List(Db.Filled)
gate_filled = [{ sport: "Walk", day: "2026-09-01", scaled: False }, { sport: "Walk", day: "2026-11-10", scaled: False }, { sport: "Walk", day: "2026-11-10", scaled: False }, { sport: "WeightTraining", day: "2026-11-11", scaled: True }, { sport: "Walk", day: "2026-11-11", scaled: False }, { sport: "Hike", day: "2026-11-12", scaled: False }]

# a lift scored from scaled heart rate, alone
gate_scaled : List(Db.Filled)
gate_scaled = [{ sport: "WeightTraining", day: "2026-11-11", scaled: True }]

# A seeded start (Db.load_seed!) labels the form board while the seed still
# moves the numbers of the first day its range draws, on the key band's last
# row beside the filled sessions' note, inside the plot's card; a zero seed,
# or a history begun 90 days before that first day, is not labelled.
expect {
	a = GateKit.first_athlete
	List.all(
		GateKit.sizes,
		|sz| {
			at = |seed, filled| { ..GateBoard.board_model_in(GateKit.prose_font, GateKit.athlete_model(a, sz), a, 0, 30, 0), seed, filled }
			says = |m, note| List.any(Board.owned(m, GateKit.measure), |o| Str.contains(o.key, note))
			label = "your history starts on 2026-10-20, so fitness and fatigue start at 50.0, the average of its first four weeks"
			young = { seed: 50.0, first: "2026-10-20", age: 40 }
			Board.seed_text(at(young, [])) == label
				and Board.note_text(at(young, [])) == label
				and Board.note_text(at(young, gate_scaled)) == "includes 1 session scored from heart rate and your ratings · ${label}"
				and says(at(young, []), if (Theme.narrow(sz.w)) "your history starts" else label)
				and Board.seed_text(at({ ..young, age: 119 }, [])) != "" and Board.seed_text(at({ ..young, age: 120 }, [])) == ""
				and Board.seed_text(at({ seed: 0.0, first: "", age: 0 }, [])) == ""
				and !(says(at({ seed: 0.0, first: "", age: 0 }, []), "seeded"))
		},
	)
}

expect {
	a = GateKit.first_athlete
	List.all(
		GateKit.sizes,
		|sz| {
			at = |r, filled| { ..GateBoard.board_model_in(GateKit.prose_font, GateKit.athlete_model(a, sz), a, 0, r, 0), filled }
			says = |m, note| List.any(Board.owned(m, GateKit.measure), |o| Str.contains(o.key, note))
			Board.filled_text(at(30, gate_filled)) == "includes 5 sessions scored from your usual load for the sport, or from your ratings"
				and Board.filled_text(at(90, gate_filled)) == "includes 6 sessions scored from your usual load for the sport, or from your ratings"
				and says(at(30, gate_filled), if (Theme.narrow(sz.w)) "includes 5" else "includes 5 sessions scored from your usual load for the sport, or from your ratings")
				and Board.filled_text(at(30, gate_scaled)) == "includes 1 session scored from heart rate and your ratings"
				and says(at(30, gate_scaled), if (Theme.narrow(sz.w)) "includes 1" else "includes 1 session scored from heart rate and your ratings")
				and Board.filled_text(at(30, [{ sport: "Walk", day: "2026-09-01", scaled: False }])) == ""
				and Board.filled_text(at(30, [])) == ""
				and !(says(at(30, []), "usual load")) and !(says(at(30, []), "your ratings"))
				and List.all(List.keep_if(Board.owned(at(30, gate_filled), GateKit.measure), |o| Str.contains(o.key, "usual load")), |o| o.box.y + o.box.h <= (Board.geom(at(30, gate_filled))).top + 0.5)
		},
	)
}

expect {
	m = { ..GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), filled: gate_filled }
	page = |fam| { fam, kind: Career.no_trend, rows: [] }
	Career.filled_text(m, page("Walk")) == "includes 5 walking sessions scored from your usual load for the sport"
		and Career.filled_text(m, page("WeightTraining")) == "includes 1 ${Career.sport_word("WeightTraining")} session scored from heart rate and your ratings"
		and Career.filled_text(m, page("Run")) == ""
		and Career.filled_text(m, page("")) == "includes 6 sessions scored from your usual load for the sport, or from your ratings"
		and Career.filled_text({ ..m, filled: [] }, page("Walk")) == ""
		and List.all(List.keep_if(GateCareer.career_models, |f| Str.contains(f.name, "with filled sessions")), |f| List.any(Career.owned(f.model, GateKit.measure), |o| GateKit.opens(o.key, Career.filled_text(f.model, Career.spine_at(f.model.career.spines, f.model.career.spine_idx)))))
		and !(List.any(List.keep_if(GateCareer.career_models, |f| !(Str.contains(f.name, "with filled sessions"))), |f| List.any(Career.owned(f.model, GateKit.measure), |o| Str.contains(o.key, "usual load") or Str.contains(o.key, "your ratings"))))
}

expect {
	base = { ..GateKit.with_weeks(GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), |t| { ..t, ramp: GateWeeks.ramp_weeks_of(0) }), view: 7 }
	first_wk =
		match List.first(Ramp.drawn_bars(base, GateKit.measure)) {
			Ok(b) => b.w.wk
			Err(_) => ""
		}
	Ramp.filled_text({ ..base, filled: gate_filled }) == "includes 6 sessions scored from your usual load for the sport, or from your ratings"
		and Ramp.filled_text({ ..base, filled: [{ sport: "Walk", day: first_wk, scaled: False }, { sport: "Walk", day: "2026-08-01", scaled: False }] }) == "includes 1 session scored from your usual load for the sport"
		and Ramp.filled_text({ ..base, filled: gate_scaled }) == "includes 1 session scored from heart rate and your ratings"
		and Ramp.filled_text({ ..base, filled: [] }) == ""
		and Ramp.filled_text({ ..base, filled: gate_filled, weeks: { ..base.weeks, ramp: [] } }) == ""
		and List.any(Ramp.owned({ ..base, filled: gate_filled }, GateKit.measure), |o| Str.contains(o.key, "includes 6 sessions scored from your usual load for the sport, or from your ratings"))
		and !(List.any(Ramp.owned(base, GateKit.measure), |o| Str.contains(o.key, "usual load") or Str.contains(o.key, "your ratings")))
}

# A seeded start (Chrome.seed_note) labels the load mode's note row while
# the seed still moves its first drawn week, after the filled sessions'
# note; a zero seed, or one older than the drawn weeks by 90 days, is not
# labelled.
expect {
	base = { ..GateKit.with_weeks(GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), |t| { ..t, ramp: GateWeeks.ramp_weeks_of(0) }), view: 7 }
	young = { ..base, seed: GateKit.young_seed }
	Ramp.seed_text(young) == GateKit.young_seed_label
		and Ramp.note_text({ ..young, filled: gate_scaled }, GateKit.measure) == "includes 1 session scored from heart rate and your ratings - ${GateKit.young_seed_label}"
		and Ramp.seed_text({ ..young, seed: { ..GateKit.young_seed, age: 200 } }) == ""
		and Ramp.seed_text(base) == ""
		and Ramp.seed_text({ ..young, weeks: { ..young.weeks, ramp: [] } }) == ""
		and List.any(Ramp.owned(young, GateKit.measure), |o| Str.contains(o.key, GateKit.young_seed_label))
		and !(List.any(Ramp.owned(base, GateKit.measure), |o| Str.contains(o.key, "seeded")))
}

# The load mode's note states the share of the drawn weeks' load the
# engine estimated at the athlete's median, with what scores such a
# session, once that share matters (core Load.estimated_matters); below it,
# and with none, the note says nothing of it.
expect {
	base = { ..GateKit.with_weeks(GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), |t| { ..t, ramp: GateWeeks.ramp_weeks_of(0) }), view: 7 }
	est_of = |share| { ..base, weeks: { ..base.weeks, ramp: List.map(base.weeks.ramp, |w| { ..w, est: w.tss * share // 100 }) } }
	most = est_of(60)
	Str.ends_with(Ramp.estimated_text(most), "% of this load is estimated; a rating on Strava scores a session from your effort")
		and Str.contains(Ramp.note_text(most, GateKit.measure), "of this load is estimated")
		and List.any(Ramp.owned(most, GateKit.measure), |o| Str.contains(o.key, "of this load is estimated"))
		and Ramp.estimated_text(est_of(5)) == ""
		and Ramp.estimated_text(base) == ""
		and !(List.any(Ramp.owned(base, GateKit.measure), |o| Str.contains(o.key, "estimated")))
}

# The log labels a seeded start on its caption, after the page's position,
# while the seed still moves the oldest row on the page: scrolled back into
# the seeded days it says so, and on the newest page of an older history it
# does not.
expect {
	base = { ..GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), view: 3, data: GateKit.board_series(0), days: GateKit.series_days, day_notes: GateKit.day_notes_of(GateKit.first_athlete) }
	young = { ..base, seed: GateKit.young_seed }
	older = { ..base, seed: { ..GateKit.young_seed, age: 150 } }
	Table.seed_text(young) == GateKit.young_seed_label
		and Table.seed_text(older) == ""
		and Table.seed_text({ ..older, cursor: 60 }) == GateKit.young_seed_label
		and Table.seed_text(base) == ""
		and Table.caption_text("days 66-90 of 90", "") == "days 66-90 of 90"
		and Table.caption_text("days 66-90 of 90", GateKit.young_seed_label) == "days 66-90 of 90 - ${GateKit.young_seed_label}"
		and List.any(Table.owned(young, GateKit.measure), |o| Str.contains(o.key, GateKit.young_seed_label))
		and !(List.any(Table.owned(older, GateKit.measure), |o| Str.contains(o.key, "seeded")))
}

# The career view labels a seeded start in the fitness chart, from its
# title row to the threshold panel's title, apart from the filled
# sessions' count, on a page whose fitness line holds the history's first
# month; a page whose family began later, or a zero seed, is not
# labelled.
expect {
	m = { ..GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), seed: GateKit.young_seed }
	month = |fit| { month: "2026-08", load: 10, spine_v: 0, fit, partial: Bool.False }
	page = |fit| { fam: "Ride", kind: Career.no_trend, rows: [month(fit), month(40)] }
	label = "fitness starts on 2026-08-15 at the average of the history's first four weeks"
	seeded = List.keep_if(GateCareer.career_models, |f| Str.contains(f.name, "career seeded"))
	Career.seed_text(m, page(12)) == label
		and Career.seed_text(m, page(0)) == label
		and Career.seed_text(m, page(-1)) == ""
		and Career.seed_text({ ..m, seed: { seed: 0.0, first: "", age: 0 } }, page(12)) == ""
		and List.any(seeded, |f| List.any(Career.owned(f.model, GateKit.measure), |o| Str.contains(o.key, label)))
		and List.all(seeded, |f| List.all(List.keep_if(Career.owned(f.model, GateKit.measure), |o| Str.contains(o.key, "fitness starts on")), |o| o.box.y >= (Career.geom(f.model)).titles.fit - 1.0 and o.box.y + o.box.h <= (Career.geom(f.model)).titles.th))
		and !(List.any(List.keep_if(GateCareer.career_models, |f| !(Str.contains(f.name, "seeded"))), |f| List.any(Career.owned(f.model, GateKit.measure), |o| Str.contains(o.key, "first four weeks"))))
}

# The lifts page is one page in two modes, the athlete's own lifts and the
# coach's picks: no module but LiftFacts.page lays it out, so neither mode
# can grow a second layout of its own, and Strength alone lists the cards
# it draws.
expect {
	srcs = List.keep_if(Gate.sources, |s| s.name != "LiftPage")
	layouts = List.map(List.keep_if(srcs, |s| Str.contains(s.src, "LiftPage.layout_with(")), |s| s.name)
	figures = List.map(List.keep_if(Gate.sources, |s| Str.contains(s.src, "Marks.figure(\"lifts\"")), |s| s.name)
	layouts == ["LiftFacts"] and figures == ["Strength"]
}
