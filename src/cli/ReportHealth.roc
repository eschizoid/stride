# ── reference and diagnostics: doctor, stats, zones, power-curve, pace-curve, tte ─
#
# These are the commands you run to check the ENGINE rather than the training:
# coverage, provenance, the configured zones, the power- and speed-duration curves
# and what they imply. Report.roc is split by command family under ADR 0001.
#
# Five helpers live in Report.roc rather than here. Three because each is shared with
# another family — the high/medium/low model lists (doctor + summary's coverage),
# Report.sport_filter_sql (power-curve + activities/top) and Report.cp_fit_as_of!
# (tte + activity). Moving a shared helper into one family is how a split turns into a
# tangle.
#
# Two are NOT shared and stay there only by adjacency, each serving this family alone:
# Report.sport_exact_sql, which pace-curve and tte pace both reach through
# speed_ladder!, and Report.sports_with_speed!, which serves pace-curve. They sit
# beside sport_filter_sql because they are the same concern — resolving a sport word
# to a SQL predicate — and splitting one across two files would be worse than the
# rule they break.
import Strava
import OpenMeteo
import Report
import ReportRaces
import Analyze
import Db
import Config
import Output
import Curves
import Dates
import Durability
import Intensity
import Metrics
import Progress
import Scoring
import Targets
import Thresholds
import Told
import Health
import Render
import Plan
import core.Bus
import core.Fit
import core.Sports
import core.Units
import Sql
import RenderActivity
import RenderFitness
import RenderPlan
import RenderDoctor
import RenderWeather
import pf.Stdout
import pf.Path
import pf.Sleep
import Picks

ReportHealth :: [].{
	# career + year-to-date totals per sport
	stats! : {} => Try({}, _)
	stats! = |{}| {
		path = Db.open_db!({})?
		# Human table only: the payload carries seconds and metres, and the units
		# setting reaches only the rendered table.
		units = Db.units!(path)?
		today_days = Db.today_days!(Db.resolve_time_mode!(path))
		year = (Dates.civil_from_days(today_days)).y
		# The cutoff below is the literal "0000-01-01", whose only job is to mean
		# EVERYTHING — and `WHERE start_local >= :cutoff` is NULL-false, so an unreadable
		# date silently removes an activity from a total printed under ALL TIME — the
		# count drops by one at exit 0. Refuses rather than reports: `stats` LISTS
		# totals, but the date decides MEMBERSHIP in an aggregate here, so a wrong date is
		# a wrong total.
		_ = Report.guard_activity_dates!(path)?
		# all-time reads the career_totals view - the one definition the
		# window's career view draws from; ytd keeps the cutoff query below
		# because a view cannot take a parameter
		all_time = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(sport AS TEXT) AS sport, sessions, CAST(secs AS INTEGER) AS moving_time, CAST(meters AS REAL) AS distance_m FROM career_totals ORDER BY sessions DESC, sport",
			bindings: [],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				sessions = Sql.i64("sessions")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				distance_m = Sql.f64("distance_m")(cols)(stmt)?
				Ok({ sport, sessions, moving_time, distance_m })
			},
		})?
		ytd = stats_rows!(path, "${(year).to_str()}-01-01")?
		if (Output.json_mode!({}))
			Output.emit_ok!({ all_time, ytd, ytd_year: year })
		else {
			# one row per sport as the athlete names it (Render.by_plain_name),
			# busiest first; the JSON keeps Strava's own sport_type rows
			to_table = |rows| {
				folded = Render.by_plain_name(rows, |r| r.sport, |a, b| { sport: a.sport, sessions: a.sessions + b.sessions, moving_time: a.moving_time + b.moving_time, distance_m: a.distance_m + b.distance_m })
				ordered = List.sort_with(folded, |a, b| if (a.row.sessions > b.row.sessions) Before else if (a.row.sessions < b.row.sessions) After else Same)
				Render.render_table(
					["sport", "sessions", "time", "distance"],
					List.map(
						ordered,
						|e| [
							e.name,
							(e.row.sessions).to_str(),
							"${Render.fmt0(e.row.moving_time.to_f64() / 3600.0)}h",
							(if (e.row.distance_m >= 1000.0) "${Render.fmt0(Render.dist_value(units, e.row.distance_m))} ${Render.dist_unit(units)}" else "-"),
						],
					),
				)
			}
			# an empty total is a sentence, never a header row over nothing: no
			# activity at all is the unfinished first run, and a year with none
			# yet waits for its first session
			if List.is_empty(all_time) {
				Stdout.line!(Report.no_activities_text)
			} else {
				Stdout.line!("ALL TIME")?
				Stdout.line!(to_table(all_time))?
				Stdout.line!("")?
				Stdout.line!("${(year).to_str()} YEAR TO DATE")?
				Stdout.line!(if (List.is_empty(ytd)) "nothing yet in ${(year).to_str()} — your first activity of the year starts this total" else to_table(ytd))
			}
		}
	}
	stats_rows! : Str, Str => Try(List({ sport : Str, sessions : I64, moving_time : I64, distance_m : F64 }), _)
	stats_rows! = |path, cutoff|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(sport_type AS TEXT), '') AS sport, COUNT(*) AS sessions,
				\\       CAST(COALESCE(SUM(moving_time), 0) AS INTEGER) AS moving_time,
				\\       CAST(COALESCE(SUM(distance), 0) AS REAL) AS distance_m
				\\FROM activities WHERE start_local >= :cutoff
				\\GROUP BY sport_type ORDER BY sessions DESC, sport_type
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				sessions = Sql.i64("sessions")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				distance_m = Sql.f64("distance_m")(cols)(stmt)?
				Ok({ sport, sessions, moving_time, distance_m })
			},
		})

	# dataset health report: how much of the history has usable data, which ladder
	# rung scored each activity, and what's honestly unscored. Trust, quantified.
	# the one-call coach-input payload
	doctor! : {} => Try({}, _)
	doctor! = |{}| {
		path = Db.open_db!({})?
		mode = Db.resolve_time_mode!(path)
		today = Db.today_days!(mode)
		# which home the path came from, so a coach can tell this database from
		# the one the window opens (`stride viz` names the same pair)
		home = Db.home!({})?
		# a database the other variable places, which this command does not read
		other = Db.elsewhere!({})?
		cov = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COUNT(*) AS total,
				# A coverage count: how many sessions the engine can use a heart rate
				# from. The predicate is the union in `Metrics.usable_hr_sql`: a plausible
				# scalar OR nonzero HR zone seconds. The zone arm matters because a session
				# scored `hr_zones` has its whole load computed from heart rate, while its
				# stored average can be implausible exactly because the strap misbehaved.
				# The union keeps `has_hr` from contradicting `with_hr`, the CAST stops a
				# BLOB reading as strapless (`Metrics.valid_hr_sql`), and the count is
				# reproducible from one call:
				#   jq '[.data[] | select(((.avg_hr>=35) and (.avg_hr<=220))
				#        or ((.z1_s+.z2_s+.z3_s+.z4_s+.z5_s)>0))] | length'
				# over `activities --json`. A non-NULL stream mean implies both arms, so
				# the bare column is read.
				#
				# `hr_known` beside it answers a different question: `_known` companions
				# decode from the stored NULL (AGENTS.md), so it says whether a heart rate
				# was recorded, not whether one can be used.
				\\       COALESCE(SUM(CASE WHEN ${Metrics.usable_hr_sql("a.avg_hr", "COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0)")} THEN 1 ELSE 0 END), 0) AS with_hr,
				\\       -- power counts when it was measured (core Sports.measured_watts_sql): an
				\\       -- estimate is Strava's model of speed and grade, which no curve or load reads
				\\       COALESCE(SUM(CASE WHEN COALESCE(a.avg_watts, a.weighted_avg_watts, 0) > 0 AND ${Sports.measured_watts_sql("a.device_watts")} THEN 1 ELSE 0 END), 0) AS with_power,
				\\       COALESCE(SUM(CASE WHEN COALESCE(a.avg_watts, a.weighted_avg_watts, 0) > 0 AND NOT (${Sports.measured_watts_sql("a.device_watts")}) THEN 1 ELSE 0 END), 0) AS with_estimated_power,
				\\       -- a stored body other than '{}'. octet_length takes a value's size from
				\\       -- its record header without loading the body, so only a two-byte body is
				\\       -- loaded for the comparison: a body of any other size cannot equal '{}'
				\\       COALESCE(SUM(CASE WHEN s.activity_id IS NOT NULL AND octet_length(s.raw_json) IS NOT NULL AND (octet_length(s.raw_json) <> 2 OR s.raw_json <> '{}') THEN 1 ELSE 0 END), 0) AS with_streams,
				\\       COALESCE(SUM(CASE WHEN m.activity_id IS NULL THEN 1 ELSE 0 END), 0) AS unanalyzed,
				\\       COALESCE(SUM(CASE WHEN COALESCE(m.tss, 0) = 0 AND m.activity_id IS NOT NULL THEN 1 ELSE 0 END), 0) AS zero_load,
				\\       -- two populations of rows the engine cannot place in time: `undateable`
				\\       -- matches the published `date_known` (the date itself will not parse), and
				\\       -- `unrankable` is the ORDER BY hoist's own predicate (date or clock unusable),
				\\       -- a superset that counts exactly what `activities` lists first. Counts, not
				\\       -- verdicts (ADR 0012); the ids come from `activities`.
				\\       COALESCE(SUM(1 - ${Report.date_known_sql}), 0) AS undateable,
				\\       COALESCE(SUM(CASE WHEN ${Report.rankable_sql} THEN 0 ELSE 1 END), 0) AS unrankable
				\\FROM activities a
				\\LEFT JOIN streams s ON s.activity_id = a.id
				\\LEFT JOIN activity_metrics m ON m.activity_id = a.id
			,
			bindings: [],
			row: |cols| |stmt| {
				total = Sql.i64("total")(cols)(stmt)?
				with_hr = Sql.i64("with_hr")(cols)(stmt)?
				with_power = Sql.i64("with_power")(cols)(stmt)?
				with_estimated_power = Sql.i64("with_estimated_power")(cols)(stmt)?
				with_streams = Sql.i64("with_streams")(cols)(stmt)?
				unanalyzed = Sql.i64("unanalyzed")(cols)(stmt)?
				zero_load = Sql.i64("zero_load")(cols)(stmt)?
				undateable = Sql.i64("undateable")(cols)(stmt)?
				unrankable = Sql.i64("unrankable")(cols)(stmt)?
				Ok({ total, with_hr, with_power, with_estimated_power, with_streams, unanalyzed, zero_load, undateable, unrankable })
			},
		})?
		models = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(CAST(load_model AS TEXT), 'unknown (pre-provenance)') AS model, COUNT(*) AS n FROM activity_metrics GROUP BY load_model ORDER BY n DESC, load_model",
			bindings: [],
			rows: |cols| |stmt| {
				model = Sql.str("model")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				Ok({ model, n })
			},
		})?
		conf = Sql.query!({
			path: Path.utf8(path),
			query: \\-- each metrics row in its confidence tier, read from its load_model and sport
				\\-- (Scoring.confidence_sql), never stored. The e2e cross-checks the high count
				\\-- against the high rung list with one fixture row per rung that survives to
				\\-- b_doctor!, so a new rung here needs its own surviving fixture row or the
				\\-- guard stops covering it.
				\\SELECT COALESCE(SUM(CASE WHEN x.conf = 'high' THEN 1 ELSE 0 END),0) AS hi,
				\\       COALESCE(SUM(CASE WHEN x.conf = 'medium' THEN 1 ELSE 0 END),0) AS med,
				\\       COALESCE(SUM(CASE WHEN x.conf = 'low' THEN 1 ELSE 0 END),0) AS lo,
				\\       COALESCE(SUM(CASE WHEN x.conf = 'none' THEN 1 ELSE 0 END),0) AS non
				\\FROM (SELECT ${Scoring.confidence_sql("m", "a")} AS conf
				\\      FROM activity_metrics m LEFT JOIN activities a ON a.id = m.activity_id) x
			,
			bindings: [],
			row: |cols| |stmt| {
				hi = Sql.i64("hi")(cols)(stmt)?
				med = Sql.i64("med")(cols)(stmt)?
				lo = Sql.i64("lo")(cols)(stmt)?
				non = Sql.i64("non")(cols)(stmt)?
				Ok({ hi, med, lo, non })
			},
		})?
		# How many activities carry each of these Strava fields: the list's
		# indoor flag, power-meter flag and workout type, and the moving, grade
		# and cadence streams. A list field is NULL until a sync re-lists the
		# row, so the gap to `activities` is what `sync --all` would fill for
		# rows Strava still lists. A stream type counts where the stored body
		# holds its key: a body fetched before the type was asked for never
		# does, and a stored body is not fetched again. The only strings in a
		# streams answer besides its keys are a series type (distance or time)
		# and a resolution (low, medium or high), per the reference's stream
		# models, so a quoted type name found in the body is its key, and no
		# body is parsed to count it.
		fields = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(SUM(CASE WHEN a.trainer IS NOT NULL THEN 1 ELSE 0 END), 0) AS n_trainer,
				\\       COALESCE(SUM(CASE WHEN a.device_watts IS NOT NULL THEN 1 ELSE 0 END), 0) AS n_device_watts,
				\\       COALESCE(SUM(CASE WHEN a.workout_type IS NOT NULL THEN 1 ELSE 0 END), 0) AS n_workout_type,
				\\       COALESCE(SUM(CASE WHEN instr(CAST(s.raw_json AS TEXT), '"moving"') > 0 THEN 1 ELSE 0 END), 0) AS n_moving,
				\\       COALESCE(SUM(CASE WHEN instr(CAST(s.raw_json AS TEXT), '"grade_smooth"') > 0 THEN 1 ELSE 0 END), 0) AS n_grade,
				\\       COALESCE(SUM(CASE WHEN instr(CAST(s.raw_json AS TEXT), '"cadence"') > 0 THEN 1 ELSE 0 END), 0) AS n_cadence
				\\FROM activities a
				\\LEFT JOIN streams s ON s.activity_id = a.id
			,
			bindings: [],
			row: |cols| |stmt| {
				trainer = Sql.i64("n_trainer")(cols)(stmt)?
				device_watts = Sql.i64("n_device_watts")(cols)(stmt)?
				workout_type = Sql.i64("n_workout_type")(cols)(stmt)?
				moving = Sql.i64("n_moving")(cols)(stmt)?
				grade_smooth = Sql.i64("n_grade")(cols)(stmt)?
				cadence = Sql.i64("n_cadence")(cols)(stmt)?
				Ok({ trainer, device_watts, workout_type, moving, grade_smooth, cadence })
			},
		})?
		connected = Db.strava_connected!(path)?
		# zones on a home an export alone filled come from one heart rate,
		# since setup there starts with Strava's steps
		by_setup = !(Db.export_only!(path)?)
		pending = Strava.pending_streams!(path)?
		pending_r = Strava.pending_routes!(path)?
		capped = Strava.capped_streams!(path)?
		capped_r = Strava.capped_routes!(path)?
		pending_l = Strava.pending_laps!(path)?
		capped_l = Strava.capped_laps!(path)?
		# swims and runs left unscored with a distance and no threshold pace
		# (Thresholds.unscored_reason_sql): the fill had too few measured
		# sessions of their sport to score them from, or could not read them
		why_sql = Thresholds.unscored_reason_sql("a", "m")
		no_pace_threshold = |fam, own|
			"SELECT COUNT(*) AS n FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE ${why_sql} IN ('${Thresholds.unscored_too_few_measured}', '${own}') AND a.sport_family = '${Sports.canonical(fam)}' AND COALESCE(a.distance, 0) > 0 AND COALESCE(m.threshold_pace_used, 0) = 0"
		no_css = Sql.query!({
			path: Path.utf8(path),
			query: no_pace_threshold("Swim", Thresholds.unscored_no_css),
			bindings: [],
			row: Sql.i64("n"),
		})?
		no_threshold = Sql.query!({
			path: Path.utf8(path),
			query: no_pace_threshold("Run", Thresholds.unscored_no_threshold_pace),
			bindings: [],
			row: Sql.i64("n"),
		})?
		# the sessions the fill estimated (Scoring.fill_load), by sport type,
		# for SCORING's estimated item
		imputed = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS sport, COUNT(*) AS n, COALESCE(SUM(a.moving_time),0) AS moving_time
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE m.load_model = :imputed
				\\GROUP BY a.sport_type ORDER BY n DESC, a.sport_type
			,
			bindings: [{ name: ":imputed", value: String(Scoring.imputed_load_model) }],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				row : Health.Imputed
				row = { sport, n, moving_time }
				Ok(row)
			},
		})?
		# every session with no load, by its sport type and why
		# (Thresholds.unscored_reason_sql), for SCORING's items; a session
		# analyze has not reached is DATA's
		unscored = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(x.why AS TEXT), '') AS why, COALESCE(CAST(x.sport AS TEXT), '') AS sport, COUNT(*) AS n, COALESCE(SUM(x.moving_time),0) AS moving_time
				\\FROM (SELECT COALESCE(CAST(${Thresholds.unscored_reason_sql("a", "m")} AS TEXT), '') AS why, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport, a.moving_time AS moving_time
				\\      FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id) x
				\\WHERE x.why NOT IN ('', '${Thresholds.unscored_not_analyzed}')
				\\GROUP BY x.why, x.sport ORDER BY n DESC, x.why, x.sport
			,
			bindings: [],
			rows: |cols| |stmt| {
				reason = Sql.str("why")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				row : Health.Unscored
				row = { reason, sport, n, moving_time }
				Ok(row)
			},
		})?
		# every session of the history with its moving time, by family and
		# confidence tier, the unscored ones included
		cov_rows = Report.coverage_rows!(path, "")?
		coverage = { total: Scoring.tally(cov_rows), families: Scoring.coverage_families(cov_rows) }
		cfg = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT (SELECT COUNT(DISTINCT ${Sports.power_population_sql("a")}) FROM activity_metrics m
				\\        JOIN activities a ON a.id = m.activity_id WHERE m.ftp_used > 0 AND a.sport_family IS NOT NULL AND a.sport_family <> '') AS derived_ftp_sports,
				\\       COALESCE(SUM(CASE WHEN key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') THEN 1 ELSE 0 END),0) AS zones_set,
				\\       COALESCE(SUM(CASE WHEN key GLOB 'hr_z[1-4]_max_?*' THEN 1 ELSE 0 END),0) AS sport_zone_overrides
				\\FROM config
			,
			bindings: [],
			row: |cols| |stmt| {
				derived_ftp_sports = Sql.i64("derived_ftp_sports")(cols)(stmt)?
				zones_set = Sql.i64("zones_set")(cols)(stmt)?
				sport_zone_overrides = Sql.i64("sport_zone_overrides")(cols)(stmt)?
				Ok({ derived_ftp_sports, zones_set, sport_zone_overrides })
			},
		})?
		# strength-class sessions without a rating, and what scored each:
		# aggregate in Roc so the sport list can't drift from Sports.class
		sports = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS sport, CASE WHEN r.activity_id IS NULL THEN 0 ELSE 1 END AS rated, COALESCE(CAST(m.load_model AS TEXT), '') AS lm FROM activities a LEFT JOIN session_ratings r ON r.activity_id = a.id LEFT JOIN activity_metrics m ON m.activity_id = a.id",
			bindings: [],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				rated = Sql.i64("rated")(cols)(stmt)?
				lm = Sql.str("lm")(cols)(stmt)?
				Ok({ sport, rated, lm })
			},
		})?
		unrated_lifts = List.keep_if(sports, |r| Sports.class(r.sport) == StrengthLike and r.rated == 0)
		strength_unrated = List.len(unrated_lifts)
		strength_calibrated = List.len(List.keep_if(unrated_lifts, |r| r.lm == Scoring.calibrated_load_model)).to_i64_wrap()
		strength_hr_alone = List.len(List.keep_if(unrated_lifts, |r| List.contains(Scoring.hr_load_models, r.lm))).to_i64_wrap()
		rated_total = List.len(List.keep_if(sports, |r| r.rated == 1))
		# the Workouts with no recorded sets, and those of them the split
		# leaves out, as the activity_intensity view reads the athlete's
		# declaration that Workouts are lifting
		workout_rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n, COALESCE(SUM(CASE WHEN ai.polarized = 0 THEN 1 ELSE 0 END), 0) AS lifting FROM activities a JOIN activity_intensity ai ON ai.activity_id = a.id WHERE a.sport_type = 'Workout' AND NOT EXISTS (SELECT 1 FROM strength_sets ss WHERE ss.activity_id = a.id)",
			bindings: [],
			rows: |cols| |stmt| {
				n = Sql.i64("n")(cols)(stmt)?
				lifting = Sql.i64("lifting")(cols)(stmt)?
				Ok({ n, lifting })
			},
		})?
		workouts = List.first(workout_rows).ok_or({ n: 0, lifting: 0 })
		missing_sets = Report.strength_without_sets_ids!(path, today)?
		unread_sets = Report.strength_unread!(path, today)?
		# ── data-quality watchdog: streaks and counts the engine already knows ──
		# Anchored to the LOCAL day like every other window, not SQLite's `now`, so a user
		# west of UTC does not get a window that ends tomorrow.
		cutoff30 = Dates.days_to_date_str(today - 30)
		# newest-first, and bounded: a streak only needs enough rows to find the session
		# that DID record HR. 200 is far past any plausible strapless run.
		recent_hr = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				# Same predicate as `with_hr`, and it has to be: a session counted as having
				# usable HR up there and strapless down here would put two contradictory sentences
				# in one `doctor` run. The join is what the zone arm needs — reading `FROM
				# activities` alone could only ever see the stored average.
				\\       CASE WHEN ${Metrics.usable_hr_sql("a.avg_hr", "COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0)")} THEN 1 ELSE 0 END AS has_hr
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\ORDER BY ${Dates.rank_ts_sql("a.start_local", Desc)}, a.id DESC LIMIT 200
			,
			bindings: [],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				has_hr = Sql.i64("has_hr")(cols)(stmt)?
				Ok({ sport, has_hr: has_hr == 1 })
			},
		})?
		hr_missing_streak = Scoring.hr_missing_streak(recent_hr)
		# device_watts = 0 is Strava saying the watts were ESTIMATED, not measured. NULL
		# (pre-flag syncs, CSV imports) coalesces to 1: unknown is not evidence of
		# estimation, matching how the scoring ladder reads the same column.
		est_power_30d = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COUNT(*) AS n FROM activities
				\\WHERE start_local >= :cutoff
				\\  AND COALESCE(device_watts, 1) = 0
				\\  AND COALESCE(avg_watts, weighted_avg_watts, 0) > 0
			,
			bindings: [{ name: ":cutoff", value: String(cutoff30) }],
			row: Sql.i64("n"),
		})?
		# Pooled share over the window AND the worst single session, because they answer
		# different questions: pooled is the trend ("is my strap degrading"), worst is the
		# incident ("did something break on Tuesday"). A pooled number alone hides one
		# dead-strap session inside a big volume week; a per-session average alone spikes
		# every week with a lot of short sessions. Both, or neither is trustworthy.
		# NULLIF guards the divide: an activity with no samples contributes nothing rather
		# than a division by zero.
		junk = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(
				\\         100.0 * SUM(COALESCE(m.hr_samples_dropped,0) + COALESCE(m.watts_samples_dropped,0))
				\\         / NULLIF(SUM(COALESCE(m.hr_samples_total,0) + COALESCE(m.watts_samples_total,0)), 0), 0.0) AS pooled,
				\\       COALESCE(MAX(
				\\         100.0 * (COALESCE(m.hr_samples_dropped,0) + COALESCE(m.watts_samples_dropped,0))
				\\         / NULLIF(COALESCE(m.hr_samples_total,0) + COALESCE(m.watts_samples_total,0), 0)), 0.0) AS worst
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE a.start_local >= :cutoff
			,
			bindings: [{ name: ":cutoff", value: String(cutoff30) }],
			row: |cols| |stmt| {
				pooled = Sql.f64("pooled")(cols)(stmt)?
				worst = Sql.f64("worst")(cols)(stmt)?
				Ok({ pooled, worst })
			},
		})?
		# The families whose heart rate one shared set of global zones judges
		# (Intensity.global_zone_families): every session of the window with a usable
		# heart rate, by the predicate `with_hr` counts with, and whether the
		# evidence rule refused its threshold (Analyze.threshold_refused_sql), which
		# only a scored session can say.
		gz_cutoff = Dates.days_to_date_str(today - Intensity.global_zone_window_days)
		gz_sessions = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       CASE WHEN m.activity_id IS NOT NULL AND ${Analyze.threshold_refused_sql} THEN 1 ELSE 0 END AS refused
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.start_local >= :cutoff
				\\  AND ${Metrics.usable_hr_sql("a.avg_hr", "COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0)")}
				\\ORDER BY a.sport_family, a.sport_type, a.id
			,
			bindings: [{ name: ":cutoff", value: String(gz_cutoff) }],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				refused = Sql.i64("refused")(cols)(stmt)?
				Ok({ sport, refused: refused == 1 })
			},
		})?
		sport_zone_keys = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(key AS TEXT) AS k FROM config WHERE key GLOB 'hr_z[1-4]_max_?*'",
			bindings: [],
			rows: Sql.str("k"),
		})?
		jmode = Db.journal_mode!(path)?
		time_desc =
			match mode {
				Zone(name, off) => "timezone ${name} (${Db.fmt_offset(off)} now, DST-aware)"
				FixedOffset(off) => "fixed offset ${Db.fmt_offset(off)} (adjust seasonally for DST)"
				BadZone(name, off) => "timezone '${name}' is not a zone this system can place — using ${Db.fmt_offset(off)}; fix the name or set utc_offset_minutes"
				BadOffset(raw) => "utc_offset_minutes '${raw}' is not a whole number — using UTC; fix it with `stride config set utc_offset_minutes <minutes east of UTC>"
				Utc => "UTC (set `timezone` or `utc_offset_minutes` if you're not on UTC)"
			}
		# Bool-TYPED, not bare True/False tags: the builtin JSON serializes a bare tag as the
		# string "True"/"False", which breaks the boolean contract (a consumer sees "True",
		# not true). Same rule as the config `redacted` field. `1 == 1` / `1 == 0` are Bool.
		time_ok =
			match mode {
				BadZone(_, _) => 1 == 0
				BadOffset(_) => 1 == 0
				_ => 1 == 1
			}
		# Not `?`: doctor diagnoses a broken installation, so it must not die on the thing
		# it reports. Three conditions block the count (global zones absent, a global key
		# unparseable, a per-sport override unparseable) and `plan` survives only the
		# last, which is why doctor needs three arms where plan needs one.
		#
		# Annotated so the Bool guarantee is LOCAL: without it, rewriting the human
		# screen's `if` as a `match` would let `known` infer a bare tag union and the
		# encoder would emit the STRING "False". The Err arms carry the inspected error —
		# a transient SQLITE_BUSY reported as "could not be computed" is the worst
		# diagnosis a diagnostic can give.
		awaiting : { count : U64, known : Bool, problem : Str, unset : Bool }
		awaiting =
			match Analyze.load_zone_config!(path) {
				Err(MissingConfig) => { count: 0, known: False, problem: Output.zones_unset_for(by_setup), unset: True }
				Err(UnreadableConfig(key, raw)) => { count: 0, known: False, problem: Output.unreadable_config_msg(key, raw), unset: False }
				Err(SqliteErr(code, msg)) => { count: 0, known: False, problem: "the database refused the zone-config read (${Str.inspect(code)}): ${msg}", unset: False }
				Err(_) => { count: 0, known: False, problem: "the zone config could not be read", unset: False }
				Ok(zb) =>
					match Analyze.pending_metrics_count!(path, zb) {
						Ok(n) => { count: n, known: True, problem: "", unset: False }
						Err(UnreadableConfig(key, raw)) => { count: 0, known: False, problem: Output.unreadable_config_msg(key, raw), unset: False }
						Err(SqliteErr(code, msg)) => { count: 0, known: False, problem: "the database refused the pending-metrics count (${Str.inspect(code)}): ${msg}", unset: False }
						Err(_) => { count: 0, known: False, problem: "the pending-metrics count could not be computed", unset: False }
					}
			}
		# how close the projection's forecast has been (ADR 0022); a check
		# that cannot run says why rather than stopping the diagnosis
		forecast_check = Plan.forecast_check_today!(path, today)
		# the stored weather forecast and the place it is for (ADR 0023)
		wx = OpenMeteo.doctor!(path)?
		wx_local = OpenMeteo.fetched_local!(path, mode)?
		# the unit system every human screen reads in, and what decided it
		units_in = Db.units_resolved!(path)?
		# where the ride family's FTP today was set, indoors or out, the FTP
		# `zones` and `power-curve` report, read from a test by their rule
		ride_ftp = Db.sport_ftp!(path, today, "Ride")?
		ride_test = Db.test_in_force_today!(path, today, "power", "Ride", "")?
		ride_from_test = Thresholds.test_sets_threshold(ride_test.value, ride_ftp)
		ftp_setting = Db.ftp_setting!(path, "Ride", Dates.days_to_date_str(today - 60), ride_ftp, if (ride_from_test) ride_test.activity_id else 0)?
		# the ride family's critical power as `tte` fits it today, or why it
		# has none (Report.cp_fit_as_of!)
		cp_days = 90.U64
		ride_cp_fit = Report.cp_fit_as_of!(path, "Ride", Dates.days_to_date_str(today), cp_days)?
		ride_zones = if (ride_cp_fit.status == "no_hard_effort") Report.fit_zone_words!(path, "Ride")? else ""
		ride_cp_known : Bool
		ride_cp_known = ride_cp_fit.status == "fitted"
		# the cycling sessions on record: doctor prints its ride lines only for
		# an athlete who rides
		ride_sessions = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM activities WHERE sport_family = :f",
			bindings: [{ name: ":f", value: String("Ride") }],
			row: Sql.i64("n"),
		})?
		# every threshold stride scores by, why an absent one is absent, and
		# what easy training shows (Health), read once for both halves: the
		# payload's sentences in metric, the screen's in the athlete's units
		thr_inputs = Report.threshold_inputs!(path, today)?
		# whether a new test is due for each, one answer for every surface
		# (test_due!), read once and worded in either units
		dues = List.map_try!(Report.threshold_rows(Metric, thr_inputs), |r| test_due!(path, today, r))?
		rows_in = |units| List.map2(Report.threshold_rows(units, thr_inputs), dues, Health.with_test_due)
		# each sport family trained in the threshold window, with how its
		# sessions were scored, most sessions first: the THRESHOLDS area lists
		# a family no threshold row names as scored without one
		fam_models = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(COALESCE(a.sport_family, a.sport_type) AS TEXT), '') AS fam, COALESCE(CAST(m.load_model AS TEXT), '') AS lm, COUNT(*) AS n,
				\\       COALESCE(CAST(MAX(${Thresholds.unscored_reason_sql("a", "m")}) AS TEXT), '') AS why
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.start_local >= :cutoff
				\\GROUP BY fam, lm ORDER BY fam, n DESC, lm
			,
			bindings: [{ name: ":cutoff", value: String(Dates.days_to_date_str(today - Health.window_days)) }],
			rows: |cols| |stmt| {
				fam = Sql.str("fam")(cols)(stmt)?
				lm = Sql.str("lm")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				why = Sql.str("why")(cols)(stmt)?
				Ok({ fam, lm, n, why })
			},
		})?
		unthresholded = RenderActivity.scored_without_threshold(fam_models)
		# every session scored on power or pace, with each other rung's load on
		# it where it carries that rung's signal, for the rung comparison
		# (Scoring.rung_ratios): the heart-rate rung's load analyze stored,
		# Strava's relative effort, and the rating's session-RPE load
		rung_rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(a.sport_family AS TEXT) AS fam, CAST(m.tss AS REAL) AS ref,
				\\       CASE WHEN m.hr_load > 0 THEN CAST(m.hr_load AS REAL) END AS hrl,
				\\       CASE WHEN a.relative_effort > 0 THEN CAST(a.relative_effort AS REAL) END AS re,
				\\       CASE WHEN r.rpe > 0 AND a.moving_time > 0 THEN CAST(r.rpe AS REAL) END AS rpe,
				\\       CAST(COALESCE(a.moving_time, 0) AS INTEGER) AS mt
				\\FROM activities a
				\\JOIN activity_metrics m ON m.activity_id = a.id
				\\LEFT JOIN session_ratings r ON r.activity_id = a.id
				\\WHERE m.load_model IN (${Report.high_models_sql}) AND m.tss > 0
				\\  AND a.sport_family IS NOT NULL AND a.sport_family <> ''
				\\ORDER BY fam, a.id
			,
			bindings: [],
			rows: |cols| |stmt| {
				family = Sql.str("fam")(cols)(stmt)?
				reference = Sql.f64("ref")(cols)(stmt)?
				hrl = Sql.nullable_f64("hrl")(cols)(stmt)?
				re = Sql.nullable_f64("re")(cols)(stmt)?
				rpe = Sql.nullable_f64("rpe")(cols)(stmt)?
				mt = Sql.i64("mt")(cols)(stmt)?
				known = |v|
					match v {
						NotNull(x) => Ok(x)
						Null => Err(Missing)
					}
				row : Scoring.RungSession
				row = { family, reference, hr: known(hrl), relative_effort: known(re), rating: Try.map_ok(known(rpe), |x| Scoring.srpe_load({ rpe: x, moving_time: mt })) }
				Ok(row)
			},
		})?
		rungs = Scoring.rung_ratios(rung_rows)
		markers = Report.markers!(path, today)?
		marks = markers.emitted
		counts : Health.Counts
		counts = {
			activities: cov.total,
			unanalyzed: cov.unanalyzed,
			awaiting: (awaiting.count).to_i64_wrap(),
			awaiting_known: awaiting.known,
			config_error: awaiting.problem,
			zones_unset: awaiting.unset,
			undateable: cov.undateable,
			unrankable: cov.unrankable,
			time_ok,
			in_utc: Db.in_utc(mode),
			strength_without_sets: (List.len(missing_sets)).to_i64_wrap(),
			strength_unread_lines: List.fold(unread_sets, 0, |n, u| n + List.len(u.lines).to_i64_wrap()),
			strength_unrated: strength_unrated.to_i64_wrap(),
			strength_calibrated,
			strength_hr_alone,
			workouts_setless: workouts.n,
			workouts_lifting: workouts.lifting,
			rated: rated_total.to_i64_wrap(),
			conf_high: conf.hi,
			conf_medium: conf.med,
			conf_low: conf.lo,
			conf_none: conf.non,
			unscored,
			imputed,
			coverage: coverage.total,
			hr_missing_streak: hr_missing_streak.to_i64_wrap(),
			pending_streams: pending,
			pending_routes: pending_r,
			pending_laps: pending_l,
			capped: capped + capped_r + capped_l,
			connected,
		}
		# what doctor's told-effort checks find (ADR 0032 §5)
		told_items = List.join(List.map(Db.told_check_inputs!(path)?, |c| Told.checks(c, today)))
		areas_in = |units|
			[
				Health.data_area(counts),
				Health.scoring_area(counts),
				Health.sync_area(counts),
				Health.thresholds_area(units, rows_in(units), unthresholded, told_items),
				Health.zones_area(marks.zone_check, by_setup, Health.config_unreadable(counts)),
				Health.easy_area(marks.efficiency, marks.durability, marks.work_share, markers.unjudged_sports),
			]
		areas = areas_in(Metric)
		screen_areas = areas_in(units_in.units)
		verdict = Health.verdict_sentence(areas, marks.efficiency, counts)
		payload = {
			activities: cov.total,
			with_hr: cov.with_hr,
			with_power: cov.with_power,
			with_estimated_power: cov.with_estimated_power,
			with_streams: cov.with_streams,
			unanalyzed: cov.unanalyzed,
			undateable_activities: cov.undateable,
			unrankable_activities: cov.unrankable,
			rated: rated_total,
			strength_unrated: strength_unrated.to_i64_wrap(),
			strength_without_sets: (List.len(missing_sets)).to_i64_wrap(),
			strength_without_sets_ids: missing_sets,
			strength_unread_lines: List.fold(unread_sets, 0, |n, u| n + List.len(u.lines).to_i64_wrap()),
			strength_unread_ids: List.map(unread_sets, |u| u.id),
			scored_by: models,
			# every session of the history and its moving time by confidence
			# tier, in all and per family, the unscored ones included; an
			# estimated session is in the low tier and counted again in
			# `estimated` (Scoring.tally)
			coverage,
			# each family's heart-rate, relative-effort and rating load against
			# power or pace on the sessions that carry both (Scoring.rung_ratios)
			rung_ratios: rungs,
			runs_without_threshold: no_threshold,
			pending_streams: pending,
			pending_routes: pending_r,
			streams_retry_capped: capped,
			routes_retry_capped: capped_r,
			pending_laps: pending_l,
			laps_retry_capped: capped_l,
			# false on a home filled by `stride import` alone: what is pending
			# above never arrives
			strava_connected: connected,
			swims_without_css: no_css,
			# activities carrying each list flag and each moving, grade or cadence stream
			strava_fields: fields,
			# What `analyze` would recompute right now, beside `unanalyzed` (rows never scored):
			# after a changed FTP or metrics_rev every row is due while `unanalyzed` stays 0.
			# Shares Analyze.pending_metrics_count! with `plan` and with `analyze` itself, so
			# the three cannot disagree; that predicate parses each stored route for its
			# positions, so its cost grows with stored routes.
			awaiting_metrics: awaiting.count,
			awaiting_metrics_known: awaiting.known,
			# why the count is unknown, which `plan` cannot say because it degrades to
			# `known: false`; "" when the count was computed
			config_error: awaiting.problem,
			ftp_derived_sports: cfg.derived_ftp_sports,
			ftp_setting,
			ride_cp: {
				known: ride_cp_known,
				cp: ride_cp_fit.cp,
				w_prime: ride_cp_fit.w_prime,
				fit_r2: ride_cp_fit.r2,
				fit_points: ride_cp_fit.points,
				fit_qualified_points: ride_cp_fit.qualified,
				fit_status: ride_cp_fit.status,
				fit_reason: RenderFitness.fit_reason(ride_cp_fit.status, cp_days, "cp3-12", ride_cp_fit.over_dur_s, ride_cp_fit.over, ride_zones),
				window_days: cp_days,
				sessions: ride_sessions,
			},
			zones_set: cfg.zones_set >= 4,
			sport_zone_overrides: cfg.sport_zone_overrides,
			global_zones: {
				window_days: Intensity.global_zone_window_days,
				families: Intensity.global_zone_families(sport_zone_keys, gz_sessions),
			},
			time: time_desc,
			time_ok: time_ok,
			timezone_known: Db.timezone_known(mode),
			# always resolved, so no `_known` flag: `units_source` "default" is what
			# says neither a config nor the weights decided it, and `units_default_reason_code`
			# says why (ADR 0009's discriminators, "" when something decided)
			units: Units.name(units_in.units),
			units_source: Units.source_name(units_in.source),
			units_default_reason_code: Units.default_reason(units_in.source),
			# a stored `units` value that reads as neither system, read as unset; ""
			# when the row is absent or understood
			units_unread_config: units_in.unread,
			# WAL is what lets a query command run alongside a long analyze without either
			# aborting. It can silently fail to engage on filesystems lacking the shared
			# memory it needs, so report what is actually in force instead of assuming.
			journal_mode: jmode,
			concurrent_reads_ok: jmode == "wal",
			# numbers only, no advice — the coach reads them and decides (house rule)
			hr_missing_streak: hr_missing_streak.to_i64_wrap(),
			estimated_power_count_30d: est_power_30d,
			junk_filtered_pct_30d: junk.pooled,
			junk_worst_session_pct_30d: junk.worst,
			forecast_check,
			# where fitness and fatigue started (ADR 0029), as summary carries it
			fitness_start: Analyze.load_start!(path)?,
			weather: wx,
			database_path: path,
			home_variable: home.variable,
			other_database_path: other.other_db,
			# Health's reading of all of the above, an area at a time, and the
			# rows and markers its THRESHOLDS, ZONES and EASY WORK areas read
			areas,
			verdict,
			thresholds: rows_in(Metric),
			markers: marks,
		}
		Output.out!(
			payload,
			|p| {
				head = RenderDoctor.doctor_head(Dates.days_to_date_str(today), screen_areas, p.verdict)
				model_lines = List.map(p.scored_by, |mrow| "    ${RenderActivity.load_model_name(mrow.model)}: ${(mrow.n).to_str()}")
				hint =
					if (p.strength_unrated > 0)
						["", "  → ${(p.strength_unrated).to_str()} strength-class sessions have no rating — ${Health.rating_how} scores them honestly"]
					else
						[]
				missing_sets_hint =
					if (p.strength_without_sets > 0)
						["", "  → ${(p.strength_without_sets).to_str()} strength sessions in the last ${(Report.strength_missing_window_days).to_str()} days have no sets: ${Str.join_with(List.map(p.strength_without_sets_ids, |i| i.to_str()), ", ")} — paste the share summary into the description, or `stride strength import` the Strava log"]
					else
						[]
				unread_hint =
					if (p.strength_unread_lines > 0)
						["", "  → ${(p.strength_unread_lines).to_str()} pieces of strength text in the last ${(Report.strength_missing_window_days).to_str()} days could not be read, so their sets are missing from tonnage: ${Str.join_with(List.map(p.strength_unread_ids, |i| i.to_str()), ", ")} — fix a pasted line in the description, then `stride sync`; for a logged session, re-run `stride strength import` with a corrected log"]
					else
						[]
				# a list of zero or one lines, like `hint` above, so `""` keeps meaning
				# "deliberate section spacer" everywhere in this screen
				undateable =
					if (p.undateable_activities > 0)
						["  activities with an unreadable date: ${(p.undateable_activities).to_str()} — `stride activities` lists them first; `stride sync --all` replaces each one Strava still lists"]
					else
						[]
				# the activities with a readable date but an unusable clock, printed as the
				# remainder over the undateable line because the two populations are nested;
				# when it prints alone it carries the repair pointer itself
				unrankable =
					if (p.unrankable_activities > p.undateable_activities)
						if (p.undateable_activities > 0)
							["  activities the engine cannot order in time: ${(p.unrankable_activities - p.undateable_activities).to_str()} more — a readable date with an unusable clock; same repair"]
						else
							["  activities the engine cannot order in time: ${(p.unrankable_activities).to_str()} — a readable date with an unusable clock; `stride activities` lists them first; `stride sync --all` replaces each one Strava still lists"]
					else
						[]
				# fault counts, so silent at zero like the date-health lines: streams,
				# routes and laps that failed Strava.stream_attempt_cap fetches leave
				# `pending_streams`, `pending_routes` and `pending_laps`, and these
				# lines are where they stay visible
				capped_line =
					if (p.streams_retry_capped > 0)
						["  streams that would not decode after ${(Strava.stream_attempt_cap).to_str()} or more fetches: ${(p.streams_retry_capped).to_str()} — plain syncs stopped asking; `stride sync --all` fetches them again"]
					else
						[]
				capped_routes_line =
					if (p.routes_retry_capped > 0)
						["  GPS routes that would not decode after ${(Strava.stream_attempt_cap).to_str()} or more fetches: ${(p.routes_retry_capped).to_str()} — plain syncs stopped asking; `stride sync --all` fetches them again"]
					else
						[]
				capped_laps_line =
					if (p.laps_retry_capped > 0)
						["  swims whose laps would not decode after ${(Strava.stream_attempt_cap).to_str()} or more fetches: ${(p.laps_retry_capped).to_str()} — their rests are read from their streams; `stride sync --all` fetches the laps again"]
					else
						[]
				# swims unscored for want of a threshold pace, named with what scores
				# them meanwhile and what sets one
				no_css_line =
					if (p.swims_without_css > 0)
						["  swims unscored for want of a threshold pace (critical swim speed), of heart rate and of ${Scoring.fill_min_sessions.to_str()} measured swims before each to fill from: ${(p.swims_without_css).to_str()} — ${Health.rating_how} scores one from your rating; ${Sports.css_how} (`stride mark <id> css` marks one), then `stride analyze`"]
					else
						[]
				# runs unscored for want of a threshold pace, named with what scores
				# them meanwhile and what sets one
				no_threshold_line =
					if (p.runs_without_threshold > 0)
						["  runs unscored for want of a threshold pace (no hard effort in their 60 days), of heart rate and of ${Scoring.fill_min_sessions.to_str()} measured runs before each to fill from: ${(p.runs_without_threshold).to_str()} — ${Health.rating_how} scores one from your rating; ${Sports.run_threshold_how}"]
					else
						[]
				# silent when no set is shared, like the fault lines above. Zones of a
				# sport's own are named as the fix only when a family on the set has a
				# threshold today beside one the set refused: otherwise no sport's heart
				# rate shows the set fits another better, and the THRESHOLDS area
				# names each absent threshold's cause.
				set_by_set = |f| List.any(p.thresholds, |r| r.known and Sports.population_family(r.sport) == f.family)
				split_refusal = List.any(p.global_zones.families, |f| f.refused > 0) and List.any(p.global_zones.families, set_by_set)
				global_zone_lines =
					if (List.is_empty(p.global_zones.families))
						[]
					else
						List.join([
							["  sports sharing the global heart-rate zones (last ${(p.global_zones.window_days).to_str()} days), a set that fits one sport's heart rate at most:"],
							List.map(
								p.global_zones.families,
								|f| {
									why = if (f.refused > 0) "${(f.refused).to_str()} refused a threshold for too little time above Z3" else "none refused a threshold"
									"    ${f.family}: ${(f.sessions).to_str()} sessions with heart rate, ${why} · keys for zones of its own: ${Str.join_with(f.keys, ", ")}"
								},
							),
							if split_refusal {
								["  → `stride config set <key> <bpm>` sets one, or `stride mark <id> tt30 --apply-zones` on a 30-minute all-out session sets all four for that sport's family; then `stride analyze`"]
							} else {
								["  no family on the set has a threshold today beside one it refused, so nothing here shows the set fits one sport better than another; THRESHOLDS above names why each threshold is absent"]
							},
						])
				Str.join_with(
					List.join([
						head,
						[
							"",
							"── details ───────────────────────────────────",
							"",
							if (p.activities == 0) "  activities: 0 (${Report.no_activities_text})" else "  activities: ${(p.activities).to_str()}",
							"    with heart rate: ${(p.with_hr).to_str()}",
							"    with power from a power meter: ${(p.with_power).to_str()}",
							"    ${Sports.estimated_power_only}: ${(p.with_estimated_power).to_str()}",
							"    with streams: ${(p.with_streams).to_str()}",
							"    with Strava's indoor flag: ${(p.strava_fields.trainer).to_str()} · power-meter flag: ${(p.strava_fields.device_watts).to_str()} · workout type: ${(p.strava_fields.workout_type).to_str()}${if (p.strava_connected) " — `stride sync --all` re-lists every activity, filling each where Strava sends it" else ""}",
							"    streams with the moving flag: ${(p.strava_fields.moving).to_str()} · grade: ${(p.strava_fields.grade_smooth).to_str()} · cadence: ${(p.strava_fields.cadence).to_str()} — streams fetched from now on carry them",
							"    rated (session-RPE): ${(p.rated).to_str()}",
							"",
							"  load scored from:",
						],
						model_lines,
						[
							"",
							"  confidence (how measured each load is):",
							"    high (power, or pace on a run, a row or a swim, with a proved threshold): ${(conf.hi).to_str()}",
							"    medium (HR / RPE, or power or pace without a proved threshold): ${(conf.med).to_str()}",
							"    low (relative effort, your median, scaled heart rate, pace on another sport): ${(conf.lo).to_str()}",
							"    none (unscored): ${(conf.non).to_str()}",
							"",
						],
						RenderDoctor.coverage_lines(p.coverage),
						[""],
						RenderDoctor.rung_lines(p.rung_ratios),
						[
							"",
							"  hr-less endurance sessions in a row: ${(p.hr_missing_streak).to_str()}",
							"  rides on estimated power (30d): ${(p.estimated_power_count_30d).to_str()}",
							"  implausible heart-rate and power samples dropped (30d): ${Render.fmt1(p.junk_filtered_pct_30d)}% overall · worst session ${Render.fmt1(p.junk_worst_session_pct_30d)}%",
							"  zero load (no usable data): ${(cov.zero_load).to_str()}",
							"  not yet analyzed: ${(p.unanalyzed).to_str()}",
							"  fitness start: ${RenderFitness.start_line(p.fitness_start)}",
							# Beside "not yet analyzed", not replacing it: one is what has
							# never been scored, the other is what `analyze` would rescore.
							# They are equal in the ordinary case and diverge exactly when it
							# matters — a changed FTP or a bumped metrics_rev leaves the first
							# at 0 while the second is the whole history.
							if p.awaiting_metrics_known {
								"  would be recomputed by analyze: ${(p.awaiting_metrics).to_str()}"
							} else {
								"  would be recomputed by analyze: unknown — ${p.config_error}"
							},
						],
						if (p.strava_connected or p.pending_streams + p.pending_routes + p.pending_laps == 0) [
							if (p.pending_streams > 0) "  streams still pending: ${(p.pending_streams).to_str()} — `stride sync` fetches them" else "  streams still pending: 0",
							if (p.pending_routes > 0) "  GPS routes still pending: ${(p.pending_routes).to_str()} — `stride sync` fetches them after the streams and descriptions" else "  GPS routes still pending: 0",
							if (p.pending_laps > 0) "  swims' laps still pending: ${(p.pending_laps).to_str()} — `stride sync` fetches them after the routes" else "  swims' laps still pending: 0",
						] else [
							"  streams, GPS routes and swims' laps: ${Health.export_summary}",
						],
						# fault counts, printed only when non-zero: a zero here is the healthy case
						# and a row of zeros on every run trains the eye to skip it
						undateable,
						unrankable,
						capped_line,
						capped_routes_line,
						capped_laps_line,
						no_css_line,
						no_threshold_line,
						[
							"  config: hr zones ${if (p.zones_set) "set" else "incomplete"}, ${(p.sport_zone_overrides).to_str()} per-sport zone key(s) set · ${(p.ftp_derived_sports).to_str()} sport(s) have a derived FTP (FTP is never configured — see summary)",
						],
						RenderDoctor.ride_lines(
							p.ride_cp.sessions,
							if (p.ftp_setting.set_by == "none") "  ride FTP: none today" else "  ride FTP: ${RenderFitness.ftp_setting_line(p.ftp_setting)}",
							if (p.ride_cp.known)
								"  ride critical power: ${Render.fmt0(p.ride_cp.cp)} W · W′ ${Render.fmt1(p.ride_cp.w_prime / 1000.0)} kJ, from ${(p.ride_cp.fit_qualified_points).to_str()} of the 5-, 10- and 20-minute bests of the last ${(p.ride_cp.window_days).to_str()} days"
							else
								"  ride critical power: none, because ${p.ride_cp.fit_reason}",
						),
						global_zone_lines,
						[
							"  time: ${p.time}",
							"  units: ${RenderDoctor.units_doctor_line(p.units, p.units_source, p.units_default_reason_code, p.units_unread_config)}",
							"  forecast check: ${RenderPlan.check_line(p.forecast_check)}",
							"  weather: ${RenderWeather.weather_doctor_line(p.weather, wx_local)}",
							"  database: ${p.database_path} (home from ${p.home_variable})",
						],
						if (Str.is_empty(p.other_database_path)) [] else ["  another database: ${p.other_database_path}, under the folder HOME names; this command does not read it"],
						hint,
						missing_sets_hint,
						unread_hint,
					]),
					"\n",
				)
			},
		)
	}
	# the window's self-published bus capabilities, relayed. The window
	# rewrites viz_capabilities/viz_views/viz_fields at every launch, so what
	# this serves is a claim by the BINARY that last ran — never a doc's copy.
	# Absent or empty tables mean the window has never run against this
	# database, which is an answer with a code, not a crash.
	viz_caps! : {} => Try({}, _)
	viz_caps! = |{}| {
		path = Db.open_db!({})?
		home = Db.home!({})?
		scalars = Sql.query!({
			path: Path.utf8(path),
			# COALESCE to 0/'' so a publish with missing scalars decodes and
			# lands in the same refusal as a missing table, instead of a decode
			# error. That covers the scalars-absent torn shape only: the window
			# writes the whole publish in one transaction, so the other shapes
			# last at most until its next launch republishes. coach_panel reads
			# 'unpublished' from a window built before it published one, so a
			# reader never takes that window's silence for the flag off.
			query: "SELECT CAST(COALESCE((SELECT CAST(value AS INTEGER) FROM viz_capabilities WHERE key = 'protocol'), 0) AS INTEGER) AS protocol, CAST(COALESCE((SELECT CAST(value AS INTEGER) FROM viz_capabilities WHERE key = 'staleness_seconds'), 0) AS INTEGER) AS staleness, CAST(COALESCE((SELECT CAST(value AS INTEGER) FROM viz_capabilities WHERE key = 'focus_staleness_seconds'), 0) AS INTEGER) AS fstale, CAST(COALESCE((SELECT value FROM viz_capabilities WHERE key = 'published_at'), '') AS TEXT) AS published, CAST(COALESCE((SELECT value FROM viz_capabilities WHERE key = 'coach_panel'), 'unpublished') AS TEXT) AS coach",
			bindings: [],
			row: |cols| |stmt| {
				protocol = Sql.i64("protocol")(cols)(stmt)?
				staleness = Sql.i64("staleness")(cols)(stmt)?
				fstale = Sql.i64("fstale")(cols)(stmt)?
				published = Sql.str("published")(cols)(stmt)?
				coach = Sql.str("coach")(cols)(stmt)?
				Ok({ protocol, staleness, fstale, published, coach })
			},
		})
		s = match scalars {
			Err(_) => { protocol: 0, staleness: 0, fstale: 0, published: "", coach: "unpublished" }
			Ok(s0) => s0
		}
		if (s.protocol == 0)
			Output.err_out!("no_viz_capabilities", "the window has not published capabilities to ${path} (home from ${home.variable}) — launch the Stride app once, then ask again; if it is open, it reads another database")
		else {
			views = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT id, CAST(name AS TEXT) AS name FROM viz_views ORDER BY id",
				bindings: [],
				rows: |cols| |stmt| {
					id = Sql.i64("id")(cols)(stmt)?
					name = Sql.str("name")(cols)(stmt)?
					Ok({ id, name })
				},
			})?
			fields = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(field AS TEXT) AS name, CAST(kind AS TEXT) AS kind, CAST(accepts AS TEXT) AS accepts FROM viz_fields ORDER BY field",
				bindings: [],
				rows: |cols| |stmt| {
					name = Sql.str("name")(cols)(stmt)?
					kind = Sql.str("kind")(cols)(stmt)?
					accepts = Sql.str("accepts")(cols)(stmt)?
					Ok({ name, kind, accepts })
				},
			})?
			# a failed save of the window's layout (core Bus.state_error_key), in
			# viz_state beside the layout it did not keep; a window that never
			# saved one, or a table that is not there, has none on record
			save_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: Bus.state_error_read_sql,
				bindings: [],
				rows: |cols| |stmt| {
					se = Sql.str("se")(cols)(stmt)?
					sa = Sql.str("sa")(cols)(stmt)?
					Ok({ se, sa })
				},
			})
			save_err = match save_rows {
				Ok(rows) => List.first(rows) ?? { se: "", sa: "" }
				Err(_) => { se: "", sa: "" }
			}
			# the focus row, judged for the reader: `present` says a row exists,
			# `live` that it is younger than the window's published focus
			# staleness. A window closed by the OS button or crashed leaves its
			# last row behind, and `live` is what separates that history from
			# what the athlete sees; the ESC path deletes the row, so absent is
			# the cleaner "nobody is looking". Three reads, because the CLI and
			# the window are separate binaries and rebuild separately: the
			# columns every window ever wrote come first and decide `present`,
			# and the id columns come second and may fail against a table a
			# window from before them created - that reports the row with ids
			# -1, never as absent, and the identity columns come third by the
			# same rule. A corrupt timestamp reports present with
			# live false and age -1: the age is COALESCEd, the row still reads.
			focus_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT view AS v, range AS rg, CAST(COALESCE(cursor_day, '') AS TEXT) AS cd, CAST(COALESCE(trace_day, '') AS TEXT) AS td, CAST(COALESCE(ghost_day, '') AS TEXT) AS gd, CAST(updated_at AS TEXT) AS ua, CAST(COALESCE(strftime('%s', 'now') - strftime('%s', updated_at), -1) AS INTEGER) AS age FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: |cols| |stmt| {
					view = Sql.i64("v")(cols)(stmt)?
					range = Sql.i64("rg")(cols)(stmt)?
					cd = Sql.str("cd")(cols)(stmt)?
					td = Sql.str("td")(cols)(stmt)?
					gd = Sql.str("gd")(cols)(stmt)?
					ua = Sql.str("ua")(cols)(stmt)?
					age = Sql.i64("age")(cols)(stmt)?
					Ok({ view, range, cd, td, gd, ua, age })
				},
			})
			id_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(trace_id, -1) AS INTEGER) AS ti, CAST(COALESCE(ghost_id, -1) AS INTEGER) AS gi FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: |cols| |stmt| {
					ti = Sql.i64("ti")(cols)(stmt)?
					gi = Sql.i64("gi")(cols)(stmt)?
					Ok({ ti, gi })
				},
			})
			ids = match id_rows {
				Err(_) => { ti: -1, gi: -1 }
				Ok(rows) => match List.first(rows) {
					Err(_) => { ti: -1, gi: -1 }
					Ok(r) => r
				}
			}
			# a third read for what the athlete looks at beyond the session: the
			# table's open panel day, the trace's sport filter, the career
			# family; a table from before these columns reports them empty
			ext_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(detail_day, '') AS TEXT) AS fdd, CAST(COALESCE(sport, '') AS TEXT) AS fsp, CAST(COALESCE(family, '') AS TEXT) AS ffm FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: |cols| |stmt| {
					fdd = Sql.str("fdd")(cols)(stmt)?
					fsp = Sql.str("fsp")(cols)(stmt)?
					ffm = Sql.str("ffm")(cols)(stmt)?
					Ok({ fdd, fsp, ffm })
				},
			})
			ext = match ext_rows {
				Err(_) => { fdd: "", fsp: "", ffm: "" }
				Ok(rows) => match List.first(rows) {
					Err(_) => { fdd: "", fsp: "", ffm: "" }
					Ok(r) => r
				}
			}
			# its own read, so a table from before curve_family still reports the
			# three above: the power view's curve family, empty when absent
			cf_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(curve_family, '') AS TEXT) AS fcf FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.str("fcf"),
			})
			curve_family = match cf_rows {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# the session the map's card is up for, -1 when none is or the
			# window never reported one (its own read for the same reason)
			mi_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT COALESCE(map_id, -1) AS fmi FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.i64("fmi"),
			})
			map_id = match mi_rows {
				Ok(rows) => List.first(rows) ?? -1
				Err(_) => -1
			}
			# what the plan view's weather column says for today, "" when the
			# plan view is not shown or the window never reported one (its own
			# read for the same reason)
			wx_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(weather, '') AS TEXT) AS fwx FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.str("fwx"),
			})
			weather = match wx_rows {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# the trace's layers the athlete has on, in core.Bus.layers_text's
			# words; empty when the window has not reported them (its own read
			# for the same reason)
			ly_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(layers, '') AS TEXT) AS fly FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.str("fly"),
			})
			layers = match ly_rows {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# the side with the keyboard while the coach panel is open, in a
			# directive's pane words; empty while it is closed or the window
			# has not reported it (its own read for the same reason)
			pn_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(pane, '') AS TEXT) AS fpn FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.str("fpn"),
			})
			pane = match pn_rows {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# the week picked on the weeks tab, by its Monday; empty while
			# another view shows, no week is picked, or the window has not
			# reported it (its own read for the same reason)
			wk_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(week, '') AS TEXT) AS fwk FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.str("fwk"),
			})
			week = match wk_rows {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# the settings view's selected setting, its value and what became of
			# its last write; empty while another view shows or the window has
			# not reported it (its own read for the same reason)
			sg_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(setting, '') AS TEXT) AS fsg FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: Sql.str("fsg"),
			})
			setting = match sg_rows {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# the place the map is open on and every place its routes gather
			# in, each as the map's row writes it; empty while no map mode
			# shows two places or the window has not reported them (its own
			# read for the same reason). The places travel one to a line.
			pl_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(place, '') AS TEXT) AS fpl, CAST(COALESCE(places, '') AS TEXT) AS fps FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: |cols| |stmt| {
					fpl = Sql.str("fpl")(cols)(stmt)?
					fps = Sql.str("fps")(cols)(stmt)?
					Ok({ fpl, fps })
				},
			})
			pl = match pl_rows {
				Ok(rows) => List.first(rows) ?? { fpl: "", fps: "" }
				Err(_) => { fpl: "", fps: "" }
			}
			place = pl.fpl
			places = if (pl.fps == "") [] else Str.split_on(pl.fps, "\n")
			# the lift open on the lifts tab, as the athlete logged it; empty while
			# another view shows or the window has not reported one (its own read
			# for the same reason)
			lift = match Sql.query_many!({ path: Path.utf8(path), query: "SELECT CAST(COALESCE(lift, '') AS TEXT) AS flf FROM viz_focus WHERE id = 1", bindings: [], rows: Sql.str("flf") }) {
				Ok(rows) => List.first(rows) ?? ""
				Err(_) => ""
			}
			# what the lift's stage shows: the exercise the body does, the mistake
			# and its form in view, the muscle picked, or why no movement shows;
			# empty while another view shows or the window reported none (its own
			# read for the same reason)
			no_demo = { exercise: "", mistake: "", form: "", muscle: "", why: "" }
			demo = match Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(demo, '') AS TEXT) AS fde, CAST(COALESCE(demo_mistake, '') AS TEXT) AS fdm, CAST(COALESCE(demo_form, '') AS TEXT) AS fdf, CAST(COALESCE(demo_muscle, '') AS TEXT) AS fdu, CAST(COALESCE(demo_why, '') AS TEXT) AS fdw FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: |cols| |stmt| {
					exercise = Sql.str("fde")(cols)(stmt)?
					mistake = Sql.str("fdm")(cols)(stmt)?
					form = Sql.str("fdf")(cols)(stmt)?
					muscle = Sql.str("fdu")(cols)(stmt)?
					why = Sql.str("fdw")(cols)(stmt)?
					Ok({ exercise, mistake, form, muscle, why })
				},
			}) {
				Ok(rows) => List.first(rows) ?? no_demo
				Err(_) => no_demo
			}
			# the window's own sync (its own read for the same reason): what the
			# window says its run is doing, one of core.Bus.sync_states, and the
			# new activities its last finished run brought, served only from a
			# live row: a window killed mid-run leaves running behind, and a row
			# past the focus staleness is no window at all, so its state is "none"
			# as when no window reported one. The last sync is the engine's own
			# record, read from config, so it answers whether a window is open or not
			sy_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(sync_state, '') AS TEXT) AS fss, CAST(COALESCE(sync_new, 0) AS INTEGER) AS fsn FROM viz_focus WHERE id = 1",
				bindings: [],
				rows: |cols| |stmt| {
					fss = Sql.str("fss")(cols)(stmt)?
					fsn = Sql.i64("fsn")(cols)(stmt)?
					Ok({ fss, fsn })
				},
			})
			sy = match sy_rows {
				Ok(rows) => List.first(rows) ?? { fss: "", fsn: 0 }
				Err(_) => { fss: "", fsn: 0 }
			}
			last_sync = Db.last_sync_iso!(path)?
			sync_of = |live, st, n| if (live and st != "") { state: st, new: n, last_sync } else { state: "none", new: 0, last_sync }
			# the window's last failed focus write, from its own table (the
			# write that failed may be the focus row's), served only while it
			# is current: recorded at or after the row's last write, or with
			# no row. A write that landed since, no record, and a database
			# whose window predates the table all read as none, flagged by
			# write_error_known rather than told apart by an empty string
			we_rows = Sql.query_many!({
				path: Path.utf8(path),
				query: Bus.focus_error_read_sql,
				bindings: [],
				rows: |cols| |stmt| {
					message = Sql.str("we")(cols)(stmt)?
					stamp = Sql.str("wa")(cols)(stmt)?
					current = Sql.i64("wc")(cols)(stmt)?
					Ok({ message, stamp, current })
				},
			})
			no_write_error = { write_error_known: Bool.False, write_error: "", write_error_at: "" }
			we = match we_rows {
				Ok(rows) => match List.first(rows) {
					Ok(r) => if (r.current == 1) { write_error_known: Bool.True, write_error: r.message, write_error_at: r.stamp } else no_write_error
					Err(_) => no_write_error
				}
				Err(_) => no_write_error
			}
			absent = { present: Bool.False, live: Bool.False, age_seconds: -1, updated_at: "", view: -1, view_name: "", range: -1, cursor_day: "", trace_day: "", trace_id: -1, ghost_day: "", ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", map_id: -1, weather: "", layers: "", pane: "", week: "", setting: "", place: "", places: [], lift: "", demo: no_demo, sync: sync_of(Bool.False, "", 0), write_error_known: we.write_error_known, write_error: we.write_error, write_error_at: we.write_error_at }
			focus = match focus_rows {
				Err(_) => absent
				Ok(rows) => match List.first(rows) {
					Err(_) => absent
					Ok(r) => { present: Bool.True, live: r.age >= 0 and r.age <= s.fstale, age_seconds: r.age, updated_at: r.ua, view: r.view, view_name: RenderDoctor.viz_view_name(views, r.view), range: r.range, cursor_day: r.cd, trace_day: r.td, trace_id: ids.ti, ghost_day: r.gd, ghost_id: ids.gi, detail_day: ext.fdd, sport: ext.fsp, family: ext.ffm, curve_family, map_id, weather, layers, pane, week, setting, place, places, lift, demo, sync: sync_of(r.age >= 0 and r.age <= s.fstale, sy.fss, sy.fsn), write_error_known: we.write_error_known, write_error: we.write_error, write_error_at: we.write_error_at }
				}
			}
			# the last ten directives, newest first, each with its status and
			# error, so an agent reads an outcome from the command that
			# published the vocabulary rather than by parsing the table. Two
			# reads for the reason focus has three: the id columns arrived after
			# the table, and a table an older window created lacks them, so
			# those rows report ids -1 rather than the history going absent.
			# Fields decode one by one, as the tick's do: a row an agent wrote
			# with text in an integer column keeps its id and every readable
			# field, so one hostile row cannot erase the nine around it. -1
			# in an id therefore means unset, unreadable, or written before
			# the column existed; the status and error say which matters.
			# No table at all is an empty history, as is a table with no rows.
			h_int = |r, fallback| match r {
				Ok(x) => x
				Err(_) => fallback
			}
			h_str = |r| match r {
				Ok(x) => x
				Err(_) => ""
			}
			hist_rows! = |q|
				Sql.query_many!({
					path: Path.utf8(path),
					query: q,
					bindings: [],
					rows: |cols| |stmt| {
						id = Sql.i64("id")(cols)(stmt)?
						created_at = h_str(Sql.str("hca")(cols)(stmt))
						status = h_str(Sql.str("hst")(cols)(stmt))
						error = h_str(Sql.str("her")(cols)(stmt))
						applied_at = h_str(Sql.str("haa")(cols)(stmt))
						view = h_int(Sql.i64("hv")(cols)(stmt), -1)
						range = h_int(Sql.i64("hrg")(cols)(stmt), -1)
						cursor_day = h_str(Sql.str("hcd")(cols)(stmt))
						trace_day = h_str(Sql.str("htd")(cols)(stmt))
						ghost_day = h_str(Sql.str("hgd")(cols)(stmt))
						trace_id = h_int(Sql.i64("hti")(cols)(stmt), -1)
						ghost_id = h_int(Sql.i64("hgi")(cols)(stmt), -1)
						capture = h_str(Sql.str("hcp")(cols)(stmt))
						result = h_str(Sql.str("hrs")(cols)(stmt))
						Ok({ id, created_at, status, error, applied_at, view, view_name: RenderDoctor.viz_view_name(views, view), range, cursor_day, trace_day, trace_id, ghost_day, ghost_id, capture, result })
					},
				})
			history = match hist_rows!("SELECT id, CAST(created_at AS TEXT) AS hca, CAST(status AS TEXT) AS hst, CAST(COALESCE(error, '') AS TEXT) AS her, CAST(COALESCE(applied_at, '') AS TEXT) AS haa, COALESCE(view, -1) AS hv, COALESCE(range, -1) AS hrg, CAST(COALESCE(cursor_day, '') AS TEXT) AS hcd, CAST(COALESCE(trace_day, '') AS TEXT) AS htd, CAST(COALESCE(ghost_day, '') AS TEXT) AS hgd, COALESCE(trace_id, -1) AS hti, COALESCE(ghost_id, -1) AS hgi, CAST(COALESCE(capture, '') AS TEXT) AS hcp, CAST(COALESCE(result, '') AS TEXT) AS hrs FROM viz_directives ORDER BY id DESC LIMIT 10") {
				Ok(rows) => rows
				# a bus from a window before the capture columns keeps its ids: the
				# headless read never migrates, so a table between two builds is read
				# with the columns it has, each set on its own
				Err(_) => match hist_rows!("SELECT id, CAST(created_at AS TEXT) AS hca, CAST(status AS TEXT) AS hst, CAST(COALESCE(error, '') AS TEXT) AS her, CAST(COALESCE(applied_at, '') AS TEXT) AS haa, COALESCE(view, -1) AS hv, COALESCE(range, -1) AS hrg, CAST(COALESCE(cursor_day, '') AS TEXT) AS hcd, CAST(COALESCE(trace_day, '') AS TEXT) AS htd, CAST(COALESCE(ghost_day, '') AS TEXT) AS hgd, COALESCE(trace_id, -1) AS hti, COALESCE(ghost_id, -1) AS hgi, CAST('' AS TEXT) AS hcp, CAST('' AS TEXT) AS hrs FROM viz_directives ORDER BY id DESC LIMIT 10") {
					Ok(rows) => rows
					Err(_) => match hist_rows!("SELECT id, CAST(created_at AS TEXT) AS hca, CAST(status AS TEXT) AS hst, CAST(COALESCE(error, '') AS TEXT) AS her, CAST(COALESCE(applied_at, '') AS TEXT) AS haa, COALESCE(view, -1) AS hv, COALESCE(range, -1) AS hrg, CAST(COALESCE(cursor_day, '') AS TEXT) AS hcd, CAST(COALESCE(trace_day, '') AS TEXT) AS htd, CAST(COALESCE(ghost_day, '') AS TEXT) AS hgd, -1 AS hti, -1 AS hgi, CAST('' AS TEXT) AS hcp, CAST('' AS TEXT) AS hrs FROM viz_directives ORDER BY id DESC LIMIT 10") {
						Ok(rows) => rows
						Err(_) => []
					}
				}
			}
			# the captures among the directives, newest first and capped at ten
			# on their own, so a busy bus does not push them out of history;
			# a table that predates the column has none
			captures = match hist_rows!("SELECT id, CAST(created_at AS TEXT) AS hca, CAST(status AS TEXT) AS hst, CAST(COALESCE(error, '') AS TEXT) AS her, CAST(COALESCE(applied_at, '') AS TEXT) AS haa, COALESCE(view, -1) AS hv, COALESCE(range, -1) AS hrg, CAST(COALESCE(cursor_day, '') AS TEXT) AS hcd, CAST(COALESCE(trace_day, '') AS TEXT) AS htd, CAST(COALESCE(ghost_day, '') AS TEXT) AS hgd, COALESCE(trace_id, -1) AS hti, COALESCE(ghost_id, -1) AS hgi, CAST(COALESCE(capture, '') AS TEXT) AS hcp, CAST(COALESCE(result, '') AS TEXT) AS hrs FROM viz_directives WHERE capture IS NOT NULL AND capture <> '' ORDER BY id DESC LIMIT 10") {
				Ok(rows) => rows
				Err(_) => []
			}
			if (Output.json_mode!({}))
				Output.emit_ok!({ protocol: s.protocol, published_at: s.published, staleness_seconds: s.staleness, focus_staleness_seconds: s.fstale, coach_panel: s.coach, coach_panel_error_known: save_err.se != "", coach_panel_error: save_err.se, coach_panel_error_at: save_err.sa, focus, views, fields, history, captures, database_path: path, home_variable: home.variable })
			else {
				Stdout.line!(RenderDoctor.viz_head({ protocol: s.protocol, published: s.published, staleness: s.staleness, fstale: s.fstale }))?
				Stdout.line!("database: ${path} (home from ${home.variable})")?
				Stdout.line!(RenderDoctor.viz_focus_line({ present: focus.present, live: focus.live, view: focus.view, view_name: focus.view_name, trace_day: focus.trace_day, trace_id: focus.trace_id, age_seconds: focus.age_seconds }))?
				Stdout.line!(RenderDoctor.viz_sync_line(focus.sync))?
				if focus.write_error_known {
					Stdout.line!(RenderDoctor.viz_write_error_line({ error: focus.write_error, at: focus.write_error_at }))?
				}
				Stdout.line!(
					Render.render_table(
						["view", "name"],
						List.map(views, |v| [(v.id).to_str(), v.name]),
					),
				)?
				Stdout.line!(
					Render.render_table(
						["field", "kind", "accepts"],
						List.map(fields, |f| [f.name, f.kind, f.accepts]),
					),
				)?
				Stdout.line!(
					Render.render_table(
						["request", "written", "status", "error"],
						List.map(history, |h| [(h.id).to_str(), h.created_at, h.status, h.error]),
					),
				)?
				Ok({})
			}
		}
	}

	# One poll-and-mark cycle of the window's directive lifecycle, without a
	# window. The statements are core.Bus's - the same list the window runs
	# every second - bound here to basic-cli's Sqlite, so the lifecycle the
	# e2e suite cannot reach through a GUI is reachable through this. The
	# cycle is exactly the window's: migrate if the sentinel says so, sweep
	# stale rows, take the newest fresh row as the winner, close older rows
	# as superseded, then write the winner's outcome - or, with ack false,
	# leave it pending as a window crashed between apply and report would.
	# No field is validated: that judgement needs the window's model, and it
	# is pinned by the window's own expects. Every field here is honoured.
	#
	# Where this differs from the window, on purpose: the window discards
	# every write's result, because it polls again a second later and a
	# transient miss heals itself unseen. This is one shot whose payload
	# says `acked`, so a sweep, supersede or mark that does not land, and a
	# pending read that cannot answer, fail the command through the
	# envelope boundary rather than report a cycle that did not happen. The
	# migration's statements alone keep the discard: an ALTER on a column
	# that already exists fails by design. A row the decoder cannot read
	# field by field is tolerated field by field, as the window tolerates
	# it, so one hostile row cannot wedge the lifecycle for the tick while
	# the window consumes it.
	viz_tick! : { ack : Bool } => Try({}, _)
	viz_tick! = |t| {
		path = Db.open_db!({})?
		exec! = |q, bindings| Sql.execute!({ path: Path.utf8(path), query: q, bindings })
		migrate_bus!(path)
		pending_rows = Sql.query_many!({ path: Path.utf8(path), query: Bus.has_pending_sql, bindings: [], rows: Sql.i64("e") })?
		pending = match List.first(pending_rows) {
			Ok(e) => e == 1
			Err(_) => Bool.False
		}
		none = { found: Bool.False, acked: Bool.False, id: -1, status: "none", view: -1, range: -1, cursor_day: "", trace_day: "", trace_id: -1, ghost_day: "", ghost_id: -1, capture: "", family: "", layers: "", error: "" }
		or_int = |r, fallback| match r {
			Ok(x) => x
			Err(_) => fallback
		}
		or_str = |r| match r {
			Ok(x) => x
			Err(_) => ""
		}
		out =
			if (!pending) none
			else {
				exec!(Bus.stale_sweep_sql, [])?
				winners = Sql.query_many!({
					path: Path.utf8(path),
					query: Bus.winner_sql,
					bindings: [],
					rows: |cols| |stmt| {
						id = Sql.i64("id")(cols)(stmt)?
						v = or_int(Sql.i64("v")(cols)(stmt), -1)
						rg = or_int(Sql.i64("rg")(cols)(stmt), -1)
						cd = or_str(Sql.str("cd")(cols)(stmt))
						td = or_str(Sql.str("td")(cols)(stmt))
						gd = or_str(Sql.str("gd")(cols)(stmt))
						ti = or_int(Sql.i64("ti")(cols)(stmt), -1)
						gi = or_int(Sql.i64("gi")(cols)(stmt), -1)
						cap = or_str(Sql.str("cp")(cols)(stmt))
						fam = or_str(Sql.str("fm")(cols)(stmt))
						sh = or_int(Sql.i64("sh")(cols)(stmt), -1)
						ly = or_str(Sql.str("ly")(cols)(stmt))
						pn = or_str(Sql.str("pn")(cols)(stmt))
						Ok({ id, v, rg, cd, td, gd, ti, gi, cp: cap, fm: fam, sh, pane: pn, ly })
					},
				})?
				match List.first(winners) {
					Err(_) => none
					Ok(w) => {
						exec!(Bus.supersede_sql, [{ name: ":id", value: Integer(w.id) }])?
						# a capture needs a frame to capture, which the headless
						# tick has not: a misspelt value is refused with the
						# vocabulary, a valid one by name, and the mark records
						# it as the window would a refused field
						cap_only =
							if (w.cp == "") ""
							else {
								vocab = Bus.capture_refusal(w.cp)
								if (vocab != "") vocab else "capture ${w.cp} refused: the headless tick has no window to capture"
							}
						# a family, layers or pane outside the vocabulary is refused
						# by name, the window's rule; a valid one is model state the
						# tick has none of, and passes like a trace_day does
						fam_ref = Bus.family_refusal(w.fm)
						short_ref = Bus.short_refusal(w.sh)
						layers_ref = Bus.layers_refusal(w.ly)
						pane_ref = Bus.pane_refusal(w.pane)
						cap_ref = Str.join_with(List.keep_if([cap_only, fam_ref, short_ref, layers_ref, pane_ref], |e| e != ""), "; ")
						# the mark returns the id it closed; no row back means
						# another executor closed the winner between this
						# cycle's select and its mark, and the cycle reports
						# that it lost the race rather than a write it never
						# made. A supersede matching nothing is ordinary - no
						# older row - and reports nothing.
						marked =
							if (t.ack)
								Sql.query_many!({ path: Path.utf8(path), query: Bus.mark_returning_sql, bindings: [{ name: ":st", value: String(Bus.mark_status(cap_ref)) }, { name: ":e", value: String(cap_ref) }, { name: ":r", value: String("") }, { name: ":id", value: Integer(w.id) }], rows: Sql.i64("id") })?
							else []
						status =
							if (!t.ack) "pending"
							else if (List.is_empty(marked)) "raced"
							else Bus.mark_status(cap_ref)
						{ found: Bool.True, acked: status == Bus.mark_status(cap_ref), id: w.id, status, view: w.v, range: w.rg, cursor_day: w.cd, trace_day: w.td, trace_id: w.ti, ghost_day: w.gd, ghost_id: w.gi, capture: w.cp, family: w.fm, layers: w.ly, error: cap_ref }
					}
				}
			}
		if (Output.json_mode!({}))
			Output.emit_ok!(out)
		else
			Stdout.line!(if (out.found) RenderDoctor.tick_line({ id: out.id, status: out.status, view: out.view, range: out.range, trace_day: out.trace_day, trace_id: out.trace_id, ghost_day: out.ghost_day, ghost_id: out.ghost_id }) else "tick: nothing pending")
	}

	# The bus migration both CLI writers run before touching viz_directives:
	# core.Bus's statement list, executed only when the sentinel says a column
	# or table is missing. An ALTER on a column that already exists fails by
	# design, so each statement's result is discarded.
	migrate_bus! : Str => {}
	migrate_bus! = |path| {
		present = match Sql.query_many!({ path: Path.utf8(path), query: Bus.sentinel_sql, bindings: [], rows: Sql.i64("c") }) {
			Ok(rows) => match List.first(rows) {
				Ok(c) => c
				Err(_) => 0
			}
			Err(_) => 0
		}
		if present != Bus.sentinel_present {
			List.for_each!(
				Bus.ddl,
				|q| {
					_ = Sql.execute!({ path: Path.utf8(path), query: q, bindings: [] })
				},
			)
		}
	}

	# how long `viz show --wait` reads the row's status for: show_wait_polls
	# reads show_poll_ms apart, ten seconds, past the once-a-second poll of a
	# window without the coach panel open and a capture's frame
	show_poll_ms : U64
	show_poll_ms = 100

	show_wait_polls : I64
	show_wait_polls = 100

	show_wait_secs : I64
	show_wait_secs = (show_poll_ms.to_i64_wrap() * show_wait_polls) // 1000

	# `stride viz show`: one directive row, every value bound. Command.parse
	# checked each value against core.Bus's vocabularies; the view is checked
	# here against the views the window published, the list of what the binary
	# reading the bus can show, so a database no window has published to
	# refuses before anything is written. The bus is migrated as the tick
	# migrates it, so a row always finds its columns. With `wait` and a window
	# whose focus row is live, the row's status is read until the window closes
	# it or the wait runs out; with no live window the command answers at once,
	# since a directive waits for a window up to Bus.stale_secs on its own.
	viz_show! = |d, given| {
		path = Db.open_db!({})?
		home = Db.home!({})?
		views = match Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT id, CAST(name AS TEXT) AS name FROM viz_views ORDER BY id",
			bindings: [],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				name = Sql.str("name")(cols)(stmt)?
				Ok({ id, name })
			},
		}) {
			Ok(vs) => vs
			Err(_) => []
		}
		# a lift is judged against every lift on record by core.Bus.lift_named,
		# and written as the athlete logged it; a database with no sets table
		# yet holds no lift
		lifts = if (d.lift == "") [] else match Sql.query_many!({ path: Path.utf8(path), query: "SELECT DISTINCT CAST(exercise AS TEXT) AS lx FROM strength_sets ORDER BY lx", bindings: [], rows: Sql.str("lx") }) {
			Ok(ls) => ls
			Err(_) => []
		}
		lift_why = Bus.lift_refusal(lifts, d.lift)
		# every field the request gives must be one the running window
		# published: a window from before a field answers applied to it and
		# shows nothing. A database whose window published no field list is
		# not judged, and neither is one with no window running, whose list an
		# older window may have left
		published = match Sql.query_many!({ path: Path.utf8(path), query: "SELECT CAST(field AS TEXT) AS pf FROM viz_fields", bindings: [], rows: Sql.str("pf") }) {
			Ok(fs) => fs
			Err(_) => []
		}
		unknown = if (List.is_empty(published) or !(window_live!(path))) [] else List.keep_if(given, |f| !(List.contains(published, f)))
		lift = (Bus.lift_named(lifts, d.lift)) ?? d.lift
		if (List.is_empty(views))
			Output.err_out!("no_viz_capabilities", "the window has not published its views to ${path} (home from ${home.variable}) — launch the Stride app once, then ask again; nothing was written")
		else if (d.view >= 0 and !(List.any(views, |v| v.id == d.view)))
			Output.err_out!("bad_directive", "view ${d.view.to_str()} unknown: the window publishes ${Str.join_with(List.map(views, |v| "${v.id.to_str()} ${v.name}"), ", ")}; nothing was written")
		else if (!(List.is_empty(unknown)))
			Output.err_out!("bad_directive", "the running Stride window is older than ${Str.join_with(unknown, ", ")}: quit Stride and open it again, then ask again; nothing was written")
		else if (lift_why != "")
			Output.err_out!("bad_directive", "${lift_why}; nothing was written")
		else {
			migrate_bus!(path)
			ids = Sql.query_many!({
				path: Path.utf8(path),
				query: "INSERT INTO viz_directives (view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, family, layers, capture, pane, setting, place, map_id, lift, mistake, form, muscle, exercise) VALUES (NULLIF(:v, -1), NULLIF(:rg, -1), NULLIF(:cd, ''), NULLIF(:td, ''), NULLIF(:gd, ''), NULLIF(:ti, -1), NULLIF(:gi, -1), NULLIF(:fm, ''), NULLIF(:ly, ''), NULLIF(:cp, ''), NULLIF(:pn, ''), NULLIF(:sg, ''), NULLIF(:pl, -1), NULLIF(:mp, -1), NULLIF(:lf, ''), NULLIF(:mk, ''), NULLIF(:fo, ''), NULLIF(:mu, ''), NULLIF(:ex, '')) RETURNING id",
				bindings: [
					{ name: ":v", value: Integer(d.view) },
					{ name: ":rg", value: Integer(d.range) },
					{ name: ":cd", value: String(d.cursor_day) },
					{ name: ":td", value: String(d.trace_day) },
					{ name: ":gd", value: String(d.ghost_day) },
					{ name: ":ti", value: Integer(d.trace_id) },
					{ name: ":gi", value: Integer(d.ghost_id) },
					{ name: ":fm", value: String(d.family) },
					{ name: ":ly", value: String(d.layers) },
					{ name: ":cp", value: String(d.capture) },
					{ name: ":pn", value: String(d.pane) },
					{ name: ":sg", value: String(d.setting) },
					{ name: ":pl", value: Integer(d.place) },
					{ name: ":mp", value: Integer(d.map_id) },
					{ name: ":lf", value: String(lift) },
					{ name: ":mk", value: String(d.mistake) },
					{ name: ":fo", value: String(if (d.mistake != "" and d.form == "") "wrong" else d.form) },
					{ name: ":mu", value: String(d.muscle) },
					{ name: ":ex", value: String(d.exercise) },
				],
				rows: Sql.i64("id"),
			})?
			id = (List.first(ids))?
			live = window_live!(path)
			waited = d.wait and live
			closed = if (waited) await_close!(path, id, show_wait_polls)? else { st: "pending", er: "", rs: "" }
			out = { id, status: closed.st, error: closed.er, result: closed.rs, waited, wait_seconds: show_wait_secs, window_live: live, view: d.view, view_name: RenderDoctor.viz_view_name(views, d.view), range: d.range, cursor_day: d.cursor_day, trace_day: d.trace_day, ghost_day: d.ghost_day, trace_id: d.trace_id, ghost_id: d.ghost_id, family: d.family, layers: d.layers, capture: d.capture, pane: d.pane, setting: d.setting, place: d.place, map_id: d.map_id, lift, mistake: d.mistake, form: if (d.mistake != "" and d.form == "") "wrong" else d.form, muscle: d.muscle, exercise: d.exercise }
			if (Output.json_mode!({}))
				Output.emit_ok!(out)
			else
				Stdout.line!(RenderDoctor.show_line({ id, status: out.status, error: out.error, result: out.result, waited, live, wait_secs: show_wait_secs, stale_secs: Bus.stale_secs }))
		}
	}

	# whether a window is drawing now: its focus row is younger than the focus
	# staleness core.Bus states. No row, no table and an unreadable stamp are
	# no window.
	# ── `viz picks <file|->`: the coach's picks for an ask, stored in place of
	# the last set in the bus's coordination tables, so the window and the
	# coach read the same set. The JSON is `text_in`, a file the coach wrote or
	# stdin as Import.read_text! reads them, never a shell's words. With a
	# window running, the lifts tab is steered to the first pick; without
	# one, the set waits behind the lifts tab's suggested switch.
	viz_picks! : Str, Try(Str, [UnreadableInput]) => Try({}, _)
	viz_picks! = |src, text_in| {
		path = Db.open_db!({})?
		match text_in {
			Err(_) => Output.err_out!("unreadable_file", "couldn't read ${if (src == "-") "stdin" else src} as text — write the picks to a file and pass its path, or `-` to read them from stdin")
			Ok(text) =>
				match Picks.read(text) {
					Err(why) => Output.err_out!("bad_picks", "${why}; nothing was stored")
					Ok(g) => {
						migrate_bus!(path)
						asked_on = Dates.days_to_date_str(Db.today_days!(Db.resolve_time_mode!(path)))
						Sql.transaction!(Path.utf8(path), |run!| store_picks!(run!, g, asked_on))?
						live = window_live!(path)
						published = match Sql.query_many!({ path: Path.utf8(path), query: "SELECT CAST(field AS TEXT) AS pf FROM viz_fields", bindings: [], rows: Sql.str("pf") }) {
							Ok(fs) => fs
							Err(_) => []
						}
						knows = List.is_empty(published) or List.contains(published, "exercise")
						first = (List.first(g.picks)).map_ok(|p| p.id) ?? ""
						shown_code = if (first == "") "no_picks" else if (!live) "no_window" else if (!knows) "window_too_old" else "steered"
						directive_id =
							if shown_code == "steered" {
								ids = Sql.query_many!({
									path: Path.utf8(path),
									query: "INSERT INTO viz_directives (view, exercise) VALUES (9, :ex) RETURNING id",
									bindings: [{ name: ":ex", value: String(first) }],
									rows: Sql.i64("id"),
								})?
								(List.first(ids)) ?? -1.I64
							} else {
								-1.I64
							}
						out = { known: Bool.True, asked: g.asked, asked_on, left_out: g.left_out, picks: List.map_with_index(g.picks, |p, i| { ord: (i + 1).to_i64_wrap(), id: p.id, name: Picks.name_of(p.id), reason: p.reason }), shown_code, directive_id, window_live: live }
						Output.out!(out, |o| picks_screen(o))
					}
				}
		}
	}

	# `viz picks` alone: the last set stored, the same shape the store
	# answers with, `known` false when none was ever stored; no window is
	# needed
	viz_picks_read! : {} => Try({}, _)
	viz_picks_read! = |{}| {
		path = Db.open_db!({})?
		migrate_bus!(path)
		ask = Sql.query_many!({
			path: Path.utf8(path),
			query: Bus.picks_ask_sql,
			bindings: [],
			rows: |cols| |stmt| {
				a = Sql.str("ask_text")(cols)(stmt)?
				d = Sql.str("ask_day")(cols)(stmt)?
				l = Sql.str("ask_left")(cols)(stmt)?
				Ok({ a, d, l })
			},
		})?
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: Bus.picks_rows_sql,
			bindings: [],
			rows: |cols| |stmt| {
				x = Sql.str("pick_id")(cols)(stmt)?
				r = Sql.str("pick_reason")(cols)(stmt)?
				Ok({ x, r })
			},
		})?
		live = window_live!(path)
		out = match ask {
			[s, ..] => { known: Bool.True, asked: s.a, asked_on: s.d, left_out: s.l, picks: List.map_with_index(rows, |p, i| { ord: (i + 1).to_i64_wrap(), id: p.x, name: Picks.name_of(p.x), reason: p.r }), shown_code: "", directive_id: -1.I64, window_live: live }
			[] => { known: Bool.False, asked: "", asked_on: "", left_out: "", picks: [], shown_code: "", directive_id: -1.I64, window_live: live }
		}
		Output.out!(out, |o| if (o.known) picks_screen(o) else "no picks stored yet")
	}

	store_picks! = |run!, g, asked_on| {
		_ = run!("DELETE FROM viz_picks", [])?
		_ = run!("INSERT OR REPLACE INTO viz_ask (id, asked, asked_on, left_out) VALUES (1, :a, :d, :l)", [{ name: ":a", value: String(g.asked) }, { name: ":d", value: String(asked_on) }, { name: ":l", value: String(g.left_out) }])?
		store_rows!(run!, List.map_with_index(g.picks, |p, i| { p, ord: (i + 1).to_i64_wrap() }))
	}

	store_rows! = |run!, rows|
		match rows {
			[] => Ok({})
			[x, .. as rest] => {
				_ = run!("INSERT INTO viz_picks (ord, exercise, reason) VALUES (:o, :e, :r)", [{ name: ":o", value: Integer(x.ord) }, { name: ":e", value: String(x.p.id) }, { name: ":r", value: String(x.p.reason) }])?
				store_rows!(run!, rest)
			}
		}

	# what became of a stored set, for the terminal
	picks_screen = |o| {
		shown =
			if (o.shown_code == "") "the last set"
			else if (o.shown_code == "steered") "the lifts tab opens on the first"
			else if (o.shown_code == "no_window") "no window is running: the lifts tab shows them when it opens"
			else if (o.shown_code == "window_too_old") "the running Stride window is older than the picks: quit Stride and open it again to see them"
			else "no pick: the lifts tab shows what was left out"
		rows = List.map(o.picks, |p| "  ${p.ord.to_str()}. ${p.name}: ${p.reason}")
		Str.join_with(List.concat(["stored ${Render.count_noun((List.len(o.picks)).to_i64_wrap(), "pick", "picks")} for \"${o.asked}\" (${o.asked_on}); ${shown}"], List.concat(rows, if (o.left_out == "") [] else ["  left out: ${o.left_out}"])), "\n")
	}

	window_live! : Str => Bool
	window_live! = |path|
		match Sql.query_many!({ path: Path.utf8(path), query: "SELECT CAST(COALESCE(strftime('%s', 'now') - strftime('%s', updated_at), -1) AS INTEGER) AS age FROM viz_focus WHERE id = 1", bindings: [], rows: Sql.i64("age") }) {
			Ok([age]) => age >= 0 and age <= Bus.focus_stale_secs
			_ => Bool.False
		}

	# the directive's row until the window closes it or `left` reads have passed
	await_close! = |path, id, left| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(status AS TEXT) AS st, CAST(COALESCE(error, '') AS TEXT) AS er, CAST(COALESCE(result, '') AS TEXT) AS rs FROM viz_directives WHERE id = :id",
			bindings: [{ name: ":id", value: Integer(id) }],
			rows: |cols| |stmt| {
				st = Sql.str("st")(cols)(stmt)?
				er = Sql.str("er")(cols)(stmt)?
				rs = Sql.str("rs")(cols)(stmt)?
				Ok({ st, er, rs })
			},
		})?
		r = List.first(rows) ?? { st: "pending", er: "", rs: "" }
		if (r.st != "pending" or left <= 1) Ok(r)
		else {
			_ = Sleep.millis!(show_poll_ms)
			await_close!(path, id, left - 1)
		}
	}

	# The zones in force: the heart-rate zones every sport without zones of
	# its own is split by, and the 7 Coggan/Peloton power zones as watt ranges
	# from the cycling FTP, derived from recent ride power, not configured
	# (targets for a PZ ride). With no FTP the payload flags it and carries
	# why, with doctor's reason code for the ride family; only with neither
	# heart-rate zones nor an FTP, or with no activity on record and no FTP,
	# is there nothing to show, and the command refuses.
	pz! : {} => Try({}, _)
	pz! = |{}| {
		path = Db.open_db!({})?
		today = Db.today_days!(Db.resolve_time_mode!(path))
		# power zones derive from the cycling FTP (recent best 20-min ride power); no config
		ftp = Db.sport_ftp!(path, today, "Ride")?
		# which number the FTP is: a marked test in force at least as high as the
		# derivation (ADR 0020), a told effort, or the derivation, unjudged
		# where heart rate judged none of its bests
		test = Db.test_in_force_today!(path, today, "power", Sports.canonical("Ride"), "")?
		told = Db.told_filling!(path, today, "power", Sports.canonical("Ride"), "")?
		source = Told.source_beside(Thresholds.test_sets_threshold(test.value, ftp), told.value, told.unjudged)
		hr =
			match Analyze.load_zone_config!(path) {
				Ok(zb) => Ok({ set: Bool.True, z1_max: zb.z1_max, z2_max: zb.z2_max, z3_max: zb.z3_max, z4_max: zb.z4_max })
				Err(MissingConfig) => Ok({ set: Bool.False, z1_max: 0.0, z2_max: 0.0, z3_max: 0.0, z4_max: 0.0 })
				Err(e) => Err(e)
			}?
		ftp_known : Bool
		ftp_known = ftp > 0.0
		# why there is none, and what sets one, from Health's one source;
		# the reason code is the payload doctor and summary carry for it
		row = if (ftp_known) Ok({ reason: "", reason_code: "", next: "" }) else Report.threshold_row!(path, today, Metric, "Ride", "", "power").map_ok(|t| { reason: t.reason, reason_code: t.reason_code, next: t.next })
		r = row?
		said = "no cycling FTP yet, so no power zones — ${r.reason} (${r.reason_code}); ${r.next}. Sessions not yet analyzed count once `stride analyze` scores them."
		# with no activity on record there is nothing to set an FTP from, and the
		# refusal carries the first-run sentence, as every other empty report does
		nothing = !(ftp_known) and !(hr.set and Report.has_activities!(path)?)
		if nothing {
			# no_power_data when the rides carry no power to derive from, and
			# no_threshold when they do and the derivation still found none
			msg = Report.empty_line!(path, said)?
			if (r.reason_code == "no_power" or r.reason_code == "no_sessions") Output.err_out!("no_power_data", msg) else Output.err_out!("no_threshold", msg)
		} else {
			Output.out!(
				{
					ftp_w: ftp,
					ftp_known,
					source,
					test_kind: test.kind,
					test_date: test.date,
					zones: if (ftp_known) Intensity.power_zones(ftp) else [],
					power_reason_code: r.reason_code,
					power_reason: if (ftp_known) "" else "${r.reason} (${r.reason_code}); ${r.next}",
					hr_zones: hr,
				},
				RenderFitness.zones_screen,
			)
		}
	}
	# Time to exhaustion at a caller-named power, against the CP fit of ONE whole
	# sport family, the ride family when no sport is named. A family word (`row`)
	# and any member's Strava spelling (`VirtualRow`) both select the whole family
	# (Sports.family_head); a word outside every family selects the family stored
	# under it, matched without regard to case (family_as_stored!). NOT the same
	# fit power-curve publishes: power-curve widens a family WORD to its family but
	# filters a Strava spelling to that spelling alone, spans every power sport
	# when none is named, and includes today; this one always covers a whole
	# family and excludes its anchor date. Every refusal is explicit: no fit,
	# at-or-below CP, or a result outside the 2-20 minute band where the
	# 2-parameter model holds — that last still returns the number, LABELLED,
	# rather than hiding it or pretending it is trustworthy.
	tte! : Str, Str => Try({}, _)
	tte! = |watts_arg, sport|
		match Dates.arg_f64(Str.trim(watts_arg)) {
			Err(_) => Output.err_out!("bad_watts", "tte needs a power in watts — got '${watts_arg}'")
			Ok(w) =>
			# `w <= 0.0` is false for NaN, which would reach the payload and
			# break the envelope, so the test is a negated positive one:
			# !(w > 0.0) catches NaN, zero and negatives together, and the
			# ceiling catches +inf and typos.
				if !(w > 0.0) or w > 3000.0 {
					Output.err_out!("bad_watts", "power must be a positive number of watts under 3000 — got '${watts_arg}'")
				} else {
					path = Db.open_db!({})?
					today = Dates.days_to_date_str(Db.today_days!(Db.resolve_time_mode!(path)))
					resolved = family_as_stored!(path, if (Str.is_empty(Str.trim(sport))) Sports.canonical("Ride") else Sports.power_population(Str.trim(sport)))?
					family = resolved.family
					fit = Report.cp_fit_as_of!(path, family, today, 90.U64)?
					if fit.cp <= 0.0 and !(resolved.known) {
						Output.err_out!("no_cp_fit", Report.empty_line!(path, "no session on record belongs to a family named '${family}', so there is nothing to fit a CP model from; `stride stats` lists the sports on record")?)
					} else if fit.cp <= 0.0 {
						# The fit's own status names the cause (Curves.gated_fit):
						# too few bests, too few from a hard effort, or bests that
						# do not fall on one curve. One sentence for all three
						# sends a coach to prescribe a test the athlete has
						# already done, or to read easy rides as limits.
						Output.err_out!("no_cp_fit", "no CP model for the ${family} family: ${RenderFitness.fit_reason(fit.status, 90, "cp3-12", fit.over_dur_s, fit.over, Report.fit_zone_words!(path, family)?)}; `stride power-curve 90 ${family}` shows what is on record")
					} else {
						res = Curves.time_to_exhaustion({ cp: fit.cp, w_prime: fit.w_prime }, w)
						seconds = match res {
							Seconds(t) => t
							OutsideModel(t) => t
							BelowCp => 0.0
						}
						status = match res {
							Seconds(_) => "in_model"
							OutsideModel(_) => "outside_model"
							BelowCp => "below_cp"
						}
						known : Bool
						known = match res {
							BelowCp => False
							_ => True
						}
						# The longest effort at or above this power that the
						# family has ON RECORD in the same window the fit was
						# built from: the single cheapest fit-quality signal
						# available, and a measurement, not a verdict (ADR 0010).
						best = Curves.longest_at_or_above(List.map(fit.pts, |p| { dur_s: p.dur_s, value: p.watts }), w)
						dem_known : Bool
						dem_known = best.dur_s > 0.0
						contradicts : Bool
						contradicts = dem_known and known and best.dur_s > seconds
						Output.out!(
							{
								watts: w,
								seconds,
								known,
								status,
								cp: fit.cp,
								w_prime: fit.w_prime,
								fit_points: fit.points,
								fit_r2: fit.r2,
								window_days: 90,
								sport_family: fit.family,
								demonstrated_s: best.dur_s,
								demonstrated_w: best.value,
								demonstrated_known: dem_known,
								contradicts_model: contradicts,
							},
							RenderFitness.tte_screen,
						)
					}
				}
		}

	# Time to exhaustion at a caller-named pace, against the critical-speed fit of
	# ONE exact sport over the same speed ladder `pace-curve 90 <sport>` fits
	# (speed_ladder!), so the CS spent here is the CS that command prints. The
	# pace is read in the unit the caller wrote it in and turned into m/s, the
	# model's unit; `cs_pace_s` is CS as seconds per that same unit. The refusals
	# are the power form's: no fit, at-or-below CS, or a labelled result outside
	# the 2-20 minute band.
	tte_pace! : Str, Str => Try({}, _)
	tte_pace! = |pace_arg, sport_arg|
		match Targets.parse_pace(pace_arg) {
			Err(_) => Output.err_out!("bad_pace", "tte pace needs a pace written m:ss with a unit, one of /km, /mi, /100m or /500m (e.g. 4:10/km) — got '${pace_arg}'")
			Ok(target) => {
				sport = Str.trim(sport_arg)
				path = Db.open_db!({})?
				today_d = Db.today_days!(Db.resolve_time_mode!(path))
				ladder = speed_ladder!(path, today_d, sport, Db.pace_setting(sport, ""), 90)?
				sfit = speed_fit!(path, Dates.days_to_date_str(today_d - 90), sport, ladder, 90)?
				fit = sfit.fit
				if fit.cs <= 0.0 {
					Output.err_out!("no_cs_fit", Report.empty_line!(path, "no critical-speed model for ${sport}: ${sfit.reason}; `stride pace-curve 90 ${sport}` shows what is on record")?)
				} else {
					res = Curves.time_to_exhaustion_speed({ cs: fit.cs, d_prime: fit.d_prime }, target.speed)
					seconds = match res {
						Seconds(t) => t
						OutsideModel(t) => t
						BelowCs => 0.0
					}
					status = match res {
						Seconds(_) => "in_model"
						OutsideModel(_) => "outside_model"
						BelowCs => "below_cs"
					}
					known : Bool
					known = match res {
						BelowCs => False
						_ => True
					}
					best = Curves.longest_at_or_above(List.map(ladder, |p| { dur_s: (p.dur_s).to_f64(), value: p.speed }), target.speed)
					dem_known : Bool
					dem_known = best.dur_s > 0.0
					contradicts : Bool
					contradicts = dem_known and known and best.dur_s > seconds
					Output.out!(
						{
							pace_s: target.pace_s,
							pace_unit: target.unit,
							speed: target.speed,
							seconds,
							known,
							status,
							cs: fit.cs,
							d_prime: fit.d_prime,
							cs_pace_s: Targets.pace_s_per_unit(fit.cs, target.unit),
							fit_points: fit.points,
							fit_r2: fit.r2,
							window_days: 90,
							sport,
							demonstrated_s: best.dur_s,
							demonstrated_speed: best.value,
							demonstrated_known: dem_known,
							contradicts_model: contradicts,
						},
						RenderFitness.tte_pace_screen,
					)
				}
			}
		}

	# a filter narrowed to one setting (Sports.session_setting_sql): `view` on a
	# ladder view's `setting` column, `table` on the activities alias `a`;
	# unchanged for "" (every setting)
	at_setting = |f, setting|
		if Str.is_empty(setting) {
			f
		} else {
			bind = { name: ":set", value: String(setting) }
			{
				view: { frag: "${f.view.frag} AND a.setting = :set", binds: List.append(f.view.binds, bind) },
				table: { frag: "${f.table.frag} AND ${Sports.session_setting_sql("a")} = :set", binds: List.append(f.table.binds, bind) },
			}
		}

	# The power population a sport word names (Sports.power_population) as two
	# filters over the alias `a`: `view` for activity_power_ladder, whose
	# sport_family column is the population, and `table` for the activities
	# table, narrowed to a setting when one is named (at_setting). A family
	# word keeps its spellings (Report.sport_filter_sql) and leaves the rows on
	# the water out; the water's key, or the rowing family at the water
	# setting, selects them alone.
	power_filters = |sport, setting| {
		sf = Report.sport_filter_sql(sport)
		water = Sports.power_population(sport) == Sports.on_water_population or (Sports.family_head(sport) == "Rowing" and setting == "water")
		base =
			if Str.is_empty(sport) {
				{ view: sf, table: sf }
			} else if water {
				{
					view: { frag: " AND a.sport_family = :pop", binds: [{ name: ":pop", value: String(Sports.on_water_population) }] },
					table: { frag: " AND ${Sports.on_water_sql("a")}", binds: [] },
				}
			} else {
				{
					view: { frag: "${sf.frag} AND a.sport_family IS NOT :pop", binds: List.append(sf.binds, { name: ":pop", value: String(Sports.on_water_population) }) },
					table: { frag: "${sf.frag} AND NOT ${Sports.on_water_sql("a")}", binds: sf.binds },
				}
			}
		at_setting(base, if (water) "" else setting)
	}

	# The speed population a sport word and a setting name, as the same two
	# filters over `a`: the exact sport type (Report.sport_exact_sql), since
	# critical speed is fitted per sport, at one setting (at_setting). Every
	# block a speed curve shows reads through one of the two, so its bests,
	# threshold, efficiency and durability are one (sport, setting)'s.
	pace_filters = |sport, setting| {
		sx = Report.sport_exact_sql(sport)
		at_setting({ view: sx, table: sx }, setting)
	}

	# power-duration curve: the best mean-max power sustained for each ladder duration,
	# taken as the MAX across a window (per sport), plus a Critical Power / W' fit
	# (power_fit!). Reads the stored best_<dur>_w columns — no stream re-read. 0-power
	# durations (no ride long enough) are dropped, so the curve only shows real data.
	power_curve! : U64, Str, Str => Try({}, _)
	power_curve! = |days, word, given|
		match Sports.setting_named(word, given) {
			Err(_) => Output.err_out!("bad_setting", setting_refusal(word, given))
			Ok(setting) => power_curve_at!(days, word, setting)
		}

	# what a setting a sport lacks is told: the settings it has, or that it
	# has none
	setting_refusal : Str, Str -> Str
	setting_refusal = |sport, given| {
		listed = Sports.settings(sport)
		if (List.is_empty(listed)) "${sport} has no settings; name none" else "${sport} has no setting '${given}'; its settings are ${Str.join_with(listed, " and ")}"
	}

	# The curve of a sport at a setting, "" for every setting together: the
	# curve, its fit, its efficiency and durability, and the effort behind its
	# bests read at the setting, its FTP the sport's one (the rows on the
	# water's for the rowing family on the water), since power is the same
	# measure indoors and out.
	power_curve_at! : U64, Str, Str => Try({}, _)
	power_curve_at! = |days, word, setting| {
		path = Db.open_db!({})?
		today = Db.today_days!(Db.resolve_time_mode!(path))
		sport = if (Sports.family_head(word) == "Rowing" and setting == "water") Sports.on_water_population else word
		pf = power_filters(word, setting)
		sf = pf.table
		cutoff = Dates.days_to_date_str(today - (days).to_i64_wrap())
		r = Sql.query!({
			path: Path.utf8(path),
			query: \\-- the ladder unpivot (columns, family, 0-means-unrecorded) is the
				\\-- activity_power_ladder view's; this only re-pivots per window.
				\\-- MAX over the view's >0 rows equals MAX over raw columns, since a
				\\-- positive max ignores zeros and an all-zero window COALESCEs to 0.
				\\SELECT
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '5s' THEN a.watts END), 0) AS REAL) AS d5,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '15s' THEN a.watts END), 0) AS REAL) AS d15,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '30s' THEN a.watts END), 0) AS REAL) AS d30,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '1min' THEN a.watts END), 0) AS REAL) AS d60,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '5min' THEN a.watts END), 0) AS REAL) AS d300,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '10min' THEN a.watts END), 0) AS REAL) AS d600,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '15min' THEN a.watts END), 0) AS REAL) AS d900,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '20min' THEN a.watts END), 0) AS REAL) AS d1200,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '60min' THEN a.watts END), 0) AS REAL) AS d3600
				\\FROM activity_power_ladder a
				\\WHERE a.start_local >= :cutoff${pf.view.frag}
			,
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], pf.view.binds),
			row: |cols| |stmt| {
				d5 = Sql.f64("d5")(cols)(stmt)?
				d15 = Sql.f64("d15")(cols)(stmt)?
				d30 = Sql.f64("d30")(cols)(stmt)?
				d60 = Sql.f64("d60")(cols)(stmt)?
				d300 = Sql.f64("d300")(cols)(stmt)?
				d600 = Sql.f64("d600")(cols)(stmt)?
				d900 = Sql.f64("d900")(cols)(stmt)?
				d1200 = Sql.f64("d1200")(cols)(stmt)?
				d3600 = Sql.f64("d3600")(cols)(stmt)?
				Ok({ d5, d15, d30, d60, d300, d600, d900, d1200, d3600 })
			},
		})?
		raw : List({ dur_s : U64, watts : F64 })
		raw = [
			{ dur_s: 5, watts: r.d5 },
			{ dur_s: 15, watts: r.d15 },
			{ dur_s: 30, watts: r.d30 },
			{ dur_s: 60, watts: r.d60 },
			{ dur_s: 300, watts: r.d300 },
			{ dur_s: 600, watts: r.d600 },
			{ dur_s: 900, watts: r.d900 },
			{ dur_s: 1200, watts: r.d1200 },
			{ dur_s: 3600, watts: r.d3600 },
		]
		points = List.keep_if(raw, |p| p.watts > 0.0)
		cpfit = power_fit!(path, cutoff, pf)?
		cp_zones = if (cpfit.status == "no_hard_effort") Report.fit_zone_words!(path, sport)? else ""
		# a marked power test in force for the family (ADR 0020): the threshold a
		# curve can anchor on when its fit is unusable
		test = if (Str.is_empty(sport)) ({ value: 0.0, date: "none", kind: "none", activity_id: 0 }) else Db.test_in_force_today!(path, today, "power", Sports.canonical(sport), "")?
		test_known : Bool
		test_known = test.value > 0.0
		# the family's FTP today, the one stride scores with and `zones` reports:
		# the 60-day derivation raised to a test in force, in whole watts, and
		# which of the two set it, by the rule `zones` uses
		ftp = if (Str.is_empty(sport)) 0.0 else Db.sport_ftp!(path, today, sport)?
		ftp_told = if (Str.is_empty(sport)) ({ value: 0.0, words: Told.no_words, unjudged: Bool.False }) else Db.told_filling!(path, today, "power", Sports.canonical(sport), "")?
		ftp_source = Told.source_beside(Thresholds.test_sets_threshold(test.value, ftp), ftp_told.value, ftp_told.unjudged)
		# where the sessions behind that FTP were recorded, indoors or out
		# (Db.ftp_setting!), over the derivation's 60 days
		ftp_setting = if (Str.is_empty(sport)) ({ set_by: "none", indoor: 0, outdoor: 0, unknown: 0 }) else Db.ftp_setting!(path, sport, Dates.days_to_date_str(today - 60), ftp, if (ftp_source == "test") test.activity_id else 0)?
		# durability over the same window and population as the curve: the best
		# any session held after its first 500/1000/2000 kJ, beside the curve's
		# own point at that duration, which is the fresh best
		after = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT
				\\  CAST(COALESCE(MAX(m.after_500kj_300s_w), 0) AS REAL) AS a1, COUNT(NULLIF(m.after_500kj_300s_w, 0)) AS n1,
				\\  CAST(COALESCE(MAX(m.after_500kj_1200s_w), 0) AS REAL) AS a2, COUNT(NULLIF(m.after_500kj_1200s_w, 0)) AS n2,
				\\  CAST(COALESCE(MAX(m.after_1000kj_300s_w), 0) AS REAL) AS a3, COUNT(NULLIF(m.after_1000kj_300s_w, 0)) AS n3,
				\\  CAST(COALESCE(MAX(m.after_1000kj_1200s_w), 0) AS REAL) AS a4, COUNT(NULLIF(m.after_1000kj_1200s_w, 0)) AS n4,
				\\  CAST(COALESCE(MAX(m.after_2000kj_300s_w), 0) AS REAL) AS a5, COUNT(NULLIF(m.after_2000kj_300s_w, 0)) AS n5,
				\\  CAST(COALESCE(MAX(m.after_2000kj_1200s_w), 0) AS REAL) AS a6, COUNT(NULLIF(m.after_2000kj_1200s_w, 0)) AS n6
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE a.start_local >= :cutoff${sf.frag}
			,
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], sf.binds),
			row: |cols| |stmt| durability_cells(cols, stmt),
		})?
		# sessions in the same window and family whose only watts are Strava's
		# estimate: no curve point comes from them, and the screen says so
		# rather than "no power data" when they are all the window holds
		estimated_sessions = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM activities a WHERE a.start_local >= :cutoff AND COALESCE(a.avg_watts, a.weighted_avg_watts, 0) > 0 AND NOT (${Sports.measured_watts_sql("a.device_watts")})${sf.frag}",
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], sf.binds),
			row: Sql.i64("n"),
		})?
		fresh_w = |dur_s| if (dur_s == 300) r.d300 else r.d1200
		durability = List.map(
			durability_cells_list(after, Durability.durability_kj),
			|c| {
				d = Durability.durability_row(fresh_w(c.dur_s), c.after, c.sessions)
				{ threshold_kj: c.threshold, dur_s: c.dur_s, fresh_w: fresh_w(c.dur_s), after_w: d.after, ratio: d.ratio, known: d.known, sessions: c.sessions }
			},
		)
		# with no FTP for the named sport, why not and what sets one (Health),
		# empty when one is set or no sport is named
		why =
			if Str.is_empty(sport) or ftp > 0.0 {
				{ code: "", reason: "", next: "" }
			} else {
				row = Report.threshold_row!(path, today, Metric, sport, "", "power")?
				{ code: row.reason_code, reason: row.reason, next: row.next }
			}
		# whether a new test is due for the named sport's FTP, over the fixed
		# days of test_due!, whatever window this curve reads
		due = if (Str.is_empty(sport)) Health.no_test_due else test_due!(path, today, Report.threshold_row!(path, today, Metric, sport, "", "power")?)?
		# what easy training changed, beside bests that may all be easy: power
		# per heartbeat on steady sessions of the population, this window
		# against the window before it (Health.sport_efficiency); none for a
		# pooled curve, which names no sport, and none with that as its reason
		# for a sport the trend never reads
		efficiency = Health.sport_efficiency(sport, if (Str.is_empty(sport) or Health.word_not_read(sport)) [] else List.keep_if(Report.steady_sessions!(path, Dates.days_to_date_str(today - 2 * (days).to_i64_wrap()), sf)?, |s| Progress.lens_score(Ef, s.row).is_ok()), today - (days).to_i64_wrap())
		# how hard the sessions behind the bests were, this window and the one
		# before (bests_effort!), so a reader of the curve knows what its
		# bests can say
		bests = bests_effort!(path, "activity_power_ladder", pf.view, cutoff, Dates.days_to_date_str(today - 2 * (days).to_i64_wrap()))?
		# with no power in the window, the sports it holds and those of them
		# with a speed best, so the empty curve names where the athlete's
		# training is read instead
		trained =
			if List.is_empty(points) {
				Sql.query_many!({
					path: Path.utf8(path),
					query: "SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS s FROM activities a WHERE a.start_local >= :cutoff GROUP BY a.sport_type ORDER BY COUNT(*) DESC, s",
					bindings: [{ name: ":cutoff", value: String(cutoff) }],
					rows: Sql.str("s"),
				})?
			} else {
				[]
			}
		speedy = if (List.is_empty(points)) Report.sports_with_speed!(path, today, days)? else []
		absent_text = RenderFitness.power_absent_text(days, sport, trained, speedy)
		# a sport that records no power has no FTP to set, so the screen
		# gives no power-meter advice for it
		capable = Str.is_empty(sport) or RenderFitness.power_capable(sport)
		# with no activity on record the curve is the unfinished first run
		first_run = !(Report.has_activities!(path)?)
		fit_known : Bool
		fit_known = cpfit.status == "fitted"
		Output.out!(
			{ window_days: days, sport: word, setting, points, cp: cpfit.intercept, w_prime: cpfit.slope, fit_r2: cpfit.r2, fit_points: cpfit.available, fit_qualified_points: cpfit.qualified, fit_known, fit_status: cpfit.status, fit_reason: RenderFitness.fit_reason(cpfit.status, days, "cp3-12", cpfit.over_dur_s, cpfit.over, cp_zones), test_known, test_value: test.value, test_kind: if (test_known) test.kind else "", test_date: if (test_known) test.date else "", ftp_w: ftp, ftp_source, ftp_setting, durability, estimated_sessions, ftp_reason_code: why.code, ftp_reason: why.reason, ftp_next: why.next, test_due: due.due, test_due_code: due.code, test_due_reason: due.reason, test_due_next: due.next, efficiency, bests_effort: { now: bests.now, before: bests.before }, bests_reading: bests.reading },
			|p| {
				screen = if (first_run) Report.no_activities_text else RenderFitness.power_curve_screen({ window_days: p.window_days, sport: p.sport, points: p.points, cp: p.cp, w_prime: p.w_prime, fit_r2: p.fit_r2, fit_points: p.fit_points, fit_status: p.fit_status, fit_reason: p.fit_reason, estimated_sessions: p.estimated_sessions, absent_text })
				eff = Health.window_efficiency_line(p.efficiency, p.window_days)
				with_eff = if (first_run or Str.is_empty(eff)) screen else "${screen}\n\nsteady sessions: ${eff}"
				if (first_run or Str.is_empty(p.ftp_reason) or !capable) with_eff else "${with_eff}\n\nno FTP: ${p.ftp_reason}; ${p.ftp_next}"
			},
		)
	}

	# The CP/W' fit for a window (from `cutoff` through today) and a power
	# population (power_filters): the 5-, 10- and 20-minute rungs MAXed over the
	# window, each with whether it qualifies from the session each best came from
	# (Report.fit_evidence_for), through Curves.gated_fit and core Fit. The fit
	# reads those rungs alone: the 2-parameter hyperbolic model holds ~2-20 min,
	# sprints are anaerobic and skew it, and the 60-minute point drags CP down and
	# W' up. The 15-minute best stays on the curve and out of the fit: an
	# athlete who rides 20 minutes all-out and nothing of 12 to 18 holds, as her
	# best 15 minutes, a stretch of that effort under her limit for 15, and the
	# heart-rate rule cannot tell such a stretch from an effort of its own (ADR
	# 0004's update of 2026-12-24). `power-curve` publishes it, and an erg's
	# speed fit stands with it (pace_curve!), since an erg has one threshold
	# (ADR 0003).
	power_fit! = |path, cutoff, pf| Ok(Curves.gated_fit(power_rungs!(path, cutoff, pf)?, |_, w| Fit.usable_power(w)))

	# the 5-, 10- and 20-minute rungs a power fit reads (power_fit!), each
	# with whether it qualifies
	power_rungs! = |path, cutoff, pf| {
		q = |secs| "CASE WHEN ${Report.fit_evidence_for("a.secs = ${secs.to_str()}", secs, Power)} THEN 1 ELSE 0 END"
		r = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '5min' THEN a.watts END), 0) AS REAL) AS d300,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '10min' THEN a.watts END), 0) AS REAL) AS d600,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '20min' THEN a.watts END), 0) AS REAL) AS d1200,
				\\  ${q(300)} AS q300,
				\\  ${q(600)} AS q600,
				\\  ${q(1200)} AS q1200
				\\FROM activity_power_ladder a
				\\JOIN activity_metrics m ON m.activity_id = a.activity_id
				\\LEFT JOIN threshold_tests t ON t.activity_id = a.activity_id
				\\WHERE a.start_local >= :cutoff${pf.view.frag}
			,
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], pf.view.binds),
			row: |cols| |stmt| {
				d300 = Sql.f64("d300")(cols)(stmt)?
				d600 = Sql.f64("d600")(cols)(stmt)?
				d1200 = Sql.f64("d1200")(cols)(stmt)?
				q300 = Sql.i64("q300")(cols)(stmt)?
				q600 = Sql.i64("q600")(cols)(stmt)?
				q1200 = Sql.i64("q1200")(cols)(stmt)?
				Ok({ d300, d600, d1200, q300, q600, q1200 })
			},
		})?
		Ok([
			{ dur_s: 300.0, y: r.d300, qualified: r.q300 == 1 },
			{ dur_s: 600.0, y: r.d600, qualified: r.q600 == 1 },
			{ dur_s: 1200.0, y: r.d1200, qualified: r.q1200 == 1 },
		])
	}

	# How hard the sessions behind a curve's bests were in each of its two
	# windows, [`now` on) and [`before`, `now`), by the activity_intensity
	# view: the sessions holding a best on `ladder` (a ladder view, its rows
	# narrowed by `filter`, a fragment on the view as `a`), those the view
	# could split none of or split only against an unjudged threshold, and those
	# it calls hard (Health.WindowEffort).
	bests_effort! : Str, Str, { frag : Str, binds : List({ name : Str, value : [Null, Real(F64), Integer(I64), String(Str), Bytes(List(U8))] }) }, Str, Str => Try({ now : Health.WindowEffort, before : Health.WindowEffort, reading : Str }, _)
	bests_effort! = |path, ladder, filter, now, before| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(CASE WHEN x.start_local >= :now THEN 'now' ELSE 'before' END AS TEXT) AS w, COUNT(*) AS n,
				\\       CAST(COALESCE(SUM(CASE WHEN ai.split_by IN ('none', 'unjudged') THEN 1 ELSE 0 END), 0) AS INTEGER) AS unsplit,
				\\       CAST(COALESCE(SUM(ai.hard_session), 0) AS INTEGER) AS hard
				\\FROM activities x JOIN activity_intensity ai ON ai.activity_id = x.id
				\\WHERE x.id IN (SELECT a.activity_id FROM ${ladder} a WHERE a.start_local >= :before${filter.frag})
				\\GROUP BY w
			,
			bindings: List.concat([{ name: ":now", value: String(now) }, { name: ":before", value: String(before) }], filter.binds),
			rows: |cols| |stmt| {
				w = Sql.str("w")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				unsplit = Sql.i64("unsplit")(cols)(stmt)?
				hard = Sql.i64("hard")(cols)(stmt)?
				Ok({ w, e: { sessions: n, unsplit, hard } })
			},
		})?
		of = |which| List.first(List.keep_if(rows, |r| r.w == which)).map_ok(|r| r.e).ok_or({ sessions: 0, unsplit: 0, hard: 0 })
		Ok({ now: of("now"), before: of("before"), reading: Health.bests_reading(of("now"), of("before")) })
	}

	# The six (best, sessions) cells a durability query selects as a1..a6 and
	# n1..n6: each threshold at 300 s, then at 1200 s, thresholds in order.
	durability_cells = |cols, stmt| {
		a1 = Sql.f64("a1")(cols)(stmt)?
		n1 = Sql.i64("n1")(cols)(stmt)?
		a2 = Sql.f64("a2")(cols)(stmt)?
		n2 = Sql.i64("n2")(cols)(stmt)?
		a3 = Sql.f64("a3")(cols)(stmt)?
		n3 = Sql.i64("n3")(cols)(stmt)?
		a4 = Sql.f64("a4")(cols)(stmt)?
		n4 = Sql.i64("n4")(cols)(stmt)?
		a5 = Sql.f64("a5")(cols)(stmt)?
		n5 = Sql.i64("n5")(cols)(stmt)?
		a6 = Sql.f64("a6")(cols)(stmt)?
		n6 = Sql.i64("n6")(cols)(stmt)?
		Ok([{ after: a1, sessions: n1 }, { after: a2, sessions: n2 }, { after: a3, sessions: n3 }, { after: a4, sessions: n4 }, { after: a5, sessions: n5 }, { after: a6, sessions: n6 }])
	}

	# the cells labelled with the threshold and duration each one measures, in
	# the order durability_cells selects them
	durability_cells_list : List({ after : F64, sessions : I64 }), List(F64) -> List({ threshold : F64, dur_s : U64, after : F64, sessions : I64 })
	durability_cells_list = |cells, thresholds| {
		labels = List.join(List.map(thresholds, |t| List.map(Durability.durability_durations, |d| { threshold: t, dur_s: d })))
		List.map2(labels, cells, |l, c| { threshold: l.threshold, dur_s: l.dur_s, after: c.after, sessions: c.sessions })
	}

	# Critical speed: the pace twin of power_curve!. Three grade-adjusted rungs
	# (300/600/1200 s), MAXed over the window, fitted to S(t) = D'/t + CS from the
	# rungs that stand on a hard effort or a marked test (Curves.gated_fit).
	#
	# Two differences from the power side: the sport filter is EXACT (sport_exact_sql,
	# not sport_filter_sql) because speed populations do not pool across a family the
	# way power does; and every stored rung already sits inside the 2-20 min band where
	# the 2-parameter model holds, so there is no aerobic/anaerobic trim here — the power
	# version needs one only because it stores sprint and 60-min rungs that this ladder
	# does not have.
	pace_curve! : U64, Str, Str => Try({}, _)
	pace_curve! = |days, sport, given|
		match Sports.setting_named(sport, given) {
			Err(_) => Output.err_out!("bad_setting", setting_refusal(sport, given))
			Ok(named) => pace_curve_at!(days, sport, if (Str.is_empty(named)) (List.first(Sports.type_settings(sport))).ok_or("") else named)
		}

	# The speed curve of a sport type at one setting, its default when none is
	# named (Sports.type_settings), "" for a sport with no settings.
	pace_curve_at! : U64, Str, Str => Try({}, _)
	pace_curve_at! = |days, sport, setting| {
		path = Db.open_db!({})?
		today = Db.today_days!(Db.resolve_time_mode!(path))
		units = Db.units!(path)?
		# the (sport type, setting) the curve reads, through one pair of filters
		# for every block below, so the curve, its threshold, efficiency,
		# durability and the effort behind its bests are the same population's;
		# its threshold is read at the setting where the family's pace splits by
		# setting (Db.pace_setting), and is the family's one elsewhere
		thr_setting = Db.pace_setting(sport, setting)
		pf = pace_filters(sport, setting)
		sx = pf.table
		# only the refusal path renders this, so only the refusal path pays for it
		avail = if (Str.is_empty(sport)) Report.sports_with_speed!(path, today, days)? else []
		# No sport named -> no fit, and no reason to touch the ladder at all. The refusal has
		# to happen HERE and not only in the renderer: JSON consumers never reach the screen,
		# and a pooled `cs` reads as a real number to them. `cs` of 0 is the documented
		# refusal signal. Skipping the aggregate matters because this is the DEFAULT
		# invocation — `stride pace-curve` and `cs` both land here — so the query would run,
		# scan the window, and have its result discarded on the most common call.
		ladder = if (Str.is_empty(sport)) [] else speed_ladder!(path, today, sport, setting, days)?
		# each point with the moving seconds its best covers (speed_spans!)
		spans = if (Str.is_empty(sport)) [] else speed_spans!(path, today, sport, setting, days)?
		points = List.map(ladder, |p| { dur_s: p.dur_s, speed: p.speed, span_s: List.find_first(spans, |s| s.dur_s == p.dur_s).map_ok(|s| s.span_s).ok_or((p.dur_s).to_i64_wrap()) })
		span_note = RenderFitness.span_note(List.map(points, |p| { dur_s: p.dur_s, speed: p.speed, span_s: p.span_s, laps: List.any(spans, |s| s.dur_s == p.dur_s and s.laps) }))
		sfit =
			if Str.is_empty(sport) {
				{ fit: { cs: 0.0, d_prime: 0.0, r2: 0.0, points: 0, qualified: 0, status: "no_sport", over_dur_s: 0.0, over: 0.0 }, reason: RenderFitness.fit_reason("no_sport", days, "", 0.0, 0.0, "") }
			} else {
				speed_fit!(path, Dates.days_to_date_str(today - (days).to_i64_wrap()), sport, ladder, days)?
			}
		csfit = sfit.fit
		# a marked pace test in force for the sport's family (ADR 0020)
		test = if (Str.is_empty(sport)) ({ value: 0.0, date: "none", kind: "none", activity_id: 0 }) else Db.test_in_force_today!(path, today, "pace", Sports.canonical(sport), thr_setting)?
		test_known : Bool
		test_known = test.value > 0.0
		# the family's threshold speed today, the one stride scores with: the
		# 60-day derivation raised to a test in force, and which of the two set it.
		# An erg's is the speed of its FTP (Sports.erg_paced), so the power test
		# that sets its FTP sets it.
		threshold_speed = if (Str.is_empty(sport)) 0.0 else Db.derive_family_threshold_speed!(path, today, sport, thr_setting)?
		erg_test_sets =
			if !(Str.is_empty(sport)) and Sports.erg_paced(Sports.family_head(sport)) {
				power_test = Db.test_in_force_today!(path, today, "power", Sports.canonical(sport), "")?
				Thresholds.test_sets_threshold(power_test.value, Db.derive_sport_ftp!(path, today, Sports.canonical(sport))?)
			} else {
				Bool.False
			}
		pace_told =
			if (Str.is_empty(sport)) ({ value: 0.0, words: Told.no_words, unjudged: Bool.False })
			else if (Sports.erg_paced(Sports.family_head(sport))) Db.told_filling!(path, today, "power", Sports.canonical(sport), "")?
			else Db.told_filling!(path, today, "pace", sport, thr_setting)?
		threshold_source = Told.source_beside((test_known and test.value >= threshold_speed) or erg_test_sets, pace_told.value, pace_told.unjudged)
		# durability for the named sport: the best speed any session held
		# after its first 30/60/90 moving minutes, beside the window's fresh
		# best at that duration. Refused with the fit when no sport is named,
		# for the same reason: a pooled speed is mostly rides.
		durability =
			if Str.is_empty(sport) {
				[]
			} else {
				cutoff = Dates.days_to_date_str(today - (days).to_i64_wrap())
				after = Sql.query!({
					path: Path.utf8(path),
					query: \\SELECT
						\\  CAST(COALESCE(MAX(m.after_30min_300s_speed), 0) AS REAL) AS a1, COUNT(NULLIF(m.after_30min_300s_speed, 0)) AS n1,
						\\  CAST(COALESCE(MAX(m.after_30min_1200s_speed), 0) AS REAL) AS a2, COUNT(NULLIF(m.after_30min_1200s_speed, 0)) AS n2,
						\\  CAST(COALESCE(MAX(m.after_60min_300s_speed), 0) AS REAL) AS a3, COUNT(NULLIF(m.after_60min_300s_speed, 0)) AS n3,
						\\  CAST(COALESCE(MAX(m.after_60min_1200s_speed), 0) AS REAL) AS a4, COUNT(NULLIF(m.after_60min_1200s_speed, 0)) AS n4,
						\\  CAST(COALESCE(MAX(m.after_90min_300s_speed), 0) AS REAL) AS a5, COUNT(NULLIF(m.after_90min_300s_speed, 0)) AS n5,
						\\  CAST(COALESCE(MAX(m.after_90min_1200s_speed), 0) AS REAL) AS a6, COUNT(NULLIF(m.after_90min_1200s_speed, 0)) AS n6,
						\\  CAST(COALESCE(MAX(m.best_300s_speed), 0) AS REAL) AS f300,
						\\  CAST(COALESCE(MAX(m.best_20min_speed), 0) AS REAL) AS f1200
						\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
						\\WHERE a.start_local >= :cutoff${sx.frag}
					,
					bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], sx.binds),
					row: |cols| |stmt| {
						cells = durability_cells(cols, stmt)?
						f300 = Sql.f64("f300")(cols)(stmt)?
						f1200 = Sql.f64("f1200")(cols)(stmt)?
						Ok({ cells, f300, f1200 })
					},
				})?
				List.map(
					durability_cells_list(after.cells, List.map(Durability.durability_moving_s, |t| (t).to_f64())),
					|c| {
						fresh = if (c.dur_s == 300) after.f300 else after.f1200
						d = Durability.durability_row(fresh, c.after, c.sessions)
						{ threshold_s: (c.threshold).round_to_i64_try().ok_or(0), dur_s: c.dur_s, fresh_speed: fresh, after_speed: d.after, ratio: d.ratio, known: d.known, sessions: c.sessions }
					},
				)
			}
		# with no threshold pace for the named sport, why not and what sets one
		# (Health): the payload's sentence in metric, the screen's in the
		# athlete's units; empty when one is set, when no sport is named, and
		# for a sport whose speed does not score (Sports.speed_scores). An
		# erg's threshold pace is its FTP's (Sports.erg_paced), so its reason is
		# the FTP's.
		paced = !(Str.is_empty(sport)) and threshold_speed <= 0.0 and Sports.speed_scores(Sports.family_head(sport))
		rows = if (paced) [Report.threshold_row!(path, today, Metric, sport, thr_setting, if (Sports.erg_paced(Sports.family_head(sport))) "power" else "pace")?] else []
		why_m = List.first(rows).map_ok(|r| { code: r.reason_code, reason: r.reason, next: r.next }).ok_or({ code: "", reason: "", next: "" })
		why_h = List.first(List.map(rows, |r| Health.in_units(units, r))).map_ok(|r| "\n\nno threshold pace: ${r.reason}; ${r.next}").ok_or("")
		# whether a new test is due for the named sport's threshold, over the
		# fixed days of test_due!, whatever window this curve reads
		due = if (Str.is_empty(sport) or !(Sports.speed_scores(Sports.family_head(sport)))) Health.no_test_due else test_due!(path, today, Report.threshold_row!(path, today, Metric, sport, thr_setting, if (Sports.erg_paced(Sports.family_head(sport))) "power" else "pace")?)?
		# what easy training changed, beside bests that may all be easy: power
		# or speed per heartbeat on steady sessions of the sport, this window
		# against the window before it (Health.sport_efficiency); none for a
		# pooled curve, which names no sport, and none with that as its reason
		# for a sport the trend never reads
		efficiency = Health.sport_efficiency(sport, if (Str.is_empty(sport) or Health.word_not_read(sport)) [] else Report.steady_sessions!(path, Dates.days_to_date_str(today - 2 * (days).to_i64_wrap()), sx)?, today - (days).to_i64_wrap())
		# how hard the sessions behind the bests were, this window and the one
		# before (bests_effort!); a pooled curve has no bests to read
		bests = if (Str.is_empty(sport)) ({ now: { sessions: 0, unsplit: 0, hard: 0 }, before: { sessions: 0, unsplit: 0, hard: 0 }, reading: "compare" }) else bests_effort!(path, "activity_pace_ladder", pf.view, Dates.days_to_date_str(today - (days).to_i64_wrap()), Dates.days_to_date_str(today - 2 * (days).to_i64_wrap()))?
		# the sessions of the sport type at its other setting that hold a speed
		# best in the window, and what an empty curve says of them
		counter = if (List.len(Sports.type_settings(sport)) == 2) Sports.other_setting(sport, setting) else ""
		other_place =
			if Str.is_empty(counter) {
				0
			} else {
				Sql.query!({
					path: Path.utf8(path),
					query: "SELECT COUNT(DISTINCT a.activity_id) AS n FROM activity_pace_ladder a WHERE a.start_local >= :cutoff AND a.sport_type = :st COLLATE NOCASE AND a.setting = :c",
					bindings: [{ name: ":cutoff", value: String(Dates.days_to_date_str(today - (days).to_i64_wrap())) }, { name: ":c", value: String(counter) }, { name: ":st", value: String(sport) }],
					row: Sql.i64("n"),
				})?
			}
		split_note = if (List.is_empty(points)) RenderFitness.split_note(days, sport, setting, other_place) else ""
		# a run's race distances in the window and what their hard bests
		# predict (ReportRaces), through the filter the curve reads
		races = ReportRaces.race_block!(path, Dates.days_to_date_str(today - (days).to_i64_wrap()), sport, pf.view)?
		# with no activity on record the curve is the unfinished first run
		first_run = !(Report.has_activities!(path)?)
		cs_known : Bool
		cs_known = csfit.status == "fitted"
		Output.out!(
			{ window_days: days, sport, setting, other_setting_sessions: other_place, split_note, points, cs: csfit.cs, d_prime: csfit.d_prime, fit_r2: csfit.r2, fit_points: csfit.points, fit_qualified_points: csfit.qualified, fit_known: cs_known, fit_status: csfit.status, fit_reason: sfit.reason, available_sports: avail, test_known, test_value: test.value, test_kind: if (test_known) test.kind else "", test_date: if (test_known) test.date else "", threshold_speed, threshold_source, durability, threshold_reason_code: why_m.code, threshold_reason: why_m.reason, threshold_next: why_m.next, test_due: due.due, test_due_code: due.code, test_due_reason: due.reason, test_due_next: due.next, efficiency, bests_effort: { now: bests.now, before: bests.before }, bests_reading: bests.reading, bests_span_note: span_note, race_bests: races.bests, race_predictions: races.predictions, race_reason_code: races.reason_code, race_reason: RenderFitness.race_reason(races.reason_code) },
			|p| {
				screen = if (first_run) Report.no_activities_text else RenderFitness.pace_curve_screen(units, { window_days: p.window_days, sport: p.sport, setting: p.setting, points: List.map(p.points, |q| { dur_s: q.dur_s, speed: q.speed }), cs: p.cs, d_prime: p.d_prime, fit_r2: p.fit_r2, fit_points: p.fit_points, fit_status: p.fit_status, fit_reason: p.fit_reason, available_sports: p.available_sports, split_note: p.split_note })
				eff = Health.window_efficiency_line(p.efficiency, p.window_days)
				spanned = if (Str.is_empty(p.bests_span_note)) "" else "\n\n${p.bests_span_note}"
				raced = if (List.is_empty(p.race_bests)) "" else "\n\n${RenderFitness.races_screen(units, p.window_days, { bests: p.race_bests, predictions: p.race_predictions, reason_code: p.race_reason_code })}"
				if (first_run) screen else if (Str.is_empty(eff)) "${screen}${spanned}${why_h}${raced}" else "${screen}${spanned}\n\nsteady sessions: ${eff}${why_h}${raced}"
			},
		)
	}

	# The window's grade-adjusted speed ladder for ONE exact sport: the 5, 10 and
	# 20-minute bests MAXed over every session from `days` days before today
	# through today, with an unrecorded rung dropped, and whether each rung
	# qualifies for the fit (Report.fit_evidence_for). `pace-curve` and `tte pace`
	# both fit this, so the CS a `tte pace` answer spends is the one `pace-curve`
	# prints for the same sport and window. The sport filter is EXACT
	# (sport_exact_sql) because speed populations do not pool across a family the
	# way power does.
	# Whether a new test is due for one threshold row today (Health.test_due),
	# from the evidence of the last Health.test_due_days: a marked test of the
	# row's population in force, and the population's critical power fit
	# (power_fit!) or critical speed fit (speed_fit!) over those days, with
	# which of its 5-, 10- and 20-minute rungs hold a best, which of those
	# stand for a flat-out effort, and which of the rest heart rate judged
	# (rungs_judged!) or had too little heart rate to judge; critical swim speed reads its own
	# evidence instead, the days' 400 m and 200 m efforts (Db.css_status!).
	# A row with no threshold, or one a test or a told effort sets, reads
	# nothing.
	test_due! : Str, I64, Health.Row => Try(Health.TestDue, _)
	test_due! = |path, today, r|
		if !(r.known) or (r.source != "derived" and r.source != Scoring.unjudged_source) {
			Ok(Health.no_test_due)
		} else {
			days = Health.test_due_days
			cutoff = Dates.days_to_date_str(today - days)
			t = Db.test_in_force_today!(path, today, r.signal, r.sport, r.setting)?
			secs_of = |xs| List.map(xs, |g| g.secs)
			fit =
				if Health.is_css(r.signal, Sports.population_family(r.sport)) {
					{ status: Db.css_status!(path, cutoff, r.sport, r.setting)?, rungs: [], judged: [] }
				} else if r.signal == "power" {
					rungs = power_rungs!(path, cutoff, power_filters(r.sport, ""))?
					f = Curves.gated_fit(rungs, |_, w| Fit.usable_power(w))
					{ status: f.status, rungs: List.keep_oks(rungs, |g| if (g.y > 0.0 and List.any(Fit.fit_secs, |s| s.to_f64() == g.dur_s)) Ok({ secs: g.dur_s.round_to_i64_try().ok_or(0), hard: g.qualified }) else Err({})), judged: rungs_judged!(path, cutoff, "activity_power_ladder", (power_filters(r.sport, "")).view, Power)? }
				} else {
					ladder = speed_ladder!(path, today, r.sport, r.setting, days.to_u64_wrap())?
					s = speed_fit!(path, cutoff, r.sport, ladder, days.to_u64_wrap())?
					{ status: s.fit.status, rungs: List.keep_oks(ladder, |g| if (g.speed > 0.0 and List.contains(Fit.fit_secs, g.dur_s)) Ok({ secs: g.dur_s.to_i64_wrap(), hard: g.qualified }) else Err({})), judged: rungs_judged!(path, cutoff, "activity_pace_ladder", (pace_filters(r.sport, r.setting)).view, Speed)? }
				}
			Ok(Health.test_due({ known: r.known, source: r.source, signal: r.signal, sport: r.sport, next: r.next, test_in_force: t.value > 0.0, fit_status: fit.status, hard: secs_of(List.keep_if(fit.rungs, |g| g.hard)), unhard: secs_of(List.keep_if(fit.rungs, |g| !(g.hard) and List.contains(fit.judged, g.secs))), unjudged: secs_of(List.keep_if(fit.rungs, |g| !(g.hard) and !(List.contains(fit.judged, g.secs)))) }))
		}

	# The 5-, 10- and 20-minute rungs of a ladder view (`ladder`, its rows
	# narrowed by `filter`, a fragment on the view as `a`) whose bests since
	# `cutoff` heart rate judged (Report.fit_judged_at_sql), in seconds: a
	# rung holding a best none of whose sessions carries enough heart rate to
	# judge it is missing here, so test_due! tells its bests apart from those
	# heart rate judged not hard
	rungs_judged! : Str, Str, Str, { frag : Str, binds : List({ name : Str, value : [Null, Real(F64), Integer(I64), String(Str), Bytes(List(U8))] }) }, [Power, Speed, Swim] => Try(List(I64), _)
	rungs_judged! = |path, cutoff, ladder, filter, signal| {
		j = |secs| "CASE WHEN ${Curves.fit_evidence_sql("a.secs = ${secs.to_str()}", Report.fit_judged_at_sql(secs, signal))} THEN 1 ELSE 0 END"
		r = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT ${j(300)} AS j300, ${j(600)} AS j600, ${j(1200)} AS j1200 FROM ${ladder} a JOIN activity_metrics m ON m.activity_id = a.activity_id LEFT JOIN threshold_tests t ON t.activity_id = a.activity_id WHERE a.start_local >= :cutoff${filter.frag}",
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], filter.binds),
			row: |cols| |stmt| {
				j300 = Sql.i64("j300")(cols)(stmt)?
				j600 = Sql.i64("j600")(cols)(stmt)?
				j1200 = Sql.i64("j1200")(cols)(stmt)?
				Ok({ j300, j600, j1200 })
			},
		})?
		Ok(List.keep_oks([{ s: 300, v: r.j300 }, { s: 600, v: r.j600 }, { s: 1200, v: r.j1200 }], |e| if (e.v == 1) Ok(e.s) else Err({})))
	}

	# every row with its test-due answer (test_due!)
	with_test_due! : Str, I64, List(Health.Row) => Try(List(Health.Row), _)
	with_test_due! = |path, today, rows| List.map_try!(rows, |r| Ok(Health.with_test_due(r, test_due!(path, today, r)?)))

	speed_ladder! : Str, I64, Str, Str, U64 => Try(List({ dur_s : U64, speed : F64, qualified : Bool }), _)
	speed_ladder! = |path, today, sport, setting, days| {
		sx = (pace_filters(sport, setting)).view
		cutoff = Dates.days_to_date_str(today - (days).to_i64_wrap())
		# a swim's short bests keep their session's 20-minute judgement
		# (Report.fit_hard_at_sql)
		signal = if (Sports.family_head(sport) == "Swim") Swim else Speed
		q = |secs| "CASE WHEN ${Report.fit_evidence_for("a.secs = ${secs.to_str()}", secs, signal)} THEN 1 ELSE 0 END"
		r = Sql.query!({
			path: Path.utf8(path),
			query: \\-- the speed ladder (columns, 0-means-unrecorded) is the
				\\-- activity_pace_ladder view's; this only re-pivots per window.
				\\SELECT
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '5min' THEN a.speed END), 0) AS REAL) AS d300,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '10min' THEN a.speed END), 0) AS REAL) AS d600,
				\\  CAST(COALESCE(MAX(CASE WHEN a.rung = '20min' THEN a.speed END), 0) AS REAL) AS d1200,
				\\  ${q(300)} AS q300,
				\\  ${q(600)} AS q600,
				\\  ${q(1200)} AS q1200
				\\FROM activity_pace_ladder a
				\\JOIN activity_metrics m ON m.activity_id = a.activity_id
				\\LEFT JOIN threshold_tests t ON t.activity_id = a.activity_id
				\\WHERE a.start_local >= :cutoff${sx.frag}
			,
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], sx.binds),
			row: |cols| |stmt| {
				d300 = Sql.f64("d300")(cols)(stmt)?
				d600 = Sql.f64("d600")(cols)(stmt)?
				d1200 = Sql.f64("d1200")(cols)(stmt)?
				q300 = Sql.i64("q300")(cols)(stmt)?
				q600 = Sql.i64("q600")(cols)(stmt)?
				q1200 = Sql.i64("q1200")(cols)(stmt)?
				Ok({ d300, d600, d1200, q300, q600, q1200 })
			},
		})?
		raw : List({ dur_s : U64, speed : F64, qualified : Bool })
		raw = [
			{ dur_s: 300, speed: r.d300, qualified: r.q300 == 1 },
			{ dur_s: 600, speed: r.d600, qualified: r.q600 == 1 },
			{ dur_s: 1200, speed: r.d1200, qualified: r.q1200 == 1 },
		]
		Ok(List.keep_if(raw, |p| p.speed > 0.0))
	}

	# The moving seconds each rung's best in speed_ladder!'s window covers,
	# read off the activity_pace_ladder view, and whether the swim holding it
	# was read from its laps: the rung's seconds on a 1 Hz recording, more
	# for a best read between a sparse recording's samples or inside a lap
	# longer than the rung. One MAX per rung, so SQLite takes `span_s` and
	# the lap flag from the row holding it.
	speed_spans! : Str, I64, Str, Str, U64 => Try(List({ dur_s : U64, span_s : I64, laps : Bool }), _)
	speed_spans! = |path, today, sport, setting, days| {
		sx = (pace_filters(sport, setting)).view
		cutoff = Dates.days_to_date_str(today - (days).to_i64_wrap())
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT a.secs AS secs, MAX(a.speed) AS top, COALESCE(a.span_s, a.secs) AS span,
				\\       CASE WHEN CAST(m.rests_from AS TEXT) = 'laps' THEN 1 ELSE 0 END AS laps
				\\FROM activity_pace_ladder a
				\\JOIN activity_metrics m ON m.activity_id = a.activity_id
				\\WHERE a.start_local >= :cutoff${sx.frag}
				\\GROUP BY a.secs
			,
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], sx.binds),
			rows: |cols| |stmt| {
				secs = Sql.i64("secs")(cols)(stmt)?
				span = Sql.i64("span")(cols)(stmt)?
				laps = Sql.i64("laps")(cols)(stmt)?
				Ok({ dur_s: (secs).to_u64_wrap(), span_s: span, laps: laps == 1 })
			},
		})
	}

	# The family as activities.sport_family stores it, matched without regard to
	# case, with whether any session carries it at all. The fit compares the
	# stored column exactly, so a word typed in another case than Strava's
	# (`kayaking` for `Kayaking`) has to be resolved to the stored spelling first;
	# a family nothing is stored under comes back as typed and unknown.
	family_as_stored! : Str, Str => Try({ family : Str, known : Bool }, _)
	family_as_stored! = |path, word| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(a.sport_family AS TEXT) AS fam
				\\FROM activities a
				\\WHERE a.sport_family = :w COLLATE NOCASE
				\\GROUP BY a.sport_family
				\\ORDER BY COUNT(*) DESC
				\\LIMIT 1
			,
			bindings: [{ name: ":w", value: String(word) }],
			rows: Sql.str("fam"),
		})?
		match List.first(rows) {
			Ok(f) => Ok({ family: f, known: Bool.True })
			Err(_) => Ok({ family: word, known: Bool.False })
		}
	}

	# Critical speed over a speed ladder, from its qualifying rungs alone
	# (Curves.gated_fit), kept only when `usable` accepts its D', refused to
	# all zeros when the fit is. `cs` of 0 is the refusal signal and `status`
	# its cause, so the keys mean one thing across commands, exactly as `cp`
	# does; `points` counts the bests AVAILABLE to the fit and `qualified`
	# those of them that qualify.
	cs_fit : List({ dur_s : U64, speed : F64, qualified : Bool }), (F64, F64 -> Bool) -> { cs : F64, d_prime : F64, r2 : F64, points : I64, qualified : I64, status : Str, over_dur_s : F64, over : F64 }
	cs_fit = |ladder, usable| {
		f = Curves.gated_fit(List.map(ladder, |p| { dur_s: (p.dur_s).to_f64(), y: p.speed, qualified: p.qualified }), usable)
		{ cs: f.intercept, d_prime: f.slope, r2: f.r2, points: f.available, qualified: f.qualified, status: f.status, over_dur_s: f.over_dur_s, over: f.over }
	}

	# The critical-speed fit of one sport's ladder over a window from `cutoff`,
	# and why it is absent. An erg has one threshold, its FTP (ADR 0003), so an
	# erg's speed fit stands with its power fit over the same window
	# (power_fit!): absent with that fit's reason while that fit is, and while
	# it is fitted, its D' must restate a W' in the power band (core Fit), as
	# a flat curve of noisy distance never does. Every other sport's D' must
	# sit in its band (core Fit).
	speed_fit! = |path, cutoff, sport, ladder, days|
		if Sports.erg_paced(Sports.family_head(sport)) {
			pfit = power_fit!(path, cutoff, power_filters(sport, ""))?
			if pfit.status == "fitted" {
				f = cs_fit(ladder, |cs, d| Fit.usable_speed(sport, cs, d))
				Ok({ fit: f, reason: RenderFitness.fit_reason(f.status, days, "cp3-12", f.over_dur_s, f.over, if (f.status == "no_hard_effort") Report.fit_zone_words!(path, sport)? else "") })
			} else {
				Ok({ fit: { cs: 0.0, d_prime: 0.0, r2: 0.0, points: (List.len(ladder)).to_i64_wrap(), qualified: 0, status: pfit.status, over_dur_s: pfit.over_dur_s, over: pfit.over }, reason: "an erg has one threshold, its FTP, so its speed fit stands with its power fit, and that has none: ${RenderFitness.fit_reason(pfit.status, days, "cp3-12", pfit.over_dur_s, pfit.over, if (pfit.status == "no_hard_effort") Report.fit_zone_words!(path, sport)? else "")}" })
			}
		} else {
			f = cs_fit(ladder, |cs, d| Fit.usable_speed(sport, cs, d))
			Ok({ fit: f, reason: RenderFitness.fit_reason(f.status, days, RenderFitness.fit_test_kind(sport), f.over_dur_s, f.over, if (f.status == "no_hard_effort") Report.fit_zone_words!(path, sport)? else "") })
		}
}
