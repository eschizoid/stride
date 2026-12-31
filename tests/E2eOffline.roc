# The offline suite, the default role: it builds the sandbox and the scenario
# context, then runs every scenario group in order. The scenarios share one
# database, so their order is part of what they check.

import pf.Stdout
import E2eAgent exposing [b_agent_loop!, b_coach_notice!, b_command_schemas!]
import E2eAnalyze exposing [b_invalidation!, b_narration!, b_pace_fill!, b_seed_analyze!]
import E2eDatabase exposing [b_concurrency!, b_migration!, b_release_migrations!]
import E2eImport exposing [b_compare!, b_import!, b_rpe!, b_strength_import!, b_tte_families!]
import E2eKit exposing [Ctx, check!, clear_of_midnight!, env_or!, fixture_tz, need, report_sandbox!, reset_sqlite_errors!, sh!, sqlite_errors!, stride!]
import E2ePlan exposing [b_complete_latest!, b_events!, b_plan!, b_relabel!, b_targets!, b_threshold_tests!, b_week_plan!]
import E2eProgress exposing [b_indoor!, b_pool_swim!, b_progress_a!, b_progress_b!, b_progress_structure!]
import E2eReports exposing [b_activities!, b_activity_detail!, b_ask_effort!, b_easy_verdicts!, b_global_zones!, b_hr_split!, b_junk_filter!, b_lift_ratings!, b_load_stats!, b_period_ftp!, b_period_pace!, b_steady_drift!, b_stream_retry!, b_threshold_gate!, b_threshold_reasons!, b_top!, b_unscored_states!]
import E2eSetup exposing [b_auth!, b_config_ftp!, b_cred_safety!, b_first_run!, b_init_config!, b_pz!]
import E2eSurfaces exposing [b_device_watts!, b_doctor!, b_empty_reports!, b_human!, b_review!, b_weather_offline!]
import E2eWindow exposing [b_cross_surface!, b_forecast!, b_forecast_check!, b_viz_caps!, b_viz_picks!, b_viz_show!, b_viz_tick!, b_window_agrees!, b_zone_reads!]

E2eOffline :: [].{
	run_all! : () => Try({}, _)
	run_all! = || {
		# every fetch this suite could make goes to loopback, so none reaches Open-Meteo
		check!("the suite points STRIDE_WEATHER_BASE at loopback", Str.starts_with(env_or!("STRIDE_WEATHER_BASE", ""), "http://127.0.0.1:"))?
		clear_of_midnight!(900)
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		# Anchor the harness to the SAME clock the binary will use. These were computed
		# with `date -u` while the fixture configured `timezone America/Chicago`, so
		# between 00:00 and 05:00 UTC every remaining date check compared a UTC harness
		# date against a Chicago binary — a whole day apart, and `analyze` regenerates
		# daily_load to the BINARY's today, so the series came up one row short.
		# CI only saw it when a run landed in that window.
		tz = fixture_tz
		today = need("date +%F", Str.trim(sh!("TZ=${tz} date +%F")))?
		d1 = need("date -3d", Str.trim(sh!("TZ=${tz} date -v-3d +%F 2>/dev/null || TZ=${tz} date -d '3 days ago' +%F")))?
		d2 = need("date -1d", Str.trim(sh!("TZ=${tz} date -v-1d +%F 2>/dev/null || TZ=${tz} date -d '1 day ago' +%F")))?
		ctx = { bin, home, db: "${home}/.stride/db.sqlite", today, d1, d2, tz }
		b_init_config!(ctx)?
		# Pin the sandbox clock to the same zone the dates above were computed in,
		# BEFORE any date-dependent check runs. The three analyze calls before
		# b_seed_analyze! run with no parseable day row and never reach
		# Db.today_days!, but a date check added after this pin inherits a
		# zoned binary. Two windows are not covered: b_init_config! runs before this
		# pin, and b_config_ftp! strips the zone twice for its own assertions — both
		# stretches are effectively UTC.
		#
		# Everything that reads a clock in this harness must go through `tz` or
		# `ctx.today`: a second literal lets the fixture configure one zone and
		# compute its dates in another.
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", tz])
		match run_scenarios!(ctx) {
			Ok(_) => {}
			Err(e) => {
				# check! already said WHAT broke; name the sandbox it broke in, then propagate
				report_sandbox!(home)
				Err(e)?
			}
		}
		# an sqlite3 fixture write that ERRORED, in EITHER sandbox this run touched —
		# the log is run-scoped, so b_migration!'s second HOME is covered by this one check.
		# Checked here as well as on the abort path above, so a failure with no downstream
		# symptom is still named. The text is printed by check!, not spliced into the name.
		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		_ = sh!("rm -rf '${home}'")
		reset_sqlite_errors!({})
		Stdout.line!("ALL E2E CHECKS PASS")
	}

	# the scenario chain, extracted so its Err path can report before propagating
	run_scenarios! : Ctx => Try({}, _)
	run_scenarios! = |ctx| {
		b_auth!(ctx)?
		b_first_run!(ctx)?
		b_config_ftp!(ctx)?
		b_cred_safety!(ctx)?
		b_seed_analyze!(ctx)?
		b_pz!(ctx)?
		b_narration!(ctx)?
		b_invalidation!(ctx)?
		b_pace_fill!(ctx)?
		b_plan!(ctx)?
		b_activities!(ctx)?
		b_top!(ctx)?
		b_load_stats!(ctx)?
		b_activity_detail!(ctx)?
		b_junk_filter!(ctx)?
		b_stream_retry!(ctx)?
		b_period_ftp!(ctx)?
		b_period_pace!(ctx)?
		b_threshold_gate!(ctx)?
		b_indoor!(ctx)?
		b_global_zones!(ctx)?
		b_threshold_reasons!(ctx)?
		b_unscored_states!(ctx)?
		b_ask_effort!(ctx)?
		b_lift_ratings!(ctx)?
		b_easy_verdicts!(ctx)?
		b_steady_drift!(ctx)?
		b_hr_split!(ctx)?
		b_pool_swim!(ctx)?
		b_progress_a!(ctx)?
		b_progress_b!(ctx)?
		b_progress_structure!(ctx)?
		b_import!(ctx)?
		b_rpe!(ctx)?
		b_compare!(ctx)?
		# b_device_watts! BEFORE b_doctor!: it seeds the only avg_watts-scored activity,
		# and doctor's confidence cross-check can only guard rungs that exist when it runs.
		# Reversed, that check silently stopped covering the avg_watts rung.
		b_device_watts!(ctx)?
		b_doctor!(ctx)?
		b_zone_reads!(ctx)?
		b_weather_offline!(ctx)?
		b_viz_caps!(ctx)?
		b_viz_tick!(ctx)?
		b_viz_show!(ctx)?
		b_viz_picks!(ctx)?
		b_cross_surface!(ctx)?
		b_window_agrees!(ctx)?
		b_forecast!(ctx)?
		b_forecast_check!(ctx)?
		b_human!(ctx)?
		b_command_schemas!(ctx)?
		b_coach_notice!(ctx)?
		# LAST of the substantive scenarios: the loop needs a rich, analyzed fixture — real
		# activities to complete against and a populated adherence window — so it runs after
		# everything that builds one, and before the two that rebuild the database.
		b_agent_loop!(ctx)?
		# ...and immediately after it. NOT because it needs the loop's rich window — it seeds
		# three of its five compared rows itself and reads nothing from activity_metrics. Its
		# real dependencies are narrower and worth naming: b_plan!'s two skipped rows on
		# ctx.today, which supply the other 2 of the 5, and the three probe dates being free of
		# open sessions, which holds only because b_agent_loop! cleans up after itself.
		b_complete_latest!(ctx)?
		b_week_plan!(ctx)?
		b_relabel!(ctx)?
		b_targets!(ctx)?
		b_threshold_tests!(ctx)?
		b_events!(ctx)?
		b_strength_import!(ctx)?
		b_review!(ctx)?
		b_empty_reports!(ctx)?
		b_tte_families!(ctx)?
		b_concurrency!(ctx)?
		b_migration!(ctx)?
		b_release_migrations!(ctx)?
		Ok({})
	}
}
