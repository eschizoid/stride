import Db
import Output
import Strava
import Sql
import pf.Stdout
import pf.Path
import Curves
import Dates
import Durability
import Fitness
import Intensity
import Intervals
import Metrics
import Pace
import Scoring
import Thresholds
import Told
import core.Laps
import core.Races
import core.Series
import core.Sports
import Render
import RenderFitness
import RenderSync
import Streams
import Strength
import WorkRest

Analyze :: [].{

	# `after!` runs on the database path once the scores, daily load and
	# strength sets are rebuilt and before the envelope prints: a reader of
	# those rows that lives above this module (the plan's stored target
	# results) refreshes there, so a rescore never leaves it stale.
	analyze! : (Str => Try({}, _)) => Try({}, _)
	analyze! = |after!| {
		path = Db.open_db!({})?
		match load_zone_config!(path) {
			Err(MissingConfig) => Output.missing_config!(!(Db.export_only!(path)?))
			Err(UnreadableConfig(key, raw)) => Output.unreadable_config!(key, raw)
			Err(other) => Err(other)
			Ok(zb) => {
				# ...and this line comes BEFORE the count, because the count is itself a
				# slow query: it runs the period-FTP and period-threshold correlated
				# subqueries over every activity. Narrating only after it returns leaves
				# the very first moment of the command silent, which is where "it looks
				# hung" starts.
				Output.say!("checking what needs scoring…")?
				res = score!(path, zb)?
				# distinct activities, and of those the ones whose stream has failed
				# Strava.stream_attempt_cap fetches: a plain sync does not ask for those, so
				# they get their own line and their own count
				stream_errors = List.len(res.failed)
				stream_errors_capped = Strava.count_capped_among!(path, res.failed)?
				Output.say!("rebuilding daily load…")?
				calibrate_unrated!(path)?
				fill_unsignalled!(path)?
				rebuild_daily_load!(path)?
				rebuild_strength_sets!(path)?
				after!(path)?
				form = form_now!(path)?
				start = load_start!(path)?
				# the days the rebuilt series covers, its first through today, read
				# from the series rather than the clock so the run resolves its time
				# zone once
				since_start = Sql.query!({
					path: Path.utf8(path),
					query: "SELECT COUNT(*) AS n FROM daily_load",
					bindings: [],
					row: Sql.i64("n"),
				})?
				# ANNOTATED Bool, not a bare `True`/`False` tag. The builtin JSON serializes
				# an unconstrained tag as the STRING "True", and this payload is
				# ENCODE-ONLY, so nothing else constrains it. A neighbouring Bool field
				# does not help: record fields do not constrain each other.
				delta_known : Bool
				delta_known = match form.delta {
					Known(_) => True
					Unknown => False
				}
				# tsb needs the same flag as form_delta_7d: 0.0 TSB is a real and
				# common value meaning "balanced", so an empty daily_load flattened to 0.0
				# would tell a machine consumer that form is balanced when there is no form
				# yet. The human branch prints nothing in that case, and the flag makes the
				# JSON say the same.
				tsb_known : Bool
				tsb_known = match form.tsb {
					Some(_) => True
					None => False
				}
				if Output.json_mode!({}) {
					tsb =
						match form.tsb {
							Some(t) => t
							None => 0.0
						}
					# `converged` is false only when the guard in converge_metrics! stopped
					# a run that kept rescoring without settling. form_delta_7d/known and
					# tsb_known each exist because their number has a legitimate value
					# (0.0) that collides with "not available".
					Output.emit_ok!({
						computed: res.computed,
						stream_errors,
						stream_errors_capped,
						tsb,
						# stable band id; "" when TSB itself is unknown — an id derived
						# from a placeholder 0.0 would claim a band nobody measured
						form_state: if (tsb_known) Fitness.form_state(tsb) else "",
						form_delta_7d: match form.delta {
							Known(d) => d
							Unknown => 0.0
						},
						form_delta_known: delta_known,
						tsb_known,
						converged: res.converged,
						# where fitness and fatigue started (ADR 0029), as summary carries it
						fitness_start: start,
					})
				} else {
					Stdout.line!("computed metrics for ${U64.to_str(res.computed)} activities")?
					(if (!(res.converged))
						Stdout.line!("⚠ ${RenderSync.unsettled_note(res.scores)}")
					else
						Ok({}))?
					queued = stream_errors - stream_errors_capped
					(if (queued > 0)
						Stdout.line!("⚠ ${U64.to_str(queued)} had unreadable stream data — computed from summary fields, will retry next sync")
					else
						Ok({}))?
					(if (stream_errors_capped > 0)
						Stdout.line!("⚠ ${U64.to_str(stream_errors_capped)} had unreadable stream data that failed ${(Strava.stream_attempt_cap).to_str()} or more fetches — computed from summary fields; `stride sync --all` fetches them again")
					else
						Ok({}))?
					# one verdict line; the full report lives in `stride summary`
					verdict = RenderSync.today_verdict(form.tsb, form.delta)
					(if (Str.is_empty(verdict)) Ok({}) else Stdout.line!(verdict))?
					# where fitness started, while the seed still moves today's numbers
					seeded = RenderFitness.seeded_note(start, since_start)
					if (Str.is_empty(seeded)) Ok({}) else Stdout.line!(seeded)
				}
			}
		}
	}

	# Analyze as `stride sync` runs it after each batch: the same scoring, daily
	# load and strength rebuild, with nothing printed but the scoring bar, and
	# the verdict line returned for sync's own screen. No zones is not an error
	# here: a sync without zones still stores what it fetched, and says that
	# nothing was analyzed.
	settle! : Str, (Str => Try({}, _)) => Try({ analysis : [Settled, NoZones, Unsettled], computed : U64, verdict : Str }, _)
	settle! = |path, after!|
		match load_zone_config!(path) {
			Err(MissingConfig) => Ok({ analysis: NoZones, computed: 0, verdict: "" })
			Err(other) => Err(other)
			Ok(zb) => {
				res = score!(path, zb)?
				calibrate_unrated!(path)?
				fill_unsignalled!(path)?
				rebuild_daily_load!(path)?
				rebuild_strength_sets!(path)?
				after!(path)?
				form = form_now!(path)?
				Ok({ analysis: if (res.converged) Settled else Unsettled, computed: res.computed, verdict: RenderSync.today_verdict(form.tsb, form.delta) })
			}
		}

	# score every activity that needs it, to the fixed point, behind the
	# `scoring` bar. The denominator is read ONCE up front: without one a long,
	# healthy rebuild looks hung, and a rebuild killed as hung dies
	# mid-transaction. `computed` is how many distinct activities the run
	# scored, at most one per activity however many passes rescored it;
	# `scores` counts every scoring, the number the runaway guard reads.
	score! : Str, Metrics.ZoneBounds => Try({ computed : U64, scores : U64, failed : List(I64), converged : Bool }, _)
	score! = |path, zb| {
		goal = pending_metrics_count!(path, zb)?
		activities = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM activities",
			bindings: [],
			row: Sql.i64("n"),
		})?
		# the FIRST batch is the slowest (cold streams, 64 rows), and narrating
		# only on its completion leaves the step silent through its longest wait
		_ = if goal > 0 {
			Output.narrate!("scoring", 0, goal)?
		} else {
			{}
		}
		# CAPTURED, and the bar's line closed before it is unwrapped, so an error
		# propagating out of the passes is not printed on top of a half-drawn frame
		cap = Scoring.rescore_cap((activities).max(0).to_u64_wrap())
		passes = settle_erg_scales!(path, zb, cap, goal, converge_metrics!(path, zb, cap, { scores: 0, scored: Dict.empty(), failed: [] }, goal), erg_rescale_rounds)
		_ = if goal > 0 {
			Output.narrate_done!({})?
		} else {
			{}
		}
		p = passes?
		Ok({ computed: Dict.len(p.scored), scores: p.scores, failed: p.failed, converged: p.converged })
	}

	# what the passes of one run have done so far: every scoring, the distinct
	# activities scored, and the distinct activities whose stored stream body
	# would not decode
	Passes : { scores : U64, scored : Dict(I64, {}), failed : List(I64) }

	# An erg row's scale reads other rows' ratios (Scoring.erg_scale), which a
	# pass may store after the row was scored, so once the passes settle every
	# erg row whose stored scale is not the one its nearest rows now give is
	# marked for rescoring and the passes run again. Ratios are read from a
	# row's own streams alone, so a second round finds every scale current;
	# the rounds are bounded all the same.
	erg_rescale_rounds : U64
	erg_rescale_rounds = 3

	settle_erg_scales! : Str, Metrics.ZoneBounds, U64, U64, Try({ scores : U64, scored : Dict(I64, {}), failed : List(I64), converged : Bool }, _), U64 => Try({ scores : U64, scored : Dict(I64, {}), failed : List(I64), converged : Bool }, _)
	settle_erg_scales! = |path, zb, cap, goal, passes, left|
		match passes {
			Ok(p) if p.converged and left > 0 => {
				stale = erg_rescale!(path)?
				if stale == 0 {
					passes
				} else {
					settle_erg_scales!(path, zb, cap, goal, converge_metrics!(path, zb, cap, { scores: p.scores, scored: p.scored, failed: p.failed }, goal), left - 1)
				}
			}
			_ => passes
		}

	# marks every erg row whose stored erg_scale differs from the one the
	# stored ratios give it now, or whose unverified label (Scoring.erg_kind)
	# no longer matches whether rows with a speed series exist, through the
	# metrics_rev the recompute compares; returns how many it marked. A row
	# the label would cover but no power rung scored carries none, so it is
	# left as it is.
	erg_rescale! : Str => Try(U64, _)
	erg_rescale! = |path| {
		ratios = Db.erg_ratio_rows!(path)?
		speed_rows = Db.erg_speed_rows_exist!(path)?
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT m.activity_id AS id,
				\\       CASE WHEN ${Dates.rankable_sql("a.start_local")} THEN CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) ELSE 0 END AS at,
				\\       CAST(COALESCE(m.erg_scale, 0) AS REAL) AS stored_scale,
				\\       COALESCE(CAST(m.load_model AS TEXT), '') AS stored_model,
				\\       CASE WHEN EXISTS (SELECT 1 FROM streams s WHERE s.activity_id = a.id AND (CASE WHEN json_valid(CAST(s.raw_json AS TEXT)) THEN json_type(CAST(s.raw_json AS TEXT), '$.distance') END) IS NOT NULL) THEN 1 ELSE 0 END AS has_speed,
				\\       CASE WHEN a.avg_watts IS NOT NULL OR a.weighted_avg_watts IS NOT NULL OR EXISTS (SELECT 1 FROM streams s WHERE s.activity_id = a.id AND (CASE WHEN json_valid(CAST(s.raw_json AS TEXT)) THEN json_type(CAST(s.raw_json AS TEXT), '$.watts') END) IS NOT NULL) THEN 1 ELSE 0 END AS has_watts
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE ${Sports.erg_paced_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")}
			,
			bindings: [],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				at = Sql.i64("at")(cols)(stmt)?
				s = Sql.f64("stored_scale")(cols)(stmt)?
				model = Sql.str("stored_model")(cols)(stmt)?
				has_speed = Sql.i64("has_speed")(cols)(stmt)?
				has_watts = Sql.i64("has_watts")(cols)(stmt)?
				Ok({ id, at, s, model, has_speed: has_speed != 0, has_watts: has_watts != 0 })
			},
		})?
		powered = ["power_stream", "weighted_watts", "avg_watts"]
		label_stale = |r| {
			want = Scoring.erg_scale_at(ratios, r.at)
			kind = Scoring.erg_kind({ has_watts: r.has_watts, has_speed: r.has_speed, scale_known: want > 0.0, speed_rows })
			if (kind == Unverified) List.contains(powered, r.model) else r.model == Scoring.erg_unverified_load_model
		}
		stale = List.keep_if(rows, |r| (Scoring.erg_scale_at(ratios, r.at) - r.s).abs() > 0.000000001 or label_stale(r))
		if List.is_empty(stale) {
			Ok(0)
		} else {
			_ = Sql.transaction!(
				Path.utf8(path),
				|run!| mark_stale!(run!, stale),
			)?
			Ok(List.len(stale))
		}
	}

	mark_stale! = |run!, rows|
		match rows {
			[] => Ok({})
			[r, .. as rest] => {
				_ = run!("UPDATE activity_metrics SET metrics_rev = 0 WHERE activity_id = :id", [{ name: ":id", value: Integer(r.id) }])?
				mark_stale!(run!, rest)
			}
		}

	# the last ten days of form: today's TSB, and its change from a week ago
	form_now! : Str => Try({ tsb : [Some(F64), None], delta : [Known(F64), Unknown] }, _)
	form_now! = |path| {
		# The last 10 days, not just today: the verdict carries the weekly delta,
		# which needs the value 7 days back. query_many rather than query! because
		# an empty daily_load is a normal state (nothing analyzed yet), and the
		# empty list says so without an error to translate.
		form_rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(CAST(day AS TEXT), '') AS day, CAST(tsb AS REAL) AS tsb FROM daily_load ORDER BY day DESC LIMIT 10",
			bindings: [],
			rows: |cols| |stmt| {
				day = Sql.str("day")(cols)(stmt)?
				tsb = Sql.f64("tsb")(cols)(stmt)?
				Ok({ day, tsb })
			},
		})?
		# DROP rows whose day will not parse rather than mapping them to epoch day
		# 0. Day 0 is a perfectly valid day number, so a collapsed row becomes a
		# legitimate-looking candidate for the 7-days-back lookup: on a young
		# database that turns "no history to compare" into a confident
		# `up 34 from a week ago`, certified by form_delta_known: true. Dropping
		# leaves a genuine gap, and a gap is what form_delta_7d reports honestly.
		dated_form_rows = List.keep_oks(
			form_rows,
			|r|
				match Dates.date_str_to_days(r.day) {
					Ok(day) => Ok({ day, tsb: r.tsb })
					Err(_) => Err({})
				},
		)
		# ORDER BY day DESC, so the head is today
		match List.first(form_rows) {
			Err(_) => Ok({ tsb: None, delta: Unknown })
			Ok(latest) =>
				match Dates.date_str_to_days(latest.day) {
					# an unparseable anchor is not an anchor — no comparison is
					# possible, and Unknown is the honest report
					Err(_) => Ok({ tsb: Some(latest.tsb), delta: Unknown })
					Ok(anchor) => Ok({ tsb: Some(latest.tsb), delta: Fitness.form_delta_7d(dated_form_rows, anchor) })
				}
		}
	}

	# only the HR zones are required config — those are universal across sports.
	# FTP is never configured; it is derived per sport, and for SCORING it is
	# the value in force when the activity happened (ADR 0005). Db.sport_ftp!
	# keeps today's-window semantics for the DISPLAY paths (zones, activity),
	# which ask a different question.
	load_zone_config! : Str => Try(Metrics.ZoneBounds, _)
	load_zone_config! = |path| {
		z1 = config_f64!(path, "hr_z1_max")?
		z2 = config_f64!(path, "hr_z2_max")?
		z3 = config_f64!(path, "hr_z3_max")?
		z4 = config_f64!(path, "hr_z4_max")?
		Ok({ z1_max: z1, z2_max: z2, z3_max: z3, z4_max: z4 })
	}
	# ABSENT and UNREADABLE are different faults and get different errors:
	# reporting an unreadable value as MissingConfig would tell the athlete to
	# set a key that `config get` already echoes back at them.
	config_f64! : Str, Str => Try(F64, _)
	config_f64! = |path, key|
		match Db.config_opt!(path, key)? {
			NotFound => Err(MissingConfig)
			Found(s) =>
				match Dates.arg_f64(s) {
					Ok(v) => Ok(v)
					Err(_) => Err(UnreadableConfig(key, s))

				}
		}

	ActivityRow : {
		id : I64,
		start : Str,
		mt : I64,
		sport : Str,
		re : [NotNull(F64), Null],
		aw : [NotNull(F64), Null],
		ahr : [NotNull(F64), Null],
		waw : [NotNull(F64), Null],
		rpe : [NotNull(F64), Null],
		raw : [NotNull(Str), Null],
		# the FTP in force WHEN this activity happened (ADR 0005), not today's,
		# and where it came from (Told.resolve)
		pftp : F64,
		ftp_src : Str,
		# its start in seconds, 0 when it does not read as a time
		at : I64,
		# the same, for pace: the threshold speed in force on this activity's date
		# (ADR 0005 as amended) and its source. 0 when the sport has no pace
		# history in that window and no told effort fills it.
		pthr : F64,
		pace_src : Str,
		# the threshold the other setting of its sport type sets on its date
		# (cross_threshold_sql), 0 for a sport whose pace does not split by
		# setting or when that setting has none
		pthr_cross : F64,
		# where that threshold came from (Told.source_of_code over
		# setting_code_sql's code): `unjudged`, `self_reported` or `derived`, ""
		# with none
		pcross_src : Str,
		# False = Strava flagged the watts as ESTIMATED (no meter). NULL rows (pre-flag
		# syncs, CSV imports) coalesce to True — unknown is not evidence of estimation.
		dw : Bool,
		# the activity inputs this row was selected with, stored on the metrics row so the
		# next analyze can tell value-by-value whether any of them has since changed
		s_mt : I64,
		s_dist : I64,
		s_elev : I64,
		s_aw : I64,
		s_ahr : I64,
		s_waw : I64,
		s_re : I64,
		s_dw : I64,
		s_slen : I64,
		s_llen : I64,
		s_rgps : I64,
		# Strava's trainer flag as stored: 1, 0, or -1 when the list did not send it
		s_trn : I64,
		# the Strava rating as e_spe encodes it, -1 with none
		s_spe : I64,
	}

	# analyze runs compute_missing_metrics! to a FIXED POINT, not once. A batch can
	# change a sport's DERIVED FTP or pace threshold (its best efforts get
	# populated), which invalidates rows the next pass must rescore; passes repeat
	# until one computes nothing. compute_missing_metrics! selects a bounded batch:
	# account exports can hold millions of samples, so bounded batches avoid
	# retaining the whole history's raw streams in memory.
	#
	# Within one run only the derived thresholds can move: zones, metrics_rev and
	# every activity input are fixed. Rows are scored oldest first, so a row is
	# rescored when a session in its own threshold window gains a best, which a
	# converging history does a few times per row. `cap` (Scoring.rescore_cap) is
	# far above that; a run that reaches it is rows invalidating each other
	# without end, and it stops with `converged: False` for the caller to report
	# as the bug it is, rather than spinning or stopping silently.
	converge_metrics! : Str, Metrics.ZoneBounds, U64, Passes, U64 => Try({ scores : U64, scored : Dict(I64, {}), failed : List(I64), converged : Bool }, _)
	converge_metrics! = |path, zb, cap, acc, goal| {
		r = compute_missing_metrics!(path, zb)?
		# accumulated across passes: the final converged pass computes 0 rows, so
		# taking only its failures would erase unreadable-stream warnings raised in
		# earlier passes. `scored` and `failed` hold distinct ACTIVITY ids: a row is
		# rescored in more than one pass when an earlier pass moves its derived
		# threshold or its erg scale, and one rescored activity is one activity,
		# not one per pass. `scores` counts every pass's rows, for the runaway guard.
		total = {
			scores: acc.scores + r.computed,
			scored: List.fold(r.ids, acc.scored, |seen, id| Dict.insert(seen, id, {})),
			failed: List.fold(r.failed, acc.failed, |ids, id| if (List.contains(ids, id)) ids else List.append(ids, id)),
		}
		# narrate AFTER the batch lands, so the number on screen is work actually done
		# rather than work announced. A pass that scored NOTHING reports nothing: the
		# last frame drawn is already the finished state.
		_ = if goal > 0 and r.computed > 0 {
			Output.narrate!("scoring", Dict.len(total.scored), goal)?
		} else {
			{}
		}
		match Scoring.converge_step({ pass: r.computed, total: total.scores, cap }) {
			Settled => Ok({ scores: total.scores, scored: total.scored, failed: total.failed, converged: True })
			Runaway => Ok({ scores: total.scores, scored: total.scored, failed: total.failed, converged: False })
			Again => converge_metrics!(path, zb, cap, total, goal)
		}
	}

	compute_missing_metrics! : Str, Metrics.ZoneBounds => Try({ computed : U64, ids : List(I64), failed : List(I64) }, _)
	compute_missing_metrics! = |path, zb| {
		# recompute a row when its stored ftp_used no longer matches the FTP that
		# was in force WHEN IT HAPPENED (ADR 0005 — period_ftp_sql below), or the HR
		# zones / metrics_rev changed. Because the period FTP is anchored to the
		# row's own date, a new personal best does not invalidate history: only rows
		# whose own 60-day window moved. The same holds for the DERIVED per-sport
		# threshold pace (speed): recompute a row when its stored
		# threshold_pace_used no longer matches the threshold in force on its own
		# date (period_threshold_sql below), not one global current threshold.
		# Config is read ONCE, then per-sport zones resolve purely (see the
		# load_config! note).
		cfg = load_config!(path)?
		zone_sigs = sport_zone_sigs!(path, cfg, zb)?
		zones_case = zones_case_from_sigs(zone_sigs, zb)
		told = Db.told_in_force!(path)?
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\-- COALESCE, not a guard: a NULL start_local would fail this decode with
				\\-- UnexpectedType(Null), an `internal_error` on the command every other
				\\-- error message names as the remedy (#249). A date sweep refusing before
				\\-- any scoring would sit upstream of rebuild_daily_load!, which walks and
				\\-- writes every day that CAN be read and then refuses naming the bad row,
				\\-- so one bad date does not cost a readable series; the e2e suite pins both
				\\-- halves. So the row IS scored, and `start_used` records the empty string
				\\-- it was scored from. rebuild_daily_load! then meets it through the
				\\-- metrics join it just wrote, drops it from the walk, and refuses naming
				\\-- it, which also stops an unscored NULL-dated row slipping past both
				\\-- guards.
				\\SELECT a.id AS id, COALESCE(CAST(a.start_local AS TEXT), '') AS start, a.moving_time AS mt,
				\\       COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       CAST(a.relative_effort AS REAL) AS re, CAST(a.avg_watts AS REAL) AS aw, CAST(a.avg_hr AS REAL) AS ahr,
				\\       CAST(a.weighted_avg_watts AS REAL) AS waw, CAST(r.rpe AS REAL) AS rpe, CAST(s.raw_json AS TEXT) AS raw,
				\\       COALESCE(a.device_watts, 1) AS dw,
				\\       CAST(ROUND(${measured_ftp_sql}) AS REAL) AS pftp_m,
				\\       CAST(ROUND(${derived_ftp_sql}) AS REAL) AS pftp_d,
				\\       CAST(ROUND(${told_ftp_sql(told)}) AS REAL) AS pftp_told,
				\\       CAST(COALESCE(${test_in_force_sql("power", "sport_family", "=")}, 0) AS REAL) AS pftp_test,
				\\       CASE WHEN ${Dates.rankable_sql("a.start_local")} THEN CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) ELSE 0 END AS at,
				\\       CAST(ROUND((${setting_measured_sql("=")}) * 1000) AS REAL) / 1000.0 AS pthr_m,
				\\       CAST(ROUND((${setting_derived_sql("=")}) * 1000) AS REAL) / 1000.0 AS pthr_d,
				\\       CAST(ROUND((${told_pace_sql(told, "=")}) * 1000) AS REAL) / 1000.0 AS pthr_told,
				\\       CAST(COALESCE(${test_in_force_sql("pace", "sport_family", "=")}, 0) AS REAL) AS pthr_test,
				\\       CAST(ROUND((${cross_threshold_sql(told)}) * 1000) AS REAL) / 1000.0 AS pthr_cross,
				\\       CAST(CASE WHEN ${Sports.pace_splits_sql("a.sport_family")} THEN ${setting_code_sql(told, "<>")} ELSE 0 END AS INTEGER) AS pcross_code,
				\\       ${inputs_select_sql}
				\\FROM activities a
				\\LEFT JOIN streams s ON s.activity_id = a.id
				\\LEFT JOIN ratings r ON r.activity_id = a.id
				\\LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\${pending_where(zones_case, told)}
				\\ORDER BY ${Dates.rank_ts_sql("a.start_local", Asc)}, a.id LIMIT 64
			,
			bindings: List.concat([{ name: ":rev", value: Integer(metrics_rev) }], told_bindings(told)),
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				start = Sql.str("start")(cols)(stmt)?
				mt = Sql.i64("mt")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				re = Sql.nullable_f64("re")(cols)(stmt)?
				aw = Sql.nullable_f64("aw")(cols)(stmt)?
				ahr = Sql.nullable_f64("ahr")(cols)(stmt)?
				waw = Sql.nullable_f64("waw")(cols)(stmt)?
				rpe = Sql.nullable_f64("rpe")(cols)(stmt)?
				raw = Sql.nullable_str("raw")(cols)(stmt)?
				pftp_m = Sql.f64("pftp_m")(cols)(stmt)?
				pftp_d = Sql.f64("pftp_d")(cols)(stmt)?
				pftp_told = Sql.f64("pftp_told")(cols)(stmt)?
				pftp_test = Sql.f64("pftp_test")(cols)(stmt)?
				at = Sql.i64("at")(cols)(stmt)?
				pthr_m = Sql.f64("pthr_m")(cols)(stmt)?
				pthr_d = Sql.f64("pthr_d")(cols)(stmt)?
				pthr_told = Sql.f64("pthr_told")(cols)(stmt)?
				pthr_test = Sql.f64("pthr_test")(cols)(stmt)?
				ftp = Told.resolve({ test: pftp_test, measured: pftp_m, derived: pftp_d, told: pftp_told })
				pace = Told.resolve({ test: pthr_test, measured: pthr_m, derived: pthr_d, told: pthr_told })
				pthr_cross = Sql.f64("pthr_cross")(cols)(stmt)?
				pcross_code = Sql.i64("pcross_code")(cols)(stmt)?
				dw = Sql.i64("dw")(cols)(stmt)?
				s_mt = Sql.i64("s_mt")(cols)(stmt)?
				s_dist = Sql.i64("s_dist")(cols)(stmt)?
				s_elev = Sql.i64("s_elev")(cols)(stmt)?
				s_aw = Sql.i64("s_aw")(cols)(stmt)?
				s_ahr = Sql.i64("s_ahr")(cols)(stmt)?
				s_waw = Sql.i64("s_waw")(cols)(stmt)?
				s_re = Sql.i64("s_re")(cols)(stmt)?
				s_dw = Sql.i64("s_dw")(cols)(stmt)?
				s_slen = Sql.i64("s_slen")(cols)(stmt)?
				s_trn = Sql.i64("s_trn")(cols)(stmt)?
				s_llen = Sql.i64("s_llen")(cols)(stmt)?
				s_rgps = Sql.i64("s_rgps")(cols)(stmt)?
				s_spe = Sql.i64("s_spe")(cols)(stmt)?
				Ok({ id, start, at, mt, sport, re, aw, ahr, waw, rpe, raw, pftp: ftp.value, ftp_src: ftp.source, pthr: pace.value, pace_src: pace.source, pthr_cross, pcross_src: source_of_code(pcross_code), dw: dw != 0, s_mt, s_dist, s_elev, s_aw, s_ahr, s_waw, s_re, s_dw, s_slen, s_trn, s_llen, s_rgps, s_spe })
			},
		})?
		ratios = Db.erg_ratio_rows!(path)?
		speed_rows = Db.erg_speed_rows_exist!(path)?
		process_rows!(path, zb, cfg, { ratios, speed_rows }, rows, { computed: 0, ids: [], failed: [] })
	}
	process_rows! : Str, Metrics.ZoneBounds, List((Str, Str)), { ratios : List(Scoring.ErgRatioRow), speed_rows : Bool }, List(ActivityRow), { computed : U64, ids : List(I64), failed : List(I64) } => Try({ computed : U64, ids : List(I64), failed : List(I64) }, _)
	process_rows! = |path, zb, cfg, erg_ctx, rows, acc|
		match rows {
			[] => Ok(acc)
			[row, .. as rest] => {
				failed = compute_one!(path, zb, cfg, erg_ctx, row)?
				# a STORED body that will not decode (an absent one decodes as no
				# streams): give it a retry row if it has none, so the next sync
				# fetches it; an existing row keeps its count, so the cap holds
				_ = if (failed) Strava.flag_stream_refetch!(path, row.id)? else {}
				next = {
					computed: acc.computed + 1,
					ids: List.append(acc.ids, row.id),
					failed: if (failed and !(List.contains(acc.failed, row.id))) List.append(acc.failed, row.id) else acc.failed,
				}
				process_rows!(path, zb, cfg, erg_ctx, rest, next)
			}
		}
	zero_zones : Metrics.ZoneSeconds
	zero_zones = { z1: 0, z2: 0, z3: 0, z4: 0, z5: 0 }

	# a stable signature of the HR zone bounds a metrics row was computed with, so a
	# zone-config change invalidates + recomputes it (the same way ftp_used does for
	# FTP). Bounds are whole bpm, so fmt0 is lossless and deterministic on both the
	# write (compute_one!) and the compare (compute_missing_metrics! query).
	zones_sig : Metrics.ZoneBounds -> Str
	zones_sig = |zb|
		"${Render.fmt0(zb.z1_max)},${Render.fmt0(zb.z2_max)},${Render.fmt0(zb.z3_max)},${Render.fmt0(zb.z4_max)}"
	# The DERIVED FTP for when an activity happened (ADR 0005), as a SQL expression correlated
	# to the outer `a`; period_ftp_sql raises it to a test in force. Same derivation as
	# Db.derive_sport_ftp! — the sport FAMILY's best 20-min power × 0.95 (ADR 0002 as
	# amended) — but the 60-day window is anchored to the ACTIVITY's date, not to today.
	#
	# `a2.start_local <= a.start_local` is the load-bearing half: an activity is never scored
	# by fitness the athlete had not yet demonstrated.
	#
	# Cold start: the first 60 days of a sport's history have no trailing window, and scoring
	# them at 0 would silently drop them to the HR rung. The second branch carries the
	# EARLIEST derivable value backwards — approximating unknown early fitness with the
	# earliest fitness actually measured, which is the least-wrong answer available.
	#
	# Used verbatim in BOTH the SELECT (as `pftp`) and the recompute WHERE, so the value a
	# row is scored with is exactly the value the invalidation check compares against.
	#
	# `date(a3.start_local)` on the cold-start branch is load-bearing: start_local is a full
	# ISO timestamp, `date(..., '+60 days')` returns a date-only string, and TEXT comparison
	# is lexical — so "2024-03-10T09:00:00Z" sorts AFTER "2024-03-10" and every activity on
	# the cutoff day would drop out of the window. The trailing branch above is safe without
	# it because its comparison runs the other way (>=), where the longer string still
	# matches. Population is the sport FAMILY via the stored sport_family column, indexed
	# by idx_activities_family_start (schema v23) — the column, not a CASE over
	# sport_type, so the range seek survives — split by whether the row was on the
	# water (Sports.on_water_sql), a filter applied after the seek.
	# An FTP needs TWO sessions with a best in its window, the power twin of the pace
	# rule in period_threshold_sql: with one, the best is that session's own, the ratio
	# is 1.05 by construction, and a lone soft-pedalled hour scores hours at threshold.
	# The cold-start arm fills only sessions inside the family's first 60 days, so a
	# lone session later in the family's history is not scored against that first
	# period: both arms NULL, the COALESCE lands on 0, and the power rungs decline.
	# A stored best of 0 (a meter that reported nothing for the whole ride) is not a
	# session with a best, so NULLIF keeps it out of the count as it is out of the
	# MAX's meaning; the pace twin reads its speeds the same way.
	# Each arm derives only from a window that holds threshold evidence (ADR 0024,
	# Thresholds.threshold_evidence_sql): at least one session whose heart rate judged
	# its best hard, or no judged session at all; with evidence the MAX is over every
	# best, as it always was. A trailing window holding two bests and no evidence
	# yields 0 rather than NULL, so the COALESCE stops there and the power rungs
	# decline: the cold-start arm carries the earliest measured fitness back only to
	# a session with no trailing window of its own, and never fills an easy window
	# from bests ridden after it. The pace twin applies the same rules to its speeds.
	# The value is signed: negative where heart rate judged none of the deciding
	# arm's bests (Thresholds.signed_factor_sql), the derivation a told effort
	# outranks (Told.resolve); its magnitude is the threshold either way.
	derived_ftp_sql : Str
	derived_ftp_sql =
		\\COALESCE(
		\\  ${trailing_ftp_sql},
		\\  NULLIF(${cold_ftp_sql}, 0),
		\\  0)

	# The two arms of each derivation, each a correlated subquery on the outer
	# `a`. The trailing arm reads the 60 days up to `a`; the cold-start arm, the
	# population's first 60 days, and only for an `a` inside them. Each is NULL
	# with fewer than two bests, 0 when it holds two and no threshold evidence,
	# else 0.95 x the highest best, negative where heart rate judged none of
	# the window's bests. The derivations read them through COALESCE and
	# NULLIF, and threshold_refused_sql reads the same text, so a session
	# doctor counts as refused is one the derivation refused.
	trailing_ftp_sql : Str
	trailing_ftp_sql =
		\\(SELECT CASE WHEN COUNT(NULLIF(m2.best_20min_w, 0)) < 2 THEN NULL WHEN ${Thresholds.threshold_evidence_sql("m2.best_20min_w", "m2.best_20min_z4_s")} THEN MAX(m2.best_20min_w) * ${Thresholds.signed_factor_sql("m2.best_20min_w", "m2.best_20min_z4_s")} ELSE 0 END
		\\          FROM activity_metrics m2 JOIN activities a2 ON a2.id = m2.activity_id
		\\          WHERE a2.sport_family = a.sport_family AND ${Sports.on_water_sql("a2")} = ${Sports.on_water_sql("a")}
		\\            AND a2.start_local <= a.start_local
		\\            AND a2.start_local >= date(a.start_local, '-60 days'))

	cold_ftp_sql : Str
	cold_ftp_sql =
		\\(SELECT CASE WHEN COUNT(NULLIF(m3.best_20min_w, 0)) < 2 THEN NULL WHEN ${Thresholds.threshold_evidence_sql("m3.best_20min_w", "m3.best_20min_z4_s")} THEN MAX(m3.best_20min_w) * ${Thresholds.signed_factor_sql("m3.best_20min_w", "m3.best_20min_z4_s")} ELSE 0 END
		\\          FROM activity_metrics m3 JOIN activities a3 ON a3.id = m3.activity_id
		\\          WHERE a3.sport_family = a.sport_family AND ${Sports.on_water_sql("a3")} = ${Sports.on_water_sql("a")}
		\\            AND date(a3.start_local) <= date((SELECT MIN(a4.start_local) FROM activities a4
		\\                                              WHERE a4.sport_family = a.sport_family AND ${Sports.on_water_sql("a4")} = ${Sports.on_water_sql("a")}), '+60 days')
		\\            AND date(a.start_local) <= date((SELECT MIN(a5.start_local) FROM activities a5
		\\                                              WHERE a5.sport_family = a.sport_family AND ${Sports.on_water_sql("a5")} = ${Sports.on_water_sql("a")}), '+60 days'))

	# whether the outer `a` is a swim, whose pace arms derive critical swim speed
	swim_family_sql : Str
	swim_family_sql = "a.sport_family = '${Sports.canonical("Swim")}'"

	trailing_threshold_sql : Str -> Str
	trailing_threshold_sql = |op|
		\\(SELECT CASE WHEN ${swim_family_sql} THEN ${Thresholds.css_window_sql("t2.best_400m_s", "t2.best_200m_s")} WHEN COUNT(NULLIF(t2.best_20min_speed, 0)) < 2 THEN NULL WHEN ${Thresholds.pace_evidence_sql("t2.best_20min_speed", "t2.best_20min_z4_s", trailing_pace_window_sql(op))} THEN MAX(t2.best_20min_speed) * ${Thresholds.signed_factor_sql("t2.best_20min_speed", "t2.best_20min_z4_s")} ELSE 0 END
		\\          FROM activity_metrics t2 JOIN activities b2 ON b2.id = t2.activity_id
		\\          WHERE ${pace_peer_sql("b2", op)}
		\\            AND b2.start_local <= a.start_local
		\\            AND b2.start_local >= date(a.start_local, '-60 days'))

	# the trailing pace window again, under the aliases Thresholds.pace_contrast_sql reads
	trailing_pace_window_sql : Str -> Str
	trailing_pace_window_sql = |op|
		\\FROM activity_metrics pc JOIN activities pb ON pb.id = pc.activity_id
		\\          WHERE ${pace_peer_sql("pb", op)}
		\\            AND pb.start_local <= a.start_local
		\\            AND pb.start_local >= date(a.start_local, '-60 days')

	cold_threshold_sql : Str -> Str
	cold_threshold_sql = |op|
		\\(SELECT CASE WHEN ${swim_family_sql} THEN ${Thresholds.css_window_sql("t3.best_400m_s", "t3.best_200m_s")} WHEN COUNT(NULLIF(t3.best_20min_speed, 0)) < 2 THEN NULL WHEN ${Thresholds.pace_evidence_sql("t3.best_20min_speed", "t3.best_20min_z4_s", cold_pace_window_sql(op))} THEN MAX(t3.best_20min_speed) * ${Thresholds.signed_factor_sql("t3.best_20min_speed", "t3.best_20min_z4_s")} ELSE 0 END
		\\          FROM activity_metrics t3 JOIN activities b3 ON b3.id = t3.activity_id
		\\          WHERE ${pace_peer_sql("b3", op)}
		\\            AND date(b3.start_local) <= date((SELECT MIN(b4.start_local) FROM activities b4
		\\                                              WHERE ${pace_peer_sql("b4", op)}), '+60 days')
		\\            AND date(a.start_local) <= date((SELECT MIN(b5.start_local) FROM activities b5
		\\                                              WHERE ${pace_peer_sql("b5", op)}), '+60 days'))

	# the cold-start pace window again, under the aliases Thresholds.pace_contrast_sql reads
	cold_pace_window_sql : Str -> Str
	cold_pace_window_sql = |op|
		\\FROM activity_metrics pc JOIN activities pb ON pb.id = pc.activity_id
		\\          WHERE ${pace_peer_sql("pb", op)}
		\\            AND date(pb.start_local) <= date((SELECT MIN(pb4.start_local) FROM activities pb4
		\\                                              WHERE ${pace_peer_sql("pb4", op)}), '+60 days')

	# Whether the evidence rule took the outer `a`'s threshold away: its stored
	# metrics row `m` scored with none on a signal whose deciding arm held two
	# bests and no session whose heart rate spent effort_hard_s above the Z3
	# ceiling (the trailing arm, or the cold-start arm when the trailing one has
	# too few bests). A test in force raises the stored threshold above 0, so a
	# session a test rescued is not counted; the pace arm counts only for a sport
	# whose speed may score (Sports.speed_scores), the only sports given a
	# threshold speed, and not for an erg, whose threshold speed is its FTP's
	# (Sports.erg_paced).
	threshold_refused_sql : Str
	threshold_refused_sql =
		"((COALESCE(m.ftp_used, 0) = 0 AND COALESCE(${trailing_ftp_sql}, ${cold_ftp_sql}) = 0) OR (${Sports.speed_scores_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")} AND NOT ${Sports.erg_paced_sql("a.sport_type")} AND COALESCE(m.threshold_pace_used, 0) = 0 AND COALESCE(${trailing_threshold_sql("=")}, ${cold_threshold_sql("=")}) = 0))"

	# The pace twin of derived_ftp_sql (ADR 0005, as amended), over the 60 days ending
	# on THIS activity's date, with a cold-start forward-fill gated to the sport's
	# first 60 days, as power's is. For every sport but swimming the threshold is the
	# sport's best 20-minute grade-adjusted SPEED × 0.95. For a swim it is critical
	# swim speed through a 400 m and a 200 m swum between rests, one swim's own pair
	# first (Thresholds.css_window_sql, ADR 0020's updates), since a pool swimmer trains
	# in sets with rests at the wall and swims no 20 minutes between them.
	# ONE global number anchored to today would score a 2021 run against 2026 fitness
	# and — because the window moves whenever a recent metrics row is deleted —
	# invalidate every activity of that sport at once.
	# Speeds are metres per second, so the ×1000 comparisons downstream are mm/s.
	# A threshold needs TWO sessions with a best (for a swim, a 400 m cover) in its
	# window: with one, the best is that session's own, the ratio is 1.05 by
	# construction, and a lone four-hour walk scores hours at threshold. With fewer
	# the arm yields NULL. The cold-start arm fills only sessions inside the sport's
	# first 60 days, so a lone session later in the sport's history is not scored
	# against that first period: both arms NULL, the COALESCE lands on 0, and the
	# pace rung declines.
	# Only a window holding threshold evidence derives: for every sport but swimming
	# by the heart-rate rule derived_ftp_sql states, except that a window no heart
	# rate judged derives only when its fastest best stands above at least a quarter of its bests
	# by the run family's easy margin (Thresholds.pace_evidence_sql), and for a swim
	# by the covers' own rules, a 200 m faster per metre than its 400 m and a
	# 400 m fast enough beside it for two all-out swims (Thresholds.css_window),
	# since no 20-minute window is read for heart rate to judge.
	# The threshold in force when an activity happened (ADR 0005, ADR 0020, ADR
	# 0032): the derivation, raised to a marked test's threshold while that test
	# is in force, and a told effort's threshold while it is in force where
	# neither a test nor a derivation heart rate judged sets it and the
	# derivation, if any, is unjudged and no higher (Told.resolve). A test is
	# in force for the activities of its population dated on or after it and
	# inside Thresholds.test_in_force_days of it; the newest such test wins,
	# so a later, lower test replaces an earlier one, and the derivation
	# still wins whenever it is higher (measured_ftp_sql,
	# setting_measured_sql). A told effort scores from Told.reach_back_days
	# before its effort date, and is retired by the first session of its
	# population that proves more (Told.fill_sql). Power pools by sport family and pace by its
	# population (Sports.pace_population_sql, the rule doctor's rows read too),
	# the same populations the derivations use, and rows on the water
	# (Sports.on_water) form a population of their own on both, so oarlock
	# watts and erg watts never meet in one MAX. Only a sport whose speed may
	# stand for its effort has a threshold speed (Sports.speed_scores), and a
	# row on the water has none: every other row stores 0, so nothing
	# downstream can read a ride's, a walk's, a ski day's or a boat's speed as
	# its threshold. A run or a swim is scored against the threshold its own
	# setting's sessions set, never the other setting's, nor they against its,
	# except through the labelled cross-setting rung (cross_threshold_sql). An
	# erg (Sports.erg_paced, not on the water) has no threshold speed of its
	# own here: its one threshold is its FTP, and analyze stores as its
	# threshold speed the speed whose Concept2 watts are that FTP
	# (Scoring.concept2_speed), which the recompute WHERE holds to the stored
	# FTP.
	#
	# period_ftp_sql and period_threshold_sql give the threshold and its source
	# as one code (resolved_code_sql), and the recompute WHERE compares it with
	# the code of the stored value and source (stored_code_sql). So a session
	# whose told threshold a test or a derivation of the same value replaces
	# is rescored, and its source with it, as is one whose derivation heart
	# rate comes to judge. The SELECT reads the same parts apart
	# (Told.resolve), so the value a row is scored with is the value the
	# invalidation check compares against, and telling, removing or retiring
	# an effort, like marking or removing a test, rescores exactly the rows
	# it moves.
	measured_ftp_sql : Str
	measured_ftp_sql = "MAX(COALESCE(${test_in_force_sql("power", "sport_family", "=")}, 0), ABS(${derived_ftp_sql}))"

	told_ftp_sql : List(Told.InForce) -> Str
	told_ftp_sql = |told| Told.fill_sql(told, "power", Sports.power_population_sql("a"), Sports.power_population_sql)

	period_ftp_sql : List(Told.InForce) -> Str
	period_ftp_sql = |told| resolved_code_sql(test_in_force_sql("power", "sport_family", "="), derived_ftp_sql, told_ftp_sql(told), "1")

	period_threshold_sql : List(Told.InForce) -> Str
	period_threshold_sql = |told| setting_code_sql(told, "=")

	# Told.resolve in SQL, as one code: `test` is the test in force (NULL
	# with none), `derived` the derivation, negative where it is unjudged,
	# and `told` the told threshold in force, each in the signal's units, and
	# `per` the units per signal unit they are compared in (Told.in_whole). The
	# code is twice the threshold in those units, plus one where an unjudged
	# derivation sets it, negated where a told effort sets it, 0 with none.
	# Each part is read once: the subquery that names them is never
	# flattened into the expressions reading them (OFFSET 0).
	resolved_code_sql : Str, Str, Str, Str -> Str
	resolved_code_sql = |test, derived, told, per|
		"(SELECT CASE WHEN p.mv > 0 AND ((p.tv > 0 AND p.tv * ${per} >= p.mv) OR NOT p.uv) THEN 2 * p.mv WHEN p.mv > 0 AND (p.tv > 0 OR p.kv < p.mv) THEN 2 * p.mv + 1 ELSE -2 * p.kv END FROM (SELECT x.tv AS tv, CAST(ROUND(MAX(x.tv, ABS(x.dv)) * ${per}) AS INTEGER) AS mv, (x.dv < 0 AND ROUND(-x.dv * ${per}) >= ROUND(MAX(x.tv, ABS(x.dv)) * ${per})) AS uv, CAST(ROUND(x.kv * ${per}) AS INTEGER) AS kv FROM (SELECT COALESCE(${test}, 0) AS tv, ${derived} AS dv, ${told} AS kv LIMIT 1 OFFSET 0) x) p)"

	# The code resolved_code_sql gives, of a stored threshold `value` and its
	# stored `source`.
	stored_code_sql : Str, Str, Str -> Str
	stored_code_sql = |value, source, per|
		"((CASE WHEN COALESCE(${source}, '') = '${Told.self_reported}' THEN -2 ELSE 2 END) * CAST(ROUND(COALESCE(${value}, 0) * ${per}) AS INTEGER) + (CASE WHEN COALESCE(${source}, '') = '${Scoring.unjudged_source}' THEN 1 ELSE 0 END))"

	# the threshold a code names, in the units it was compared in
	code_value_sql : Str -> Str
	code_value_sql = |code| "(CAST(ABS(${code}) AS INTEGER) / 2)"

	# The threshold the session's cross population (Sports.cross_population_sql:
	# its family at the other setting) sets on its date, a told effort's
	# included, for a sport whose pace threshold splits by setting
	# (Sports.pace_splits), else 0, and 0 for a population with no counterpart
	# (a trail run's): what a session with no threshold of its own population
	# is scored against when it has no usable heart rate
	# (Scoring.cross_setting_ladder).
	# The source a threshold code (resolved_code_sql) names: negative where a
	# told effort sets it, odd where an unjudged derivation does, else a test
	# or a judged derivation, read here as `derived`; "" for no threshold.
	source_of_code : I64 -> Str
	source_of_code = |code|
		if (code < 0) Scoring.self_reported_source
		else if (code == 0) ""
		else if (code % 2 == 1) Scoring.unjudged_source
		else "derived"

	expect source_of_code(-380) == "self_reported" and source_of_code(0) == "" and source_of_code(2861) == "unjudged" and source_of_code(2860) == "derived"

	cross_threshold_sql : List(Told.InForce) -> Str
	cross_threshold_sql = |told| "(CASE WHEN ${Sports.pace_splits_sql("a.sport_family")} THEN ${code_value_sql(setting_code_sql(told, "<>"))} / 1000.0 ELSE 0 END)"

	# whether the outer `a` may carry a threshold speed at all
	pace_scored_sql : Str
	pace_scored_sql = "${Sports.speed_scores_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")} AND NOT ${Sports.erg_paced_sql("a.sport_type")}"

	# the measured threshold in force for the outer `a` over its own pace
	# population (`op` "=") or its cross population ("<>"), its derivation
	# alone, signed as derived_threshold_sql signs it, the told one, and the
	# three resolved as one code in thousandths of a m/s
	setting_measured_sql : Str -> Str
	setting_measured_sql = |op| "(CASE WHEN ${pace_scored_sql} THEN MAX(COALESCE(${test_in_force_sql("pace", "sport_family", op)}, 0), ABS(${derived_threshold_sql(op)})) ELSE 0 END)"

	setting_derived_sql : Str -> Str
	setting_derived_sql = |op| "(CASE WHEN ${pace_scored_sql} THEN ${derived_threshold_sql(op)} ELSE 0 END)"

	told_pace_sql : List(Told.InForce), Str -> Str
	told_pace_sql = |told, op| {
		fill = Told.fill_sql(told, "pace", if (op == "=") Sports.pace_population_sql("a") else Sports.cross_population_sql("a"), Sports.pace_population_sql)
		if (fill == "0") "0" else "(CASE WHEN ${pace_scored_sql} THEN ${fill} ELSE 0 END)"
	}

	setting_code_sql : List(Told.InForce), Str -> Str
	setting_code_sql = |told, op| "(CASE WHEN ${pace_scored_sql} THEN ${resolved_code_sql(test_in_force_sql("pace", "sport_family", op), derived_threshold_sql(op), told_pace_sql(told, op), "1000")} ELSE 0 END)"

	# the told thresholds and effort dates the scoring queries name
	# (Told.value_name, Told.date_name), bound
	told_bindings : List(Told.InForce) -> List({ name : Str, value : [Real(F64), String(Str)] })
	told_bindings = |told| List.join(List.map(told, |t| [{ name: Told.value_name(t.sport), value: Real(t.value) }, { name: Told.date_name(t.sport), value: String(t.effort_date) }]))

	# the sessions over alias `x` that share the outer `a`'s pace population
	# (`op` "=") or hold its cross population ("<>"), narrowed by family first
	# so the family index serves the scan
	pace_peer_sql : Str, Str -> Str
	pace_peer_sql = |x, op| "${x}.sport_family = a.sport_family AND ${Sports.pace_population_sql(x)} = ${if (op == "=") Sports.pace_population_sql("a") else Sports.cross_population_sql("a")}"

	# the newest test on `signal` in force for the outer `a`, NULL when none is;
	# `key` is the activities column that names a power population, split by
	# whether the session was on the water, and a pace test counts for the
	# sessions it is a pace peer of (pace_peer_sql); a pace test on a session
	# that stores no speed best (Sports.speed_stored_sql: a row on the water,
	# an indoor ride) sets nothing, the rule the derivation follows by storing
	# no speed best for it
	test_in_force_sql : Str, Str, Str -> Str
	test_in_force_sql = |signal, key, op|
		"(SELECT tt.value FROM threshold_tests tt JOIN activities ta ON ta.id = tt.activity_id WHERE tt.signal = '${signal}' AND ta.${key} = a.${key} AND ${Sports.on_water_sql("ta")} = ${Sports.on_water_sql("a")} AND (tt.signal <> 'pace' OR (${Sports.speed_stored_sql("ta")} AND ${pace_peer_sql("ta", op)})) AND ta.start_local <= a.start_local AND ta.start_local >= date(a.start_local, '-${Thresholds.test_in_force_days.to_str()} days') ORDER BY ta.start_local DESC, tt.activity_id DESC LIMIT 1)"

	derived_threshold_sql : Str -> Str
	derived_threshold_sql = |op|
		\\COALESCE(
		\\  ${trailing_threshold_sql(op)},
		\\  NULLIF(${cold_threshold_sql(op)}, 0),
		\\  0)
	# Each activity input that feeds scoring, expressed ONCE as a SQL expression. The
	# SELECT that stores the value (inputs_select_sql) and the predicate that compares it
	# (inputs_changed_sql) both interpolate these — except `e_sport`/`e_start`, which the
	# write spells separately through the `:usport`/`:ustart` bindings — so the write and
	# the check cannot drift apart into rescoring forever or never. Compile-time
	# constants, never user data.
	# The design rationale lives on inputs_changed_sql below.
	e_mt = "COALESCE(a.moving_time,0)"
	e_dist = "CAST(ROUND(COALESCE(a.distance,0)) AS INTEGER)"
	e_elev = "CAST(ROUND(COALESCE(a.elevation,0)) AS INTEGER)"
	e_aw = "CAST(ROUND(COALESCE(a.avg_watts,0) * 100) AS INTEGER)"
	e_ahr = "CAST(ROUND(COALESCE(a.avg_hr,0) * 100) AS INTEGER)"
	e_waw = "CAST(ROUND(COALESCE(a.weighted_avg_watts,0) * 100) AS INTEGER)"
	e_re = "CAST(ROUND(COALESCE(a.relative_effort,0)) AS INTEGER)"
	e_dw = "COALESCE(a.device_watts,-1)"
	e_sport = "COALESCE(a.sport_type,'')"
	e_start = "COALESCE(a.start_local,'')"
	# the stored stream body's size in bytes, which octet_length takes from the
	# record header without loading the body; LENGTH counts a TEXT body's
	# characters and so loads every body of the history on every comparison.
	# A streams body holds numbers, booleans and ASCII names, so the two
	# counts are equal on it.
	e_slen = "(CASE WHEN s.raw_json IS NULL THEN 0 ELSE octet_length(s.raw_json) END)"
	e_llen = "COALESCE((SELECT LENGTH(g.raw_json) FROM laps g WHERE g.activity_id = a.id), 0)"
	e_rgps = "COALESCE((SELECT CASE WHEN g.raw_json IS NULL THEN -1 WHEN json_type(CAST(g.raw_json AS TEXT), '$.latlng') IS NOT NULL THEN 1 ELSE 0 END FROM routes g WHERE g.activity_id = a.id), -1)"
	e_trn = "COALESCE(a.trainer,-1)"
	# the rating the athlete gave in Strava and whether they asked Strava to
	# score the session from it (activity_details), as one value: the rating
	# in tenths times 4 plus the preference (0 none sent, 1 no, 2 yes), -1
	# with no rating
	e_spe = "COALESCE((SELECT CAST(ROUND(d.perceived_exertion * 10) AS INTEGER) * 4 + COALESCE(d.prefer_perceived_exertion, -1) + 1 FROM activity_details d WHERE d.activity_id = a.id AND d.perceived_exertion IS NOT NULL), -1)"

	# The columns the SELECT adds so a scored row can record what it was scored from.
	inputs_select_sql =
		\\${e_mt} AS s_mt, ${e_dist} AS s_dist, ${e_elev} AS s_elev,
		\\${e_aw} AS s_aw, ${e_ahr} AS s_ahr, ${e_waw} AS s_waw,
		\\${e_re} AS s_re, ${e_dw} AS s_dw, ${e_slen} AS s_slen, ${e_trn} AS s_trn, ${e_llen} AS s_llen, ${e_rgps} AS s_rgps, ${e_spe} AS s_spe

	# The activity inputs a metrics row was computed from, compared VALUE BY
	# VALUE — the same contract as `ftp_used`. A changed input rescores the row,
	# which is why `sync` does NOT delete metrics: it re-lists a 30-day window
	# every run and cannot tell an edit from a no-op.
	#
	# Values, not a hash: with additive coefficients a +7 s duration and a -1 m
	# distance cancel exactly, so a hash can give a real edit an identical
	# signature and never rescore it. Values cannot collide, and a human
	# debugging a stale row can read them. `synced_at` is left out: it changes
	# on every sync, so including it would mark every row stale.
	inputs_changed_sql =
		\\   COALESCE(m.mt_used,-1) <> ${e_mt}
		\\OR COALESCE(m.dist_used,-1) <> ${e_dist}
		\\OR COALESCE(m.elev_used,-1) <> ${e_elev}
		\\OR COALESCE(m.aw_used,-1) <> ${e_aw}
		\\OR COALESCE(m.ahr_used,-1) <> ${e_ahr}
		\\OR COALESCE(m.waw_used,-1) <> ${e_waw}
		\\OR COALESCE(m.re_used,-1) <> ${e_re}
		\\OR COALESCE(m.dw_used,-2) <> ${e_dw}
		\\OR COALESCE(m.sport_used,'~') <> ${e_sport}
		\\OR COALESCE(m.start_used,'~') <> ${e_start}
		\\OR COALESCE(m.stream_len_used,-1) <> ${e_slen}
		\\OR COALESCE(m.laps_len_used,-1) <> ${e_llen}
		\\OR COALESCE(m.route_gps_used,-2) <> ${e_rgps}
		\\OR COALESCE(m.trainer_used,-2) <> ${e_trn}
		\\OR COALESCE(m.spe_used,-2) <> ${e_spe}

	# The "needs rescoring" predicate, shared by the batch SELECT and the COUNT
	# that gives the progress bar its denominator. ONE definition: two copies
	# would drift, and a denominator computed from a different predicate than
	# the work is a bar that lies.
	#
	# CALLERS MUST JOIN `activities a`, `activity_metrics m` AND `streams s` — the input
	# comparison reads `s.raw_json` to notice a stream arriving, so omitting that join is
	# a SQL error rather than a silently weaker check.
	pending_where : Str, List(Told.InForce) -> Str
	pending_where = |zones_case, told|
		\\WHERE m.activity_id IS NULL
		\\      OR ${stored_code_sql("m.ftp_used", "m.ftp_source_used", "1")} <> ${period_ftp_sql(told)}
		\\      OR (CASE WHEN ${Sports.erg_paced_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")} THEN ABS(${Scoring.concept2_watts_sql("COALESCE(m.threshold_pace_used, 0)")} * COALESCE(m.erg_scale, 1.0) - COALESCE(m.ftp_used, 0)) > 0.01 ELSE ${stored_code_sql("m.threshold_pace_used", "m.pace_source_used", "1000")} <> ${period_threshold_sql(told)} END)
		\\      OR (CASE WHEN COALESCE(m.threshold_pace_used, 0) = 0 AND ${Sports.pace_splits_sql("a.sport_family")} THEN CAST(ROUND(COALESCE(m.pace_cross_used, 0) * 1000) AS INTEGER) <> CAST(ROUND((${cross_threshold_sql(told)}) * 1000) AS INTEGER) ELSE 0 END)
		\\      OR COALESCE(m.zones_used, '') <> (${zones_case})
		\\      OR COALESCE(m.metrics_rev, 0) <> :rev
		\\      OR (${inputs_changed_sql})

	# how many rows the run has left to score. Read ONCE before the passes so the bar has
	# a stable denominator; passes can re-invalidate rows, so the running count may exceed
	# it — RenderSync.progress_bar clamps rather than overfilling.
	pending_metrics_count! : Str, Metrics.ZoneBounds => Try(U64, _)
	pending_metrics_count! = |path, zb| {
		cfg = load_config!(path)?
		zone_sigs = sport_zone_sigs!(path, cfg, zb)?
		zones_case = zones_case_from_sigs(zone_sigs, zb)
		told = Db.told_in_force!(path)?
		n = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COUNT(*) AS n FROM activities a
				\\LEFT JOIN streams s ON s.activity_id = a.id
				\\LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\${pending_where(zones_case, told)}
			,
			bindings: List.concat([{ name: ":rev", value: Integer(metrics_rev) }], told_bindings(told)),
			row: Sql.i64("n"),
		})?
		Ok(if (n < 0) 0 else (n).to_u64_wrap())
	}
	# ── per-sport HR zones ───────────────────────────────────────────────
	# HR zones default to one global set (hr_z*_max) with per-sport overrides
	# (hr_z*_max_<sport>). The whole config table is read ONCE and resolution is then
	# PURE — a per-key Sql.query! on the many usually-absent per-sport keys returns
	# Err(NoRowsReturned) and would fail the command on the first missing override.
	# Each sport's zone SIGNATURE is frozen for the invalidation CASE; per-row scoring
	# re-resolves bounds from the same in-memory config.
	#
	# Validated at the LOAD boundary rather than at each read: `cfg_f64` is pure
	# and total (an ABSENT per-sport key must fall back to the global ceiling),
	# but an UNREADABLE one must not take that path — silently using the global
	# value ignores the athlete's per-sport zones with nothing to see. Checking
	# here keeps the fallback total and still refuses the bad value.
	load_config! : Str => Try(List((Str, Str)), _)
	load_config! = |path| {
		pairs = load_config_raw!(path)?
		bad = List.keep_if(pairs, |pair|
			Str.starts_with(pair.0, "hr_z") and Dates.arg_f64(pair.1).is_err())
		match List.first(bad) {
			Ok(pair) => Err(UnreadableConfig(pair.0, pair.1))
			Err(_) => Ok(pairs)
		}
	}
	load_config_raw! : Str => Try(List((Str, Str)), _)
	load_config_raw! = |path|
		Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(CAST(key AS TEXT), '') AS k, COALESCE(CAST(value AS TEXT), '') AS v FROM config",
			bindings: [],
			rows: |cols| |stmt| {
				k = Sql.str("k")(cols)(stmt)?
				v = Sql.str("v")(cols)(stmt)?
				Ok((k, v))
			},
		})
	# pure: a config value parsed as F64, or the fallback when absent/unparseable.
	# Recursive so it stops at the first match (config also holds tokens/sync markers).
	cfg_f64 : List((Str, Str)), Str, F64 -> F64
	cfg_f64 = |cfg, key, fallback|
		match cfg {
			[] => fallback
			[pair, .. as rest] =>
				if (pair.0 == key)
					match Dates.arg_f64(pair.1) {
						Ok(v) => v
						Err(_) => fallback
					}
				else
					cfg_f64(rest, key, fallback)
		}
	# pure: one sport's zone ceilings (per-sport keys, global fallback). An empty sport
	# (NULL/'' sport_type, selected as COALESCE(...,'')) resolves to the GLOBAL set only:
	# sport_zone_sigs! excludes empty sports from the invalidation CASE (WHERE sport_type
	# <> ''), so an empty-suffix hr_z*_max_ key must NOT change these rows' signature, or
	# they'd differ from the CASE's ELSE (global) and recompute every run.
	resolve_zones_pure : List((Str, Str)), Str, Metrics.ZoneBounds -> Metrics.ZoneBounds
	resolve_zones_pure = |cfg, sport, g|
		if (Str.is_empty(sport))
			g
		else
			{
				z1_max: cfg_f64(cfg, Intensity.hr_zone_key(1, sport), g.z1_max),
				z2_max: cfg_f64(cfg, Intensity.hr_zone_key(2, sport), g.z2_max),
				z3_max: cfg_f64(cfg, Intensity.hr_zone_key(3, sport), g.z3_max),
				z4_max: cfg_f64(cfg, Intensity.hr_zone_key(4, sport), g.z4_max),
			}
	# each distinct sport's frozen (sport, zone-signature) pair for the invalidation CASE
	sport_zone_sigs! : Str, List((Str, Str)), Metrics.ZoneBounds => Try(List((Str, Str)), _)
	sport_zone_sigs! = |path, cfg, g| {
		sports = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT DISTINCT COALESCE(CAST(sport_type AS TEXT), '') AS s FROM activities WHERE sport_type IS NOT NULL AND sport_type <> ''",
			bindings: [],
			rows: Sql.str("s"),
		})?
		Ok(List.map(sports, |s| (s, zones_sig(resolve_zones_pure(cfg, s, g)))))
	}
	# pure: `CASE a.sport_type WHEN '<sport>' THEN '<sig>' … ELSE '<global_sig>' END`, the
	# zones analog of `period_ftp_sql`, built from the frozen (sport, sig) list. Each row's
	# stored zones_used is compared to ITS sport's signature, so a per-sport zone edit
	# invalidates only that sport's rows.
	zones_case_from_sigs : List((Str, Str)), Metrics.ZoneBounds -> Str
	zones_case_from_sigs = |sigs, g| {
		whens = List.fold(
			sigs,
			"",
			|acc, pair| {
				esc = Str.replace_each(pair.0, "'", "''")
				"${acc} WHEN '${esc}' THEN '${pair.1}'"
			},
		)
		# zero sports (fresh db, analyze before first sync): "CASE x ELSE y END"
		# with no WHEN arms is a SQL syntax error, so emit the ELSE literal bare;
		# the e2e suite's ""-arm check holds this
		if Str.is_empty(whens) {
			"'${zones_sig(g)}'"
		} else {
			"CASE a.sport_type${whens} ELSE '${zones_sig(g)}' END"
		}
	}
	# returns Bool: did the stored stream JSON fail to decode? (surfaced by
	# analyze). Every stored stream is JSON.
	compute_one! : Str, Metrics.ZoneBounds, List((Str, Str)), { ratios : List(Scoring.ErgRatioRow), speed_rows : Bool }, ActivityRow => Try(Bool, _)
	compute_one! = |path, zb, cfg, erg_ctx, row| {
		# where the session was recorded, from the trainer flag the list sent
		# (Sports.setting): whether it stores speed bests, for its sport type or,
		# on a treadmill, for the indoor runs (Sports.speed_stored), and whether
		# it is a row on the water
		place = Sports.setting(row.sport, if (row.s_trn == 1) Ok(Bool.True) else if (row.s_trn == 0) Ok(Bool.False) else Err(Missing))
		speed_kept = Sports.speed_stored(row.sport, place)
		water = Sports.on_water(row.sport, place)
		decoded = Streams.decode_streams(row.raw)
		streams = decoded.streams
		# A swim's laps, when they mark a rest, are what its speed and its
		# segments read (ADR 0003): each second of an interval lap at that lap's
		# distance over its elapsed time, no second inside a rest, and the laps
		# themselves as the segments. A swim whose laps hold no rest was swum as
		# one stretch, which its stream records, and reads its stream.
		laps = load_laps!(path, row.id)?
		by_laps = Laps.marks_rest(laps)
		stream_data = |s|
			match s {
				Ok(seq) => seq.data
				Err(_) => []
			}
		route = route_of(row.s_rgps)
		# how its distance is recorded: a pool swim's lengths, or a sampled
		# stream, an open-water swim's included (Pace.recorded)
		rec = Pace.recorded(row.sport, route)
		pool = if (Laps.placed(laps)) Intervals.pool_reading(route, laps, stream_data(streams.time), stream_data(streams.distance)) else Unknown
		# a swim's rests come from its laps; read from its stream they are the
		# labelled approximation, flagged on the row (ADR 0003)
		rests_from = if (by_laps) String("laps") else if (Sports.canonical(row.sport) == "Swim") String("stream") else Null
		# this sport's zone bounds: per-sport override or global, resolved purely from
		# the in-memory config. No per-key DB hit, for the reason given where the config is
		# loaded — an absent override is a missing row, not a missing value.
		row_zb = resolve_zones_pure(cfg, row.sport, zb)

		# sanity-filter HR: some sources (Peloton strength workouts) emit junk
		# near-zero samples — Metrics.valid_hr owns the bounds for Roc-side
		# filtering (valid_hr_sql is the SQL twin; `top hr` still inlines a copy)
		series = session_series(streams, laps, { sport: row.sport, rec, water, dw: row.dw })
		hr_raw = series.hr_raw
		hr_pairs = series.hr
		watts_raw = series.watts_raw
		watts_pairs = series.watts

		# The in-band mean of this session's HR stream — the number the SCORING
		# lenses divide by when it exists. `hr_pairs` is already
		# `valid_hr`-filtered, so dropout and dead-sensor stretches are left out
		# rather than averaged in: a stored average computed from a lossy stream can
		# be plausible and still wrong.
		#
		# NULL, never 0.0, when there is nothing to average: 0.0 is what
		# `COALESCE(...,0)` produces at every read site, so a stored 0 would collide
		# with "no stream". An UNWEIGHTED mean, where `time_in_zones` gap-weights
		# the same list. The LOAD LADDER never sees this value: `tss_ladder` reads
		# `input.avg_hr`, filled from the STORED summary.
		#
		# ...and NULL unless the surviving samples SPAN at least half the session: a
		# mean over unrepresentative samples is the same fault one table over. A
		# dead strap usually keeps a contiguous PREFIX (the warm-up before it died)
		# whose mean is plausible enough that no bound would question it. SPAN, not
		# sample COUNT: a 5-second cadence keeps a fifth of the samples with a
		# healthy strap. The denominator is the LONGER of moving time and the
		# stream's own extent: moving_time excludes stops while stream timestamps
		# are elapsed, so a stop-heavy session would otherwise inflate the ratio.
		hr_extent =
			match (List.first(hr_raw), List.last(hr_raw)) {
				(Ok(f), Ok(l)) => l.t - f.t
				_ => 0
			}
		hr_denom = if (hr_extent > row.mt) hr_extent else row.mt
		hr_span_ok =
			match (List.first(hr_pairs), List.last(hr_pairs)) {
				(Ok(f), Ok(l)) if hr_denom > 0 =>
				# `hr_pairs` comes from `stream_pairs`, which preserves the stream's own
				# order, and Strava's time series is ascending — so first and last are the
				# extremes. Guarded anyway: a non-ascending stream yields a negative span,
				# which fails the comparison rather than passing it by accident.
					(l.t - f.t).to_f64() >= 0.5 * (hr_denom).to_f64()

				_ => False
			}
		avg_hr_stream_binding =
			if List.is_empty(hr_pairs) or !(hr_span_ok) {
				Null
			} else {
				Real(List.fold(hr_pairs, 0.0, |acc, p| acc + p.v) / (List.len(hr_pairs)).to_f64())
			}
		# sample-validity counters. Counted against `*_raw`, which for watts is ALREADY
		# empty when the stream is estimated — so the wholesale estimated-watts exclusion
		# contributes 0 dropped of 0 total rather than reading as 100% junk. Only samples a
		# validity filter rejected are counted as dropped.
		hr_total = List.len(hr_raw)
		hr_dropped = hr_total - List.len(hr_pairs)
		watts_total = List.len(watts_raw)
		watts_dropped = watts_total - List.len(watts_pairs)
		# The recording's own spacing: a held signal, watts and heart rate,
		# carries each sample to the next across any gap up to the bound its
		# recording bridges (Curves.held_bound), and a pace best on a sparse
		# recording is read between samples within the same bound.
		rec_time = Streams.recorded(streams.time)
		rec_bound = Series.recording_bound(rec_time)
		held_bound = Curves.held_bound(rec, rec_time)
		# held pairs: NP wants values, the bests need real seconds to reject pause-spanning windows
		watts_1s_pairs = Series.resample_1s_pairs_within(watts_pairs, Hold, held_bound)
		watts_1s = List.map(watts_1s_pairs, |p| p.v)

		zones = if (List.is_empty(hr_pairs)) zero_zones else Intensity.time_in_zones(hr_pairs, row_zb)

		np_stream = Scoring.normalized_power(watts_1s)

		hr_1s_pairs = Series.resample_1s_pairs_within(hr_pairs, Hold, held_bound)

		graded_triple = series.graded_triple
		pace_triple = series.pace_triple
		gas_1s_pairs = series.speed
		# aerobic decoupling over the series decoupling_signal names. Signal
		# provenance is three-valued and stored: "power" (real watts), "pace"
		# (grade-adjusted speed — a graded triple existed, or a swim, where water
		# is flat and grading is meaningless), or "speed" (raw speed: no altitude
		# stream, so terrain effects are NOT normalized out; a run without a
		# barometer lands here and gets the number WITH the disclosure). Rides
		# never reach the pace/speed arms.
		decoupling = Durability.decoupling_pct(decoupling_signal(series, row.sport), hr_pairs, row.s_mt)
		graded = !(List.is_empty(graded_triple.time)) or Str.contains(Str.with_ascii_lowercased(row.sport), "swim")
		decoupling_signal_val =
			match decoupling {
				Unknown => Null
				Known(_) =>
					if (!(List.is_empty(watts_pairs)))
						String("power")
					else if (graded)
						String("pace")
					else
						String("speed")
			}
		gas_speeds = List.map(gas_1s_pairs, |p| p.v)
		ngp_speed = Scoring.normalized_power(gas_speeds)
		# An erg row (Sports.erg_paced, not on the water) reads its speed series as
		# the Concept2 watts it restates (Scoring.erg_watts_pairs drops the seconds
		# a recording fault holds), times the athlete's erg scale: the median of
		# measured over Concept2 watts on their nearest rows that record both
		# (Scoring.erg_scale), 1 with too few, so these watts read on the scale
		# the FTP is measured on. Normalized as power is, that is what the pace
		# rung scores it by. An erg's power and pace are one quantity, so a row
		# with no measured watts takes its power bests (the 20-minute best its FTP
		# derives from, the curve and the durability bests) from these watts, and
		# joins the one population the erg's FTP is derived over. A row that
		# records both stores its own ratio, measured over Concept2 normalized
		# power, for the scale to read.
		erg_row = Sports.erg_paced(row.sport) and !water
		erg_raw = if (erg_row) Scoring.erg_watts_pairs(gas_1s_pairs) else []
		erg_raw_np = Scoring.normalized_power(List.map(erg_raw, |p| p.v))
		erg_scale = if (erg_row) Scoring.erg_scale_at(erg_ctx.ratios, row.at) else 0.0
		scale = if (erg_scale > 0.0) erg_scale else 1.0
		erg_pairs = List.map(erg_raw, |p| { t: p.t, v: p.v * scale })
		erg_np =
			match erg_raw_np {
				Ok(w) => Ok(w * scale)
				Err(_) => Err(Missing)
			}
		erg_ratio_binding =
			match (np_stream, erg_raw_np) {
				(Ok(measured), Ok(converted)) if erg_row and row.dw and converted > 0.0 => Real(measured / converted)
				_ => Null
			}
		erg_scale_binding = if (erg_scale > 0.0) Real(erg_scale) else Null
		# How the row reads its watts (Scoring.erg_kind): until the athlete's scale
		# is known, a row with a speed series scores and sets its bests on the
		# Concept2 watts its pace restates, measured watts or not, and stores no
		# erg_scale; a row with watts alone, while rows with a speed series exist,
		# scores on its watts against the FTP those rows give, sets no power best
		# and is labelled unverified; once the scale is known, measured watts score
		# and a row without them is scaled.
		erg_kind =
			if (erg_row)
				Scoring.erg_kind({ has_watts: !(List.is_empty(watts_pairs)) or row.aw != Null or row.waw != Null, has_speed: !(List.is_empty(erg_raw)), scale_known: erg_scale > 0.0, speed_rows: erg_ctx.speed_rows })
			else
				Measured
		erg_formula = erg_kind == Formula
		erg_unverified = erg_kind == Unverified
		bests_pairs = if (erg_unverified) [] else if (erg_formula or List.is_empty(watts_1s_pairs)) erg_pairs else watts_1s_pairs
		best20_win = Curves.best_window_1s(bests_pairs, 1200)
		best20 = best20_win.map_ok(|b| b.mean)
		# power-duration curve: best mean-max power at each ladder duration (5s..60min minus
		# the 20-min point, which best_20min_w already carries). Stored per activity; the
		# `power-curve` command takes MAX per duration across a window to draw the CP curve.
		# 0 = not available (ride shorter than the window) per the numeric-0 invariant. Derive
		# the stored ladder from the shared constant (drop 1200 — it lives in best_20min_w) so
		# the columns and the curve command never drift.
		curve_durations = List.keep_if(Curves.power_curve_durations, |d| d != 1200)
		curve = Curves.mean_max_curve(bests_pairs, curve_durations)
		cw = |i|
			match List.get(curve, i) {
				Ok(c) => Real(c.watts)
				Err(_) => Real(0.0)
			}
		brk = if (by_laps) Laps.rest_break_s else Pace.pace_break_s(rec)
		# A pace best is read between samples on a sparse recording, else on
		# the 1 Hz series (Curves.session_pace_best), and stores the span it
		# covers beside the recording's median spacing: on a swim read from
		# its laps, the elapsed seconds of the laps it reads.
		pace_src = {
			speed: gas_1s_pairs,
			triple: pace_triple,
			sparse: !by_laps and Curves.reads_between_samples(rec, rec_time),
			rules: { bound: rec_bound, break_s: brk, still: Pace.pace_still(rec), gait: Pace.gait(rec) },
			laps: if (by_laps) laps else [],
		}
		best20_speed_held = Curves.session_pace_best(pace_src, 1200)
		best20_speed_win = best20_speed_held.map_ok(|b| { mean: b.mean, first_t: b.first_t, last_t: b.last_t })
		best20_speed = best20_speed_win.map_ok(|b| b.mean)
		# the session's effort over its best 20-minute window (Thresholds.effort_seconds):
		# one window for both derivations, the power best's when the session has one,
		# else the speed best's when it stores one (Sports.speed_stored). NULL when
		# there is no such best or no usable HR over it.
		effort_window =
			match best20_win {
				Ok(w) => Ok(w)
				Err(_) => if (speed_kept) best20_speed_win else best20_win
			}
		effort_binding =
			match effort_window {
				Ok(w) =>
					match Thresholds.effort_seconds(hr_1s_pairs, { first_t: w.first_t, last_t: w.last_t }, row_zb) {
						Seconds(s) => Integer(s.to_i64_wrap())
						Unjudged => Null
					}
				Err(_) => Null
			}
		# the 300 s and 600 s rungs of the same grade-adjusted ladder. Same source
		# stream as best20_speed, so a hilly rep is comparable with a flat one; together
		# the three points are what critical speed fits S(t) = D'/t + CS against.
		best300_speed_held = Curves.session_pace_best(pace_src, 300)
		best600_speed_held = Curves.session_pace_best(pace_src, 600)
		best300_speed = best300_speed_held.map_ok(|b| b.mean)
		best600_speed = best600_speed_held.map_ok(|b| b.mean)
		# whether each 5- and 10-minute best was all-out, by the seconds of
		# its own window whose heart rate sits above the Z4 ceiling
		# (Thresholds.all_out_seconds): NULL beside no best and when heart
		# rate covers less than half of the window. A critical power or speed
		# fit admits those rungs on these seconds alone.
		all_out_binding = |win|
			match win {
				Ok(w) =>
					match Thresholds.all_out_seconds(hr_1s_pairs, { first_t: w.first_t, last_t: w.last_t }, row_zb) {
						Seconds(s) => Integer(s.to_i64_wrap())
						Unjudged => Null
					}
				Err(_) => Null
			}
		w300_all_out = all_out_binding(Curves.best_window_1s(bests_pairs, 300).map_ok(|b| { first_t: b.first_t, last_t: b.last_t }))
		w600_all_out = all_out_binding(Curves.best_window_1s(bests_pairs, 600).map_ok(|b| { first_t: b.first_t, last_t: b.last_t }))
		# ADR 0005 as amended: the threshold in force on THIS activity's date, carried on the
		# row by the SELECT — not one global current threshold applied to all of history.
		# An erg's one threshold is its FTP; its threshold speed is the speed whose
		# Concept2 watts are that FTP over its erg scale, never derived from its speeds apart.
		# A session of a sport whose pace splits by setting (Sports.pace_splits)
		# with no threshold of its own population and no usable heart rate is
		# scored against its cross population's, a labelled approximation
		# (Scoring.cross_setting_ladder), so separating the two never leaves a
		# session it scored unscored.
		cross = !(erg_row) and row.pthr <= 0.0 and row.pthr_cross > 0.0
		threshold_speed = if (erg_row) Scoring.concept2_speed(row.pftp / scale) else if (cross) row.pthr_cross else row.pthr
		ngp_for_ladder =
			match ngp_speed {
				Ok(v) => Ok(v)
				Err(_) => Err(Missing)
			}

		# intensity split, judged against the sport's own threshold, stored into pi_*.
		# The activity_intensity view reads it for a session whose heart rate cannot
		# carry the split (no zones set, no HR stream, or one covering under half the
		# session), so such a session still counts toward the weekly polarization and
		# the "hard" column. The split reads the signal the load was scored from
		# (Scoring.split_source): measured watts against the FTP, a pool swim's laps,
		# an erg's Concept2 watts against its FTP, or a run's or a swim's 1 Hz
		# graded speed against its threshold speed. The FROZEN per-sport
		# FTP/threshold keep it order-independent. ADR 0005: the FTP in force when
		# this activity happened, carried on the row by the SELECT, not looked up
		# from a single current-FTP map.
		pi_ftp = row.pftp

		# the fallback chain lives in Scoring.tss_ladder (pure, expect-tested)
		nn = |x|
			match x {
				NotNull(v) => Ok(v)
				Null => Err(Missing)

			}
		ladder_in = {
			np_stream: if (erg_formula) Err(TooShort) else np_stream,
			weighted_watts: if (erg_formula) Err(Missing) else nn(row.waw),
			avg_watts: if (erg_formula) Err(Missing) else nn(row.aw),
			avg_hr: nn(row.ahr),
			relative_effort: nn(row.re),
			rpe: nn(row.rpe),
			strava_rpe: (Scoring.strava_rating(row.s_spe)).rpe,
			prefer_rating: (Scoring.strava_rating(row.s_spe)).prefer,
			sport_type: row.sport,
			zones,
			zb: row_zb,
			ftp: pi_ftp, # the SPORT's FTP, not cycling's — so rowing/running load is scaled right
			# pace rung: NGP speed vs the sport's DERIVED threshold speed. Both 0/absent for a
			# sport with no dist+alt streams, so the pace candidate simply doesn't fire and the
			# ladder falls through to HR — same shape as a no-power sport on the power rung.
			ngp: ngp_for_ladder,
			threshold_speed,
			erg_np,
			device_watts: row.dw,
			dur_s: (row.mt).to_f64(),
			moving_time: row.mt,
		}
		ladder = if (cross) Scoring.cross_setting_ladder(ladder_in, row.pthr_cross) else Scoring.tss_ladder(ladder_in)
		tss = ladder.tss
		# a row with watts alone scored on them against an FTP read on another
		# scale (Scoring.erg_kind's Unverified) carries the label that says so
		model = if (erg_unverified and List.contains(["power_stream", "weighted_watts", "avg_watts"], ladder.model)) Scoring.erg_unverified_load_model else ladder.model

		np_binding =
			match ladder.np {
				Ok(npv) => Real(npv)
				Err(_) => Null

			}
		# the intensity the ladder actually scored with — never re-derived here,
		# so a ratio the plausibility bound refused cannot be stored beside the
		# humbler rung's honest tss
		if_binding =
			match ladder.power_if {
				Ok(v) => Real(v)
				Err(_) => Null

			}
		best20_binding =
			match best20 {
				Ok(b) => Real(b)
				Err(_) => Null

			}
		# a speed best is stored only for a session whose speed counts toward a
		# speed population (Sports.speed_stored): its sport type, or the treadmill
		# runs for a treadmill run. An indoor ride, a treadmill trail run or a row
		# on the water keeps its speed for its own load and split, and stores no
		# best for a curve or a threshold to read
		speed_best = |b|
			match b {
				Ok(v) if speed_kept => Real(v)
				_ => Null
			}
		best20_speed_binding = speed_best(best20_speed)
		best300_speed_binding = speed_best(best300_speed)
		best600_speed_binding = speed_best(best600_speed)
		# a speed best's own window, judged as a power best's is, beside the
		# wall seconds that window spans, which a best read on moving time can
		# stretch past its rung across a stop (Thresholds.all_out); NULL beside
		# a speed best that is not stored. A swim's are stored too, and its
		# fit reads its session's 20-minute judgement instead.
		speed_all_out = |held|
			match held {
				Ok(b) if speed_kept => all_out_binding(Ok({ first_t: b.first_t, last_t: b.last_t }))
				_ => Null
			}
		s300_all_out = speed_all_out(best300_speed_held)
		s600_all_out = speed_all_out(best600_speed_held)
		speed_wall = |held|
			match held {
				Ok(b) if speed_kept => Integer(b.last_t - b.first_t + 1)
				_ => Null
			}
		# the moving seconds a stored pace best covers, NULL beside no best
		span_binding = |held|
			match held {
				Ok(b) if speed_kept => Integer(b.span_s)
				_ => Null
			}
		# the recording's median sample interval, which says whether its bests
		# were read between samples and whether it is too sparse for one
		# (Curves.sparse_recording, Curves.too_sparse); NULL with fewer than
		# two samples
		spacing_binding = if (List.len(rec_time) >= 2) Integer(Series.median_spacing(rec_time)) else Null
		# A swim whose heart rate shows a hard effort by ADR 0024's rule
		# (Thresholds.swim_hard) stores its fastest 400 m effort and its fastest
		# 200 m effort, the efforts its sport type's CSS is derived from
		# (Thresholds.css_window). A swim whose laps mark a rest times them over
		# whole laps, since a lap's average belongs to the whole lap
		# (Thresholds.lap_effort_s); any other swim over its stream's seconds
		# (Thresholds.effort_cover_s). Neither crosses a rest, and a 200 m effort
		# lies in a stretch shorter than 400 m, so it is never a part of a
		# longer swim. Each effort is judged on its own as well: it ends with
		# heart rate above the Z3 ceiling (Thresholds.swim_effort_ends, at a lap's
		# end for a swim read from its laps),
		# so an easy 400 m warm-up before a hard set of 200s stands for no
		# 400 m effort. A swim not judged hard, one without heart rate
		# included, and any other sport store none, so a steady swim's 400 m
		# and 200 m, both at its easy pace, never stand for critical speed.
		swim_judged_hard = Sports.canonical(row.sport) == Sports.canonical("Swim") and Thresholds.swim_hard(hr_pairs, gas_1s_pairs, row_zb)
		effort_ends =
			if (!swim_judged_hard) []
			else if (by_laps) Thresholds.swim_effort_ends(Thresholds.lap_ends(laps), hr_pairs, row_zb)
			else Thresholds.swim_effort_ends(gas_1s_pairs, hr_pairs, row_zb)
		cover_binding = |d, longest|
			if swim_judged_hard {
				speed_best(if (by_laps) Thresholds.lap_effort_s(laps, d, longest, effort_ends) else Thresholds.effort_cover_s(gas_1s_pairs, brk, d, longest, effort_ends))
			} else {
				Null
			}
		# A run's fastest time over each race distance (Curves.race_best), read
		# from its recording by the rules its pace bests read it by, NULL beside
		# none: a run that never covered the distance unbroken by a jump, any
		# sport outside the run family, and a time faster than the world record
		# over the distance allows (Thresholds.race_time_holds), which only a
		# recording fault reaches. Beside each best, the seconds of its own
		# stretch whose heart rate sat above the zone 3 ceiling
		# (Thresholds.effort_seconds), NULL where heart rate covers less than
		# half of it, which Thresholds.race_hard judges. `race_read` is 1 on a
		# run analyze read for its race distances from a distance stream, 0 on
		# one it read with none (a manual entry, or a run whose stream has not
		# arrived), and NULL on every other row, so a run not yet read and one
		# without a stream are told from one that covered none.
		is_run = Sports.canonical(row.sport) == Sports.canonical("Run")
		race_rules = { bound: rec_bound, break_s: brk, still: Pace.pace_still(rec), gait: Pace.gait(rec) }
		race_of = |metres|
			if is_run {
				match Curves.race_best(pace_triple, metres, race_rules) {
					Ok(b) if Thresholds.race_time_holds(metres, b.secs) => Ok(b)
					_ => Err(NoBest)
				}
			} else {
				Err(NoBest)
			}
		race_pair = |d| {
			best = race_of(d.metres)
			secs =
				match best {
					Ok(b) => Real(b.secs)
					Err(_) => Null
				}
			above =
				match best {
					Ok(b) =>
						match Thresholds.effort_seconds(hr_1s_pairs, { first_t: b.first_t, last_t: b.last_t }, row_zb) {
							Seconds(s) => Integer(s.to_i64_wrap())
							Unjudged => Null
						}
					Err(_) => Null
				}
			[{ name: ":${d.column}", value: secs }, { name: ":${d.z4_column}", value: above }]
		}
		read_value = if (!is_run) Null else if (List.is_empty(pace_triple.time)) Integer(0) else Integer(1)
		race_columns = Str.join_with(List.append(List.join(List.map(Races.distances, |d| [d.column, d.z4_column])), "race_read"), ", ")
		race_params = Str.join_with(List.append(List.join(List.map(Races.distances, |d| [":${d.column}", ":${d.z4_column}"])), ":race_read"), ", ")
		race_bindings = List.append(List.join(List.map(Races.distances, race_pair)), { name: ":race_read", value: read_value })
		# durability (Durability.durability_kj / durability_moving_s): the best at
		# each duration after the session's first 500/1000/2000 kJ of work, on
		# the same 1 Hz watts the power bests read, and after its first 30/60/90
		# moving minutes, on the same graded speed the speed bests read. NULL
		# when the session never reached the threshold or too little of it was
		# left for the window.
		after_work_w = |kj, window|
			match Durability.post_work_best(bests_pairs, kj, window) {
				Ok(b) => Real(b)
				Err(_) => Null
			}
		after_moving_speed = |secs, window| speed_best(Durability.post_moving_best_within(gas_1s_pairs, secs, window, brk))
		# The session read as working and resting stretches (WorkRest), from
		# the signal its sport is read by. Stored with how it was read, or the
		# reason it was not.
		work = WorkRest.read({
			sport: row.sport,
			erg: erg_row,
			route,
			laps,
			time: Streams.recorded(streams.time),
			dist: Streams.stream_pairs(streams.time, streams.distance),
			alt: Streams.stream_pairs(streams.time, streams.altitude),
			cadence: Streams.stream_pairs(streams.time, streams.cadence),
			watts: watts_pairs,
			hr: hr_pairs,
		})
		work_read = !(Str.is_empty(work.basis))
		work_int = |n| if (work.share_known) Integer(n) else Null
		work_real = |known, v| if (known) Real(v) else Null
		# ADR 0008: detected interval structure — same lifecycle as the metrics row
		# (invalidate paths DELETE it; it recomputes here whenever the row recomputes).
		# A run the working and resting reader reads as a run/walk
		# (WorkRest.run_walk_of) reports its running stretches as its segments:
		# the running minutes of a run/walk are shorter than the pace detector's
		# hold, which reads them with the walks between as one block at their
		# average speed. A run with a single short walk break is detected. Otherwise
		# power detects when real watts exist; pace only for pace-routed sports
		# (runs/swims) — a meter-less RIDE must not get run-tuned pace detection of its
		# terrain speed. Segments are detected before the transaction opens, so its
		# write lock covers the writes and the per-rep HR enrichment that walks them.
		# The segment rewrite and the metrics row commit as one transaction on one
		# connection: a failure leaves the activity's previous segments and metrics
		# row untouched for the next analyze to redo, and a full rescore pays one
		# connection and one commit per activity rather than one per statement.
		# A recording too sparse to bridge has no blocks (Curves.places_blocks).
		blocks_placed = Curves.places_blocks(rec, rec_time)
		detected =
			if work.run_walk {
				Detected("pace", WorkRest.segments(work))
			} else if !(List.is_empty(watts_1s_pairs)) and blocks_placed {
				Detected("power", Intervals.detect_segments(watts_1s_pairs, Intervals.detect_power_params))
			} else if by_laps {
				Detected("pace", Intervals.lap_segments(laps))
			} else if Sports.pace_routed(row.sport) and !(List.is_empty(gas_1s_pairs)) and blocks_placed {
				Detected("pace", Intervals.detect_segments(Pace.pace_detect_1s(pace_triple.time, pace_triple.dist, pace_triple.alt, rec), Intervals.detect_pace_params))
			} else {
				NoSegments
			}
		# Power sessions split on their watts even mid-derivation, when pi_ftp is
		# still 0 (the split is then all-zero, and corrects once FTP derives on the
		# next pass). The speed split has the pace rung's gate (Sports.speed_scores):
		# only a run, a row or a swim is split by its speed. A Workout with the watch
		# left running would read as hours of hard work, and a ride's, a walk's or a
		# ski day's speed follows the terrain, so a session of any other sport
		# without power has no split here and the view reads its heart rate. A run
		# is split on running pace bands over its held pace, never held across the
		# start of a segment its pace was read as (ADR 0025, update of 2026-12-12);
		# every other speed sport on the power split's bands. A run whose heart
		# rate cannot carry the split, the stream that leaves avg_hr_stream NULL,
		# also reads its short reps by pace (Intensity.short_reps).
		run_cuts =
			match detected {
				Detected(signal_name, segs) if signal_name == "pace" => Intensity.segment_cuts(segs)
				_ => []
			}
		run_judge = if (List.is_empty(hr_pairs) or !(hr_span_ok)) PaceAlone else HeartRate
		speed_split = |pairs|
			if (Sports.canonical(row.sport) == Sports.canonical("Run"))
				Intensity.time_in_run_pace_intensity(pairs, threshold_speed, run_cuts, run_judge)
			else
				Intensity.time_in_pace_intensity(pairs, threshold_speed)
		# the source of the threshold the split below is read against: the FTP's
		# for watts and for an erg, whose threshold speed restates its FTP; the
		# threshold speed's otherwise, the other setting's where the session is
		# scored across settings. The activity_intensity view holds a split read
		# against an `unjudged` one as not known (ADR 0025, update of 2026-12-26).
		split_src =
			match Scoring.split_source({ model, measured_watts: !(List.is_empty(watts_pairs)) and !erg_formula, erg: erg_row, laps: by_laps }) {
				ErgWatts | Watts => row.ftp_src
				_ if erg_row => row.ftp_src
				_ if cross => row.pcross_src
				_ => row.pace_src
			}
		pintensity =
			match Scoring.split_source({ model, measured_watts: !(List.is_empty(watts_pairs)) and !erg_formula, erg: erg_row, laps: by_laps }) {
				ErgWatts => Intensity.time_in_power_intensity(erg_pairs, pi_ftp)
				Watts => Intensity.time_in_power_intensity(watts_pairs, pi_ftp)
				Laps => Intensity.lap_pace_intensity(laps, threshold_speed)
				Speed => speed_split(if (Sports.speed_scores(row.sport)) gas_1s_pairs else [])
			}
		Sql.transaction!(
			Path.utf8(path),
			|run!| {
				_ = run!("DELETE FROM activity_segments WHERE activity_id = :id", [{ name: ":id", value: Integer(row.id) }])?
				_ =
					match detected {
						Detected(signal_name, segs) => insert_segments!(run!, row.id, signal_name, segs, hr_1s_pairs)?
						NoSegments => {}
					}
				_ = run!(
					\\INSERT OR REPLACE INTO activity_metrics
					\\  (activity_id, tss, normalized_power, intensity_factor, z1_s, z2_s, z3_s, z4_s, z5_s, computed_at, best_20min_w, ftp_used, zones_used, metrics_rev, load_model, pi_easy_s, pi_moderate_s, pi_hard_s, best_5s_w, best_15s_w, best_30s_w, best_60s_w, best_300s_w, best_600s_w, best_900s_w, best_3600s_w, best_20min_speed, best_300s_speed, best_600s_speed, threshold_pace_used, hr_samples_total, hr_samples_dropped, watts_samples_total, watts_samples_dropped, mt_used, dist_used, elev_used, aw_used, ahr_used, waw_used, re_used, dw_used, sport_used, start_used, stream_len_used, laps_len_used, pool_length_m, rests_from, route_gps_used, decoupling_pct, decoupling_signal, avg_hr_stream, after_500kj_300s_w, after_500kj_1200s_w, after_1000kj_300s_w, after_1000kj_1200s_w, after_2000kj_300s_w, after_2000kj_1200s_w, after_30min_300s_speed, after_30min_1200s_speed, after_60min_300s_speed, after_60min_1200s_speed, after_90min_300s_speed, after_90min_1200s_speed, best_20min_z4_s, np_source, hr_load, trainer_used, erg_ratio, erg_scale, best_400m_s, best_200m_s, work_basis, work_reason, work_s, rest_s, work_longest_s, work_speed, work_watts, work_hr, work_spacing_s, work_err_s, work_longest_err_s, best_300s_span_s, best_600s_span_s, best_20min_span_s, best_spacing_s, work_run_walk, spe_used, pace_cross_used, best_300s_w_z5_s, best_600s_w_z5_s, best_300s_speed_z5_s, best_600s_speed_z5_s, best_300s_speed_wall_s, best_600s_speed_wall_s, ftp_source_used, pace_source_used, split_source_used, ${race_columns})
					\\VALUES (:id, :tss, :np, :if, :z1, :z2, :z3, :z4, :z5, :at, :b20, :ftpu, :zused, :rev, :model, :pie, :pim, :pih, :bc5, :bc15, :bc30, :bc60, :bc300, :bc600, :bc900, :bc3600, :b20s, :b300s, :b600s, :thru, :hrt, :hrd, :wt, :wd, :umt, :udist, :uelev, :uaw, :uahr, :uwaw, :ure, :udw, :usport, :ustart, :uslen, :ullen, :pool, :rests, :urgps, :decoup, :dsig, :ahrs, :dp500a, :dp500b, :dp1000a, :dp1000b, :dp2000a, :dp2000b, :ds30a, :ds30b, :ds60a, :ds60b, :ds90a, :ds90b, :b20z4, :npsrc, :hrl, :utrn, :ergr, :ergs, :c400, :c200, :wbasis, :wreason, :wwork, :wrest, :wlong, :wspeed, :wwatts, :whr, :wspace, :werr, :wlerr, :s300span, :s600span, :s1200span, :bspace, :wrunwalk, :uspe, :pxu, :aow300, :aow600, :aos300, :aos600, :sw300, :sw600, :ftpsrc, :pacesrc, :splitsrc, ${race_params})
					,
					List.concat(
						[
							{ name: ":umt", value: Integer(row.s_mt) },
							{ name: ":udist", value: Integer(row.s_dist) },
							{ name: ":uelev", value: Integer(row.s_elev) },
							{ name: ":uaw", value: Integer(row.s_aw) },
							{ name: ":uahr", value: Integer(row.s_ahr) },
							{ name: ":uwaw", value: Integer(row.s_waw) },
							{ name: ":ure", value: Integer(row.s_re) },
							{ name: ":udw", value: Integer(row.s_dw) },
							{ name: ":usport", value: String(row.sport) },
							{ name: ":ustart", value: String(row.start) },
							{ name: ":uslen", value: Integer(row.s_slen) },
							{ name: ":ullen", value: Integer(row.s_llen) },
							{ name: ":rests", value: rests_from },
							{ name: ":urgps", value: Integer(row.s_rgps) },
							{ name: ":uspe", value: Integer(row.s_spe) },
							{
								name: ":pool",
								value: match pool {
									Known(m) => Real(m)
									Unknown => Null
								},
							},
							{ name: ":utrn", value: Integer(row.s_trn) },
							{ name: ":c400", value: cover_binding(400.0, Thresholds.any_length) },
							{ name: ":c200", value: cover_binding(200.0, 400.0) },
							{ name: ":wbasis", value: if (work_read) String(work.basis) else Null },
							{ name: ":wreason", value: if (Str.is_empty(work.reason)) Null else String(work.reason) },
							{ name: ":wspace", value: if (work_read) Integer(work.spacing_s) else Null },
							{ name: ":s300span", value: span_binding(best300_speed_held) },
							{ name: ":s600span", value: span_binding(best600_speed_held) },
							{ name: ":s1200span", value: span_binding(best20_speed_held) },
							{ name: ":bspace", value: spacing_binding },
							{ name: ":wrunwalk", value: if (work_read) Integer(if (work.run_walk) 1 else 0) else Null },
							{ name: ":werr", value: work_int(work.err_s) },
							{ name: ":wlerr", value: work_int(work.longest_err_s) },
							{ name: ":wwork", value: work_int(work.working_s) },
							{ name: ":wrest", value: work_int(work.resting_s) },
							{ name: ":wlong", value: work_int(work.longest_s) },
							{ name: ":wspeed", value: work_real(work.speed_known, work.speed) },
							{ name: ":wwatts", value: work_real(work.watts_known, work.watts) },
							{ name: ":whr", value: work_real(work.hr_known, work.hr) },
							{ name: ":ergr", value: erg_ratio_binding },
							{ name: ":ergs", value: erg_scale_binding },
							# NULL, not 0, when there is nothing to measure — 0.0 is a real result
							# here (a perfectly steady session) and the two must stay distinguishable
							{
								name: ":decoup",
								value: match decoupling {
									Known(d) => Real(d)
									Unknown => Null
								},
							},
							{ name: ":dsig", value: decoupling_signal_val },
							{ name: ":ahrs", value: avg_hr_stream_binding },
							{ name: ":hrt", value: Integer((hr_total).to_i64_wrap()) },
							{ name: ":hrd", value: Integer((hr_dropped).to_i64_wrap()) },
							{ name: ":wt", value: Integer((watts_total).to_i64_wrap()) },
							{ name: ":wd", value: Integer((watts_dropped).to_i64_wrap()) },
							{ name: ":pie", value: Integer(pintensity.easy_s) },
							{ name: ":pim", value: Integer(pintensity.moderate_s) },
							{ name: ":pih", value: Integer(pintensity.hard_s) },
							{ name: ":ftpu", value: Real(pi_ftp) },
							{ name: ":ftpsrc", value: String(row.ftp_src) },
							{ name: ":pacesrc", value: String(if (erg_row) "" else row.pace_src) },
							{ name: ":splitsrc", value: String(split_src) },
							{ name: ":zused", value: String(zones_sig(row_zb)) },
							{ name: ":rev", value: Integer(metrics_rev) },
							{ name: ":model", value: String(model) },
							{ name: ":id", value: Integer(row.id) },
							{ name: ":tss", value: Real(tss) },
							{ name: ":np", value: np_binding },
							{ name: ":if", value: if_binding },
							{ name: ":z1", value: Integer(zones.z1) },
							{ name: ":z2", value: Integer(zones.z2) },
							{ name: ":z3", value: Integer(zones.z3) },
							{ name: ":z4", value: Integer(zones.z4) },
							{ name: ":z5", value: Integer(zones.z5) },
							{ name: ":at", value: String(Dates.epoch_to_iso(Db.now_secs!({}))) },
							{ name: ":b20", value: best20_binding },
							{ name: ":bc5", value: cw(0) },
							{ name: ":bc15", value: cw(1) },
							{ name: ":bc30", value: cw(2) },
							{ name: ":bc60", value: cw(3) },
							{ name: ":bc300", value: cw(4) },
							{ name: ":bc600", value: cw(5) },
							{ name: ":bc900", value: cw(6) },
							{ name: ":bc3600", value: cw(7) },
							{ name: ":b20s", value: best20_speed_binding },
							{ name: ":b300s", value: best300_speed_binding },
							{ name: ":b600s", value: best600_speed_binding },
							{ name: ":dp500a", value: after_work_w(500.0, 300) },
							{ name: ":dp500b", value: after_work_w(500.0, 1200) },
							{ name: ":dp1000a", value: after_work_w(1000.0, 300) },
							{ name: ":dp1000b", value: after_work_w(1000.0, 1200) },
							{ name: ":dp2000a", value: after_work_w(2000.0, 300) },
							{ name: ":dp2000b", value: after_work_w(2000.0, 1200) },
							{ name: ":ds30a", value: after_moving_speed(1800, 300) },
							{ name: ":ds30b", value: after_moving_speed(1800, 1200) },
							{ name: ":ds60a", value: after_moving_speed(3600, 300) },
							{ name: ":ds60b", value: after_moving_speed(3600, 1200) },
							{ name: ":ds90a", value: after_moving_speed(5400, 300) },
							{ name: ":ds90b", value: after_moving_speed(5400, 1200) },
							{ name: ":b20z4", value: effort_binding },
							{ name: ":aow300", value: w300_all_out },
							{ name: ":aow600", value: w600_all_out },
							{ name: ":aos300", value: s300_all_out },
							{ name: ":aos600", value: s600_all_out },
							{ name: ":sw300", value: speed_wall(best300_speed_held) },
							{ name: ":sw600", value: speed_wall(best600_speed_held) },
							{ name: ":npsrc", value: if (Str.is_empty(ladder.np_source)) Null else String(ladder.np_source) },
							# the heart-rate rung's load whichever rung scored the session,
							# NULL without usable heart rate; the calibration reads it
							{
								name: ":hrl",
								value: match ladder.hr_load {
									Ok(h) => Real(h)
									Err(_) => Null
								},
							},
							# store the threshold the row was scored against — the pace twin of ftp_used,
							# so a later threshold change invalidates via the recompute WHERE
							{ name: ":thru", value: Real(if (cross) 0.0 else threshold_speed) },
							# the other setting's threshold, which the row is scored against
							# when its own setting has none; the recompute WHERE holds it to
							# cross_threshold_sql while threshold_pace_used is 0
							{ name: ":pxu", value: Real(if (erg_row or row.pthr > 0.0) 0.0 else row.pthr_cross) },
						],
						race_bindings,
					),
				)?
				Ok(decoded.failed)
			},
		)
	}

	# a swim's speed with its recording faults dropped (Thresholds.swim_clean_1s)
	# before anything reads it; any other sport's speed as it is
	swim_cleaned : Str, List(Pair) -> List(Pair)
	swim_cleaned = |sport, speed| if (Sports.canonical(sport) == Sports.canonical("Swim")) Thresholds.swim_clean_1s(speed) else speed

	# The pace series a css test reads, the one analyze scores a session by
	# (session_series): its 1 Hz speed, with a swim's recording faults
	# dropped, the triple it was resampled from, whether that triple is
	# graded, and the longest hole inside one of its stretches: a rest for a
	# swim read from its laps (Laps.rest_break_s), else the stream's own
	# rule (Pace.pace_break_s), by how it was recorded (Pace.recorded).
	pace_input : Streams.StreamsResp, Bool, List(Laps.Lap), Str, Pace.Recorded -> { graded : Bool, triple : Triple, swim : Thresholds.SwimSeries }
	pace_input = |streams, water, laps, sport, rec| {
		series = session_series(streams, laps, { sport, rec, water, dw: Bool.False })
		{
			graded: !(List.is_empty(series.graded_triple.time)),
			triple: series.pace_triple,
			swim: { series: series.speed, brk: if (Laps.marks_rest(laps)) Laps.rest_break_s else Pace.pace_break_s(rec), laps: if (Laps.marks_rest(laps)) laps else [] },
		}
	}

	# a swim's laps as the lap_rows view reads them, in Strava's order
	load_laps! : Str, I64 => Try(List(Laps.Lap), _)
	load_laps! = |path, id|
		Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT start_s, elapsed_s, CAST(distance_m AS REAL) AS distance_m, start_index, end_index FROM lap_rows WHERE activity_id = :id ORDER BY ord",
			bindings: [{ name: ":id", value: Integer(id) }],
			rows: |cols| |stmt| {
				start_s = Sql.i64("start_s")(cols)(stmt)?
				elapsed_s = Sql.i64("elapsed_s")(cols)(stmt)?
				distance_m = Sql.f64("distance_m")(cols)(stmt)?
				start_index = Sql.i64("start_index")(cols)(stmt)?
				end_index = Sql.i64("end_index")(cols)(stmt)?
				Ok({ start_s, elapsed_s, distance_m, start_index, end_index })
			},
		})

	# One session's series as scoring reads them from its decoded streams and
	# laps (pure).
	#
	# HR is sanity-filtered: some sources (Peloton strength workouts) emit junk
	# near-zero samples, and Metrics.valid_hr owns the bounds. Power drops
	# non-physiological samples the same way, since one 1 s spike would inflate
	# NP and the 20-minute best behind FTP. A stream Strava flagged as estimated
	# (device_watts false) is its model's output, not a measurement, so it feeds
	# nothing: NP, the 20-minute best behind a derived FTP, the power curve and
	# the intensity split all read measured watts only.
	#
	# Speed is grade-adjusted pace at 1 Hz, its grade read over a distance
	# (Pace.grade_altitude). The graded triple (time, distance,
	# altitude) is tried first; when it is empty, because there is no altitude
	# stream or every altitude sample is null, the flat time and
	# distance triple is used, so raw speed still scores any distance sport. A
	# row on the water is never graded (Sports.on_water): water is flat, so its
	# altitude stream holds only noise. With no distance stream the speed is
	# empty and pace falls through to heart rate. Pace.pace_speed_1s bridges
	# a GPS stream's repeated distances as motion, so a window's mean speed is
	# the distance it covered over its seconds. A swim whose laps mark a rest
	# (Laps.marks_rest) reads its speed from its laps instead (ADR 0003), and
	# a swim's seconds that are recording faults are dropped (swim_cleaned).
	Pair : { t : I64, v : F64 }
	Triple : { time : List(F64), dist : List(F64), alt : List(F64) }
	SessionSeries : { hr_raw : List(Pair), hr : List(Pair), watts_raw : List(Pair), watts : List(Pair), graded_triple : Triple, pace_triple : Triple, speed : List(Pair) }

	session_series : Streams.StreamsResp, List(Laps.Lap), { sport : Str, rec : Pace.Recorded, water : Bool, dw : Bool } -> SessionSeries
	session_series = |streams, laps, s| {
		hr_raw = Streams.stream_pairs(streams.time, streams.heartrate)
		watts_raw = if (s.dw) Streams.stream_pairs(streams.time, streams.watts) else []
		graded_triple = Streams.dist_alt_time(streams.time, streams.distance, if (s.water) Err(Missing) else streams.altitude)
		pace_triple =
			if (List.is_empty(graded_triple.time))
				Streams.dist_time(streams.time, streams.distance)
			else
				graded_triple
		{
			hr_raw,
			hr: List.keep_if(hr_raw, |p| Metrics.valid_hr(p.v)),
			watts_raw,
			watts: List.keep_if(watts_raw, |p| Metrics.valid_watts(p.v)),
			graded_triple,
			pace_triple,
			speed: swim_cleaned(s.sport, if (Laps.marks_rest(laps)) Laps.speed_1s(laps) else Pace.pace_speed_1s(pace_triple.time, pace_triple.dist, pace_triple.alt, s.rec)),
		}
	}

	# The output aerobic decoupling divides by heart rate: measured watts where
	# the session has them; otherwise, for a pace-routed sport (runs, swims),
	# its speed; otherwise none, so the drift stays Unknown. Terrain speed over
	# heart rate on a ride is not an efficiency measurement, and a row reads
	# its power alone.
	decoupling_signal : SessionSeries, Str -> List(Pair)
	decoupling_signal = |series, sport|
		if (!(List.is_empty(series.watts)))
			series.watts
		else if (Sports.pace_routed(sport))
			series.speed
		else
			[]

	# One scored session's drift and output change as the durability marker
	# reads them (Durability.durability_halves: the halves after its warm-up),
	# from its stored streams through the series and the signal analyze scored
	# it from. Unknown when the session has no stored streams or its settled
	# part holds no drift reading.
	durability_halves! : Str, I64 => Try([Known({ drift_pct : F64, output_change_pct : F64 }), Unknown], _)
	durability_halves! = |path, id| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(s.raw_json AS TEXT) AS raw, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       COALESCE(a.device_watts, 1) AS dw, ${e_mt} AS s_mt, ${e_trn} AS s_trn, ${e_rgps} AS s_rgps
				\\FROM activities a
				\\JOIN streams s ON s.activity_id = a.id
				\\WHERE a.id = :id
			,
			bindings: [{ name: ":id", value: Integer(id) }],
			rows: |cols| |stmt| {
				raw = Sql.nullable_str("raw")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				dw = Sql.i64("dw")(cols)(stmt)?
				s_mt = Sql.i64("s_mt")(cols)(stmt)?
				s_trn = Sql.i64("s_trn")(cols)(stmt)?
				s_rgps = Sql.i64("s_rgps")(cols)(stmt)?
				Ok({ raw, sport, dw: dw != 0, s_mt, s_trn, s_rgps })
			},
		})?
		match List.first(rows) {
			Err(_) => Ok(Unknown)
			Ok(row) => {
				place = Sports.setting(row.sport, if (row.s_trn == 1) Ok(Bool.True) else if (row.s_trn == 0) Ok(Bool.False) else Err(Missing))
				laps = load_laps!(path, id)?
				series = session_series((Streams.decode_streams(row.raw)).streams, laps, { sport: row.sport, rec: Pace.recorded(row.sport, route_of(row.s_rgps)), water: Sports.on_water(row.sport, place), dw: row.dw })
				Ok(Durability.durability_halves(decoupling_signal(series, row.sport), series.hr, row.s_mt))
			}
		}
	}

	# where a session's stored route stands, from the route_gps column a
	# query projects through e_rgps: no positions (0), positions (1), or not
	# stored yet (-1)
	route_of : I64 -> [NoPositions, Positions, NotStored]
	route_of = |rgps| if (rgps == 0) NoPositions else if (rgps == 1) Positions else NotStored

	# write detected segments with per-WORK-rep HR enrichment; NULL HR columns are
	# honest absence (no HR samples inside the rep), never zeros
	# `run!` is the statement runner of the caller's transaction
	insert_segments! = |run!, id, signal_name, segs, hr_pairs|
		walk_segments!(run!, id, signal_name, segs, hr_pairs, 0)

	# first WORK segment strictly after index ix — the rec-drop window guard needs it
	next_work_after : List(Intervals.Segment), U64 -> [NextWorkAt(I64), NoNextWork]
	next_work_after = |segs, ix|
		List.fold(
			List.drop_first(segs, ix + 1),
			NoNextWork,
			|acc, s2|
				match acc {
					NextWorkAt(t) => NextWorkAt(t)
					NoNextWork => if (s2.kind == Work) NextWorkAt(s2.start_s) else NoNextWork
				},
		)

	walk_segments! = |run!, id, signal_name, segs, hr_pairs, ix|
		match List.get(segs, ix) {
			Err(_) => Ok({})
			Ok(seg) => {
				kind_str = match seg.kind {
					Work => "work"
					Recovery => "recovery"
					Warmup => "warmup"
					Cooldown => "cooldown"
				}
				hr = if (seg.kind == Work) Intervals.segment_hr(seg, next_work_after(segs, ix), hr_pairs) else NoHr
				hr_bind = |get| match hr {
					Hr(r) => Real(get(r))
					NoHr => Null
				}
				drop_bind = match hr {
					Hr(r) =>
						match r.rec_drop_60s {
							Known(d) => Real(d)
							Unknown => Null
						}
					NoHr => Null
				}
				run!(
					\\INSERT OR REPLACE INTO activity_segments
					\\  (activity_id, ordinal, kind, start_s, dur_s, avg_signal, signal, peak_hr, avg_hr, rec_drop_60s)
					\\VALUES (:id, :ord, :kind, :ss, :ds, :avg, :sig, :phr, :ahr, :drop)
					,
					[
						{ name: ":id", value: Integer(id) },
						{ name: ":ord", value: Integer((ix).to_i64_wrap()) },
						{ name: ":kind", value: String(kind_str) },
						{ name: ":ss", value: Integer(seg.start_s) },
						{ name: ":ds", value: Integer(seg.dur_s) },
						{ name: ":avg", value: Real(seg.avg_signal) },
						{ name: ":sig", value: String(signal_name) },
						{ name: ":phr", value: hr_bind(|r| r.peak_hr) },
						{ name: ":ahr", value: hr_bind(|r| r.avg_hr) },
						{ name: ":drop", value: drop_bind },
					],
				)?
				walk_segments!(run!, id, signal_name, segs, hr_pairs, ix + 1)
			}
		}
	# ── the calibration: an unrated lift's heart rate, on its rating's scale ──
	# Scoring.calibration_writes over every scored strength-class session,
	# written after the scoring passes and before the fill, which reads a
	# calibrated session as one that recorded its heart rate. It runs on every
	# analyze and every sync's settle, after every rescore, and compares what
	# it computes for every unrated session with what is stored, so a ratio
	# always reads the rated sessions as they stand: a rating added, changed
	# or removed on a lift earlier or later than an unrated one moves the
	# unrated one's ratio at the next run, with no row deleted. The
	# calibration writes only `tss` and `load_model`; every other column of
	# the row is the ladder's, so no threshold, best, curve, split, interval
	# or decoupling reads it. The writes are one transaction.
	calibrate_unrated! : Str => Try({}, _)
	calibrate_unrated! = |path| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT m.activity_id AS id, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       CASE WHEN ${Dates.rankable_sql("a.start_local")} THEN CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) ELSE 0 END AS at,
				\\       CASE WHEN ${Dates.rankable_sql("a.start_local")} THEN 1 ELSE 0 END AS dated,
				\\       COALESCE(a.moving_time, 0) AS mt,
				\\       CAST(COALESCE(m.tss, 0) AS REAL) AS load, COALESCE(CAST(m.load_model AS TEXT), '') AS model,
				\\       CAST(COALESCE(m.hr_load, 0) AS REAL) AS hrl
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE a.sport_type IN (${Metrics.sql_names(Sports.strength_like)})
			,
			bindings: [],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				at = Sql.i64("at")(cols)(stmt)?
				dated = Sql.i64("dated")(cols)(stmt)?
				load = Sql.f64("load")(cols)(stmt)?
				model = Sql.str("model")(cols)(stmt)?
				hr_load = Sql.f64("hrl")(cols)(stmt)?
				moving_s = Sql.i64("mt")(cols)(stmt)?
				Ok({ id, sport, at, dated: dated != 0, moving_s, load, model, hr_load })
			},
		})?
		writes = Scoring.calibration_writes(rows)
		if List.is_empty(writes) {
			Ok({})
		} else {
			Sql.transaction!(Path.utf8(path), |run!| write_loads!(run!, writes))
		}
	}

	# ── the fill: a session with no signal, at the athlete's own median ──
	# Scoring.fill_writes over every scored session of each sport type that
	# holds an open session (Scoring.fill_open), written after the scoring
	# passes and before the daily load. It runs on every analyze and every
	# sync's settle, after every rescore, so a fill always reads the measured
	# sessions as they stand: one that enters or leaves a session's window,
	# or is rescored, moves its median at the next run. The fill writes only
	# `tss` and `load_model`; every other column of the row is the ladder's,
	# so no threshold, best, curve, split, interval or decoupling reads the
	# fill. The writes are one transaction, so a reader never meets half the
	# fill.
	fill_unsignalled! : Str => Try({}, _)
	fill_unsignalled! = |path| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT m.activity_id AS id, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       CASE WHEN ${Dates.rankable_sql("a.start_local")} THEN CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) ELSE 0 END AS at,
				\\       CASE WHEN ${Dates.rankable_sql("a.start_local")} THEN 1 ELSE 0 END AS dated,
				\\       COALESCE(a.moving_time, 0) AS mt, CAST(COALESCE(m.tss, 0) AS REAL) AS load,
				\\       COALESCE(CAST(m.load_model AS TEXT), '') AS model, COALESCE(CAST(m.np_source AS TEXT), '') AS npsrc
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE COALESCE(a.sport_type, '') IN (SELECT COALESCE(a2.sport_type, '') FROM activity_metrics m2 JOIN activities a2 ON a2.id = m2.activity_id
				\\                                    WHERE m2.load_model IN ('none', '${Scoring.imputed_load_model}') AND m2.np_source IS NULL)
			,
			bindings: [],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				at = Sql.i64("at")(cols)(stmt)?
				dated = Sql.i64("dated")(cols)(stmt)?
				moving_s = Sql.i64("mt")(cols)(stmt)?
				load = Sql.f64("load")(cols)(stmt)?
				model = Sql.str("model")(cols)(stmt)?
				np_source = Sql.str("npsrc")(cols)(stmt)?
				Ok({ id, sport, at, dated: dated != 0, moving_s, load, model, np_source })
			},
		})?
		writes = Scoring.fill_writes(rows)
		if List.is_empty(writes) {
			Ok({})
		} else {
			Sql.transaction!(Path.utf8(path), |run!| write_loads!(run!, writes))
		}
	}
	# `run!` is the statement runner of the caller's transaction
	write_loads! = |run!, writes|
		match writes {
			[] => Ok({})
			[w, .. as rest] => {
				_ = run!(
					"UPDATE activity_metrics SET tss = :tss, load_model = :model WHERE activity_id = :id",
					[
						{ name: ":tss", value: Real(w.load) },
						{ name: ":model", value: String(w.model) },
						{ name: ":id", value: Integer(w.id) },
					],
				)?
				write_loads!(run!, rest)
			}
		}

	# ── daily load (CTL/ATL/TSB) ────────────────────────────────────────

	rebuild_daily_load! : Str => Try({}, _)
	rebuild_daily_load! = |path| {
		day_rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS day, SUM(m.tss) AS t,
				\\       -- carried ONLY so an unreadable day can name a row the user can
				\\       -- act on (#243): a date is not something you can delete or re-fetch,
				\\       -- an id is. example_id cannot tie-break here — GROUP BY day already
				\\       -- makes day unique — so it is belt-and-braces, unlike ReportSeason
				\\       -- where `fam` decides which group is met first.
				\\       MIN(m.activity_id) AS example_id
				\\FROM activity_metrics m
				\\JOIN activities a ON a.id = m.activity_id
				\\GROUP BY day ORDER BY day, example_id
			,
			bindings: [],
			rows: |cols| |stmt| {
				day = Sql.str("day")(cols)(stmt)?
				t = Sql.f64("t")(cols)(stmt)?
				example_id = Sql.i64("example_id")(cols)(stmt)?
				Ok({ day, t, example_id })
			},
		})?
		# keep only rows whose date is CANONICAL and parses; walk bounds derive from the
		# VALID days, so one malformed start_local cannot walk the series from 1970.
		#
		# is_canonical_date as well as the parse, because this site WRITES:
		# `date_str_to_days` alone accepts '2026-3-05T…', and the day is written back
		# through days_to_date_str, landing in daily_load laundered into a perfectly
		# canonical-looking date no downstream guard can catch. The guard has to be here,
		# upstream of the write.
		by_day = List.fold(
			day_rows,
			Dict.empty(),
			# calls usable_date_days rather than restating it: a day excluded here but
			# not counted `unusable` would be dropped silently, and one accepted here
			# but counted `unusable` would make the run refuse over data it did use.
			|dict, r|
				match Dates.usable_date_days(r.day) {
					Ok(d) => Dict.insert(dict, d, r.t)
					Err(_) => dict
				},
		)
		# Every row the fold could NOT use, kept rather than discarded — one bad date
		# among many is the LIKELY shape. The walk still writes what it could read (a
		# correct partial series beats no series), then the run refuses NAMING the row, so
		# the incompleteness is stated rather than left for `season` to discover.
		unusable = List.keep_if(day_rows, |r| !(Dates.is_usable_date(r.day)))
		valid_days = Dict.keys(by_day)
		walked = match List.first(valid_days) {
			# Nothing to walk — but TWO different facts arrive here. `day_rows` EMPTY
			# means nothing scored yet: clear and succeed (daily_load is a pure function
			# of what was scored, and a stale series left behind would let a poisoned
			# row survive `analyze` while every reader refuses on it, at exit 0).
			# `day_rows` NON-EMPTY with no parseable day is different: the engine holds
			# scored activities, and answering `converged: true` would tell the athlete
			# "no scored training days yet" while `stats` reports their sessions — so it
			# names the row instead.
			Err(_) => Sql.transaction!(Path.utf8(path), clear_txn!)
			Ok(first) => {
				bounds = List.fold(valid_days, { lo: first, hi: first }, |b, d| { lo: (b.lo).min(d), hi: (b.hi).max(d) })
				# extend through today so rest days decay ATL/CTL and TSB is true as-of-now
				today = Db.today_days!(Db.resolve_time_mode!(path))
				last_day = (bounds.hi).max(today)
				# atomic rebuild: DELETE + the whole day-walk run in ONE transaction. A crash
				# mid-walk would otherwise leave daily_load truncated (missing the tail day) and
				# the next `summary` would read it as valid → silently stale CTL/ATL/TSB. On any
				# error the transaction rolls back and the error surfaces rather than a partial
				# series being committed.
				Sql.transaction!(Path.utf8(path), |run!| rebuild_txn!(run!, by_day, bounds.lo, last_day))
			}
		}
		walked?
		# ...and only now, after the table holds everything that WAS readable,
		# refuse if anything was not. Order matters: refusing first would leave
		# daily_load stale, and every reader would keep answering confidently from a
		# series whose inputs the engine cannot read.
		match List.first(unusable) {
			Ok(r) => Err(BadActivityDate(r.day, r.example_id))
			Err(_) => Ok({})
		}
	}
	# the series and where it starts, cleared together
	clear_txn! = |run!| {
		_ = run!("DELETE FROM daily_load", [])?
		_ = run!("DELETE FROM load_start", [])?
		Ok({})
	}
	# The walk starts where Fitness.fitness_start says, from the history's
	# load one entry per day through `last_day`, and the start is written
	# beside the series it starts, in the same transaction.
	rebuild_txn! = |run!, by_day, lo, last_day| {
		clear_txn!(run!)?
		span = (last_day - lo + 1).max(0).to_u64_wrap()
		loads = List.map_with_index(List.repeat(0.0, span), |_, i| (Dict.get(by_day, lo + (i).to_i64_wrap())).ok_or(0.0))
		start = Fitness.fitness_start(loads)
		halves = Fitness.opening_fortnights(loads)
		seed = Fitness.start_load(start)
		_ = run!(
			"INSERT INTO load_start (first_day, opening_day, start, seed, early_load, late_load) VALUES (:d, :o, :s, :seed, :e, :l)",
			[
				{ name: ":d", value: String(Dates.days_to_date_str(lo)) },
				{ name: ":o", value: String(Dates.days_to_date_str(lo + Fitness.opening_offset(loads))) },
				{ name: ":s", value: String(Fitness.start_code(start)) },
				{ name: ":seed", value: Real(seed) },
				{ name: ":e", value: Real(halves.early) },
				{ name: ":l", value: Real(halves.late) },
			],
		)?
		walk_days!(run!, by_day, lo, last_day, seed, seed)
	}
	walk_days! = |run!, by_day, day, last_day, ctl_prev, atl_prev|
		if (day > last_day)
			Ok({})
		else {
			tss = (Dict.get(by_day, day)).ok_or(0.0)
			# the CTL/ATL/TSB recurrence lives in Fitness.load_step (pure, expect-tested)
			step = Fitness.load_step({ ctl_prev, atl_prev, tss })
			run!(
				"INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES (:day, :tss, :ctl, :atl, :tsb)",
				[
					{ name: ":day", value: String(Dates.days_to_date_str(day)) },
					{ name: ":tss", value: Real(tss) },
					{ name: ":ctl", value: Real(step.ctl) },
					{ name: ":atl", value: Real(step.atl) },
					{ name: ":tsb", value: Real(step.tsb) },
				],
			)?
			walk_days!(run!, by_day, day + 1, last_day, step.ctl, step.atl)
		}

	# Where daily_load's fitness and fatigue started, as the rebuild wrote
	# it (load_start). No row beside a non-empty daily_load means the series
	# was walked before the engine judged its start, so it started from
	# zero: `zero_unjudged`, which the next analyze replaces.
	LoadStart : { first_date : Str, opening_date : Str, start : Str, seed : F64, early_load : F64, late_load : F64 }

	load_start! : Str => Try(LoadStart, _)
	load_start! = |path| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(first_day AS TEXT) AS d, CAST(opening_day AS TEXT) AS o, CAST(start AS TEXT) AS s, CAST(seed AS REAL) AS seed, CAST(early_load AS REAL) AS e, CAST(late_load AS REAL) AS l FROM load_start LIMIT 1",
			bindings: [],
			rows: |cols| |stmt| {
				first_date = Sql.str("d")(cols)(stmt)?
				opening_date = Sql.str("o")(cols)(stmt)?
				start = Sql.str("s")(cols)(stmt)?
				seed = Sql.f64("seed")(cols)(stmt)?
				early_load = Sql.f64("e")(cols)(stmt)?
				late_load = Sql.f64("l")(cols)(stmt)?
				Ok({ first_date, opening_date, start, seed, early_load, late_load })
			},
		})?
		Ok(List.first(rows).ok_or({ first_date: "", opening_date: "", start: "zero_unjudged", seed: 0.0, early_load: 0.0, late_load: 0.0 }))
	}

	# ── the tonnage spine's computed half ─────────────────────────────
	# Parse every activity's stored strength text (strength_texts!) into set
	# rows. Logged weights then pass through Strength.per_hand under config
	# `strength_log_weight`, so every stored row is per hand whichever
	# source wrote it.
	#
	# Full replace on every analyze: strength_sets is computed tier, the
	# corpus is one short text per strength session, and a parser or
	# convention change then needs no invalidation story, since the next
	# analyze IS the recompute. Runs unconditionally, like
	# rebuild_daily_load! beside it, so a deleted or stale row cannot outlive
	# one analyze; `stride strength import` runs it too, so an import is
	# visible without an analyze. The delete and the inserts are one
	# transaction, so a reader (the activity_intensity view's `polarized`
	# reads this table) never sees it half rebuilt.
	rebuild_strength_sets! : Str => Try({}, _)
	rebuild_strength_sets! = |path| {
		notes = strength_texts!(path)?
		convention =
			match Db.config_opt!(path, "strength_log_weight")? {
				Found(v) => v
				NotFound => "per_hand"
			}
		Sql.transaction!(
			Path.utf8(path),
			|run!| {
				_ = run!("DELETE FROM strength_sets", [])?
				insert_note_sets!(run!, convention, notes)
			},
		)
	}

	# The text each strength-family activity's sets are parsed from, one per
	# activity: its strength_logs payload when it has one, else its
	# strength_notes description. A log wins outright, even over a
	# description that would parse: both describe the same session, so
	# feeding both would count its sets twice, and the log is structured
	# data where the description is a human paste. The UNION's second arm
	# carries logs for activities whose description the drain has not
	# fetched (or never will), so an import is never waiting on a sync.
	#
	# Both arms read only rows whose activity exists and is in the strength
	# family, through activity_family_month: strength_sets.activity_id
	# references activities, so a row for a missing activity would fail the
	# insert and the whole analyze with it, and strength_coverage counts
	# that family alone, so sets on any other activity would be tonnage no
	# coverage figure accounts for. The set rebuild and the unread report
	# both read this query, so a session is reported against exactly the
	# text its rows came from.
	strength_texts! : Str => Try(List({ aid : I64, d : Str }), _)
	strength_texts! = |path|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT n.activity_id AS aid, COALESCE(CAST(l.payload AS TEXT), CAST(n.description AS TEXT), '') AS d
				\\FROM strength_notes n
				\\JOIN activity_family_month fm ON fm.activity_id = n.activity_id AND fm.fam = 'WeightTraining'
				\\LEFT JOIN strength_logs l ON l.activity_id = n.activity_id
				\\UNION ALL
				\\SELECT l.activity_id AS aid, COALESCE(CAST(l.payload AS TEXT), '') AS d
				\\FROM strength_logs l
				\\JOIN activity_family_month fm ON fm.activity_id = l.activity_id AND fm.fam = 'WeightTraining'
				\\WHERE NOT EXISTS (SELECT 1 FROM strength_notes n WHERE n.activity_id = l.activity_id)
			,
			bindings: [],
			rows: |cols| |stmt| {
				aid = Sql.i64("aid")(cols)(stmt)?
				d = Sql.str("d")(cols)(stmt)?
				Ok({ aid, d })
			},
		})

	# every strength-family activity whose text holds pieces its adapter
	# could not read (Adapter's `unread`), with those pieces; activities with
	# nothing unread are left out
	strength_unread_all! : Str => Try(List({ aid : I64, unread : List(Str) }), _)
	strength_unread_all! = |path| {
		texts = strength_texts!(path)?
		Ok(List.keep_if(List.map(texts, |t| { aid: t.aid, unread: Strength.parse(t.d).unread }), |x| !(List.is_empty(x.unread))))
	}
	# `run!` is the statement runner of the caller's transaction
	insert_note_sets! = |run!, convention, notes|
		match notes {
			[] => Ok({})
			[n, .. as rest] => {
				parsed = Strength.parse(n.d)
				_ = insert_set_rows!(run!, n.aid, parsed.source, Strength.per_hand(convention, parsed.source, parsed.rows), 0)?
				insert_note_sets!(run!, convention, rest)
			}
		}
	insert_set_rows! = |run!, aid, source, rows, ord|
		match rows {
			[] => Ok({})
			[r, .. as rest] => {
				# provenance is the ADAPTER that read the text ('strava', 'peloton', ...),
				# so a career of mixed apps stays distinguishable and a reader
				# can qualify a tonnage trend built on unequal sources
				run!(
					"INSERT OR REPLACE INTO strength_sets (activity_id, ordinal, exercise, sets, reps, hold_s, weight_kg, per_side, source) VALUES (:aid, :ord, :ex, :sets, :reps, :hold, :w, :side, :src)",
					[
						{ name: ":aid", value: Integer(aid) },
						{ name: ":ord", value: Integer(ord) },
						{ name: ":ex", value: String(r.exercise) },
						{ name: ":sets", value: Integer(r.sets) },
						{ name: ":reps", value: Integer(r.reps) },
						{ name: ":hold", value: Integer(r.hold_s) },
						{ name: ":w", value: Real(r.weight_kg) },
						{ name: ":side", value: Integer(if (r.per_side) 1 else 0) },
						{ name: ":src", value: String(source) },
					],
				)?
				insert_set_rows!(run!, aid, source, rest, ord + 1)
			}
		}

	# bump when the metric MATH changes (tss ladder, zone attribution, NP
	# windowing, HR validity bounds, ...) so existing rows recompute — config
	# inputs (ftp_used, zones_used) can't catch algorithm changes.
	#
	# Bump for a new stored metric COLUMN too. A column added without a bump
	# stays NULL on every row already in the db, so the feature reading it is
	# inert for exactly the history that would make it useful — the whole
	# activity archive.
	metrics_rev = 73
}
