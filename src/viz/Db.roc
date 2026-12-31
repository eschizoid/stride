import rr.Sqlite
import rr.Cmd
import DbBoard
import DbBus
import DbCareer
import DbCurve
import DbDays
import DbHealth
import DbKit
import DbLifts
import DbMap
import DbSettings
import DbState
import DbTiles
import DbTrace
import DbWeeks

Db :: [].{
	# The database schema the window's queries read: the engine's
	# `schema_version`, which the e2e suite holds this copy equal to. The
	# engine migrates a database whenever it opens one, and the window only
	# reads, so a database an older engine last wrote lacks the views the
	# window's loaders query until some `stride` command opens it.
	engine_schema : I64
	engine_schema = 89

	# Brings a database behind engine_schema up to it before the window
	# reads it, by having the engine open it once with a command that
	# changes nothing else; a database already current is left alone. A
	# `stride` that cannot run, or is older than the window, leaves the
	# database where it was, and the loaders take their fallbacks.
	migrate_first! : Cmd.Runner, Sqlite.Database => {}
	migrate_first! = |runner, db| {
		version = match db.query!("SELECT user_version AS v FROM pragma_user_version", []) {
			Ok(rows) => (List.first(rows)).map_ok(|r| r.i64("v") ?? 0).ok_or(0)
			Err(_) => 0
		}
		if version < engine_schema {
			_ = runner.run_utf8!({ program: "stride", args: ["config", "get", "timezone"] })
			{}
		}
	}

	# Every other window module reads the database through the names below.
	# Each is defined in the Db<View> module it names, where a query sits
	# beside its row decoder, or in DbKit, which the queries share.

	ascii_safe = DbKit.ascii_safe
	sentence = DbKit.sentence
	grouped = DbKit.grouped
	num_unit = DbKit.num_unit
	duration_text = DbKit.duration_text
	fmt_i = DbKit.fmt_i
	fmt_f = DbKit.fmt_f
	reading = DbKit.reading
	load_text = DbKit.load_text
	table_names! = DbKit.table_names!
	unwritten = DbKit.unwritten
	load_day_notes! = DbKit.load_day_notes!
	load_day_sessions! = DbKit.load_day_sessions!
	DaySessions : DbKit.DaySessions
	today_mod! = DbKit.today_mod!
	config_read! = DbKit.config_read!
	last_sync! = DbKit.last_sync!
	working_dir! = DbKit.working_dir!
	Filled : DbKit.Filled
	Seed : DbKit.Seed
	load_filled! = DbKit.load_filled!
	unloaded_days = DbKit.unloaded_days
	load_seed! = DbKit.load_seed!
	Work : DbKit.Work
	load_works! = DbKit.load_works!
	work_of = DbKit.work_of
	units! = DbKit.units!
	note_for = DbKit.note_for
	with_today = DbKit.with_today
	load_cell = DbKit.load_cell
	held = DbKit.held
	cap_name = DbKit.cap_name
	json_string = DbKit.json_string
	json_number = DbKit.json_number

	SettingsRead : DbSettings.SettingsRead
	no_settings = DbSettings.no_settings
	load_settings! = DbSettings.load_settings!
	Written : DbSettings.Written
	write_setting! = DbSettings.write!

	Point : DbBoard.Point
	point_of = DbBoard.point_of
	event_unreadable_text = DbBoard.event_unreadable_text
	load_error_text = DbBoard.load_error_text
	load_series! = DbBoard.load_series!
	load_stale! = DbBoard.load_stale!
	load_ridden! = DbBoard.load_ridden!
	load_event! = DbBoard.load_event!
	FamFit : DbBoard.FamFit
	load_family_today! = DbBoard.load_family_today!
	load_plan_horizon! = DbBoard.load_plan_horizon!
	load_plan_end! = DbBoard.load_plan_end!
	Projection : DbBoard.Projection
	ProjCheck : DbBoard.ProjCheck
	ProjDay : DbBoard.ProjDay
	no_projection = DbBoard.no_projection
	load_projection! = DbBoard.load_projection!
	find_idx = DbBoard.find_idx

	CurvePt : DbCurve.CurvePt
	Fit : DbCurve.Fit
	CurveInfo : DbCurve.CurveInfo
	no_due = DbCurve.no_due
	Due : DbCurve.Due
	load_curve! = DbCurve.load_curve!
	load_curve_prev! = DbCurve.load_curve_prev!
	CurveKeys : DbCurve.CurveKeys
	load_curve_keys! = DbCurve.load_curve_keys!
	load_estimated_power! = DbCurve.load_estimated_power!
	load_told_owed! = DbCurve.load_told_owed!
	load_top_family! = DbCurve.load_top_family!
	default_curve = DbCurve.default_curve
	resolve_setting = DbCurve.resolve_setting
	recorded_settings = DbCurve.recorded_settings
	KeySettings : DbCurve.KeySettings
	no_curve = DbCurve.no_curve
	PrRung : DbCurve.PrRung
	load_prs! = DbCurve.load_prs!
	load_unbested! = DbCurve.load_unbested!
	load_fit! = DbCurve.load_fit!
	parse_fit = DbCurve.parse_fit
	CurveEff : DbCurve.CurveEff
	no_eff = DbCurve.no_eff

	CareerMonth : DbCareer.CareerMonth
	SpineFam : DbCareer.SpineFam
	CareerSpine : DbCareer.CareerSpine
	CareerSport : DbCareer.CareerSport
	load_spine_fams! = DbCareer.load_spine_fams!
	load_career_spines! = DbCareer.load_career_spines!
	load_test_months! = DbCareer.load_test_months!
	load_told_months! = DbCareer.load_told_months!
	told_start = DbCareer.told_start
	told_end = DbCareer.told_end
	spine_scale = DbCareer.spine_scale
	spine_value = DbCareer.spine_value
	load_career_sports! = DbCareer.load_career_sports!
	FamMonth : DbCareer.FamMonth
	load_fam_months! = DbCareer.load_fam_months!
	load_career_why! = DbCareer.load_career_why!
	RaceBest : DbCareer.RaceBest
	race_sport = DbCareer.race_sport
	load_race_bests! = DbCareer.load_race_bests!

	DayLine : DbDays.DayLine
	load_plan_week_at! = DbDays.load_plan_week_at!
	PlanRow : DbDays.PlanRow
	load_plan_at! = DbDays.load_plan_at!
	load_unlinked_at! = DbDays.load_unlinked_at!
	unlinked_detail = DbDays.unlinked_detail
	day_detail_q = DbDays.day_detail_q
	WeekLoad : DbDays.WeekLoad
	no_week_load = DbDays.no_week_load
	load_week_tss! = DbDays.load_week_tss!
	HeatDay : DbDays.HeatDay
	load_heat! = DbDays.load_heat!
	Forecast : DbDays.Forecast
	no_forecast = DbDays.no_forecast
	load_forecast! = DbDays.load_forecast!
	load_event_days! = DbDays.load_event_days!
	stats_line = DbDays.stats_line
	load_day_detail! = DbDays.load_day_detail!

	ZoneWeek : DbWeeks.ZoneWeek
	load_zone_weeks! = DbWeeks.load_zone_weeks!
	ZoneBasis : DbWeeks.ZoneBasis
	no_basis = DbWeeks.no_basis
	load_zone_basis! = DbWeeks.load_zone_basis!
	HrZones : DbWeeks.HrZones
	load_hr_zones! = DbWeeks.load_hr_zones!
	RampWeek : DbWeeks.RampWeek
	week_start_ctl = DbWeeks.week_start_ctl
	load_ramp_weeks! = DbWeeks.load_ramp_weeks!

	Seg : DbTrace.Seg
	watts_chan = DbTrace.watts_chan
	hr_chan = DbTrace.hr_chan
	pace_chan = DbTrace.pace_chan
	trace_unit = DbTrace.trace_unit
	swim_pace_unit = DbTrace.swim_pace_unit
	split_len_for = DbTrace.split_len_for
	chan_name = DbTrace.chan_name
	load_trace_ids! = DbTrace.load_trace_ids!
	load_trace_one! = DbTrace.load_trace_one!
	load_trace! = DbTrace.load_trace!
	Cad : DbTrace.Cad
	no_cad = DbTrace.no_cad
	load_cad! = DbTrace.load_cad!
	LapPanel : DbTrace.LapPanel
	no_laps = DbTrace.no_laps
	load_lap_panel! = DbTrace.load_lap_panel!
	load_trace_hr! = DbTrace.load_trace_hr!
	load_splits! = DbTrace.load_splits!
	load_segs! = DbTrace.load_segs!
	load_dur! = DbTrace.load_dur!

	SetRow : DbLifts.SetRow
	StrengthLog : DbLifts.StrengthLog
	load_sets! = DbLifts.load_sets!
	LiftPt : DbLifts.LiftPt
	E1rm : DbLifts.E1rm
	Lift : DbLifts.Lift
	Body : DbLifts.Body
	BodyPt : DbLifts.BodyPt
	SetLine : DbLifts.SetLine
	PlanDay : DbLifts.PlanDay
	StrengthWeek : DbLifts.StrengthWeek
	TonMonth : DbLifts.TonMonth
	Unlogged : DbLifts.Unlogged
	StrengthView : DbLifts.StrengthView
	empty_strength_view = DbLifts.empty_strength_view
	load_strength_view! = DbLifts.load_strength_view!
	Pick : DbLifts.Pick
	PickSet : DbLifts.PickSet
	load_picks! = DbLifts.load_picks!
	named_ids = DbLifts.named_ids

	HealthItem : DbHealth.HealthItem
	HealthArea : DbHealth.HealthArea
	Doctor : DbHealth.Doctor
	ToldRow : DbHealth.ToldRow
	HealthRead : DbHealth.HealthRead
	WorkShare : DbHealth.WorkShare
	no_work_share = DbHealth.no_work_share
	load_health! = DbHealth.load_health!
	parse_health = DbHealth.parse_health
	health_flagged = DbHealth.health_flagged
	spoken = DbHealth.spoken

	MapLine : DbMap.MapLine
	RouteSession : DbMap.RouteSession
	no_session = DbMap.no_session
	MapData : DbMap.MapData
	no_map = DbMap.no_map
	Place : DbMap.Place
	map_of = DbMap.map_of
	RouteGap : DbMap.RouteGap
	route_kind = DbMap.route_kind
	map_line = DbMap.map_line
	with_bands = DbMap.with_bands
	route_page_sql = DbMap.route_page_sql
	load_map! = DbMap.load_map!

	read_tile! = DbTiles.read_tile!
	store_tile! = DbTiles.store_tile!
	forget_tile! = DbTiles.forget_tile!

	atomically! = DbBus.atomically!
	publish_caps! = DbBus.publish_caps!
	focus_beat_secs = DbBus.focus_beat_secs
	Directive : DbBus.Directive
	poll_directive! = DbBus.poll_directive!
	mark_directive! = DbBus.mark_directive!
	note_held! = DbBus.note_held!
	Focus : DbBus.Focus
	write_focus! = DbBus.write_focus!
	record_focus_error! = DbBus.record_focus_error!
	clear_focus_error! = DbBus.clear_focus_error!
	clear_focus! = DbBus.clear_focus!
	BusNote : DbBus.BusNote
	BusNoteText : DbBus.NoteText
	load_bus_note! = DbBus.load_bus_note!

	load_layers! = DbState.load_layers!
	load_coach! = DbState.load_coach!
	load_pane! = DbState.load_pane!
	told! = DbState.told!
	store_told! = DbState.store_told!
	load_demo_body! = DbState.load_demo_body!
	store_demo_body! = DbState.store_demo_body!
	store_pane! = DbState.store_pane!
	record_pane_error! = DbState.record_pane_error!
	store_layers! = DbState.store_layers!
}
