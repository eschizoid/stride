import Db
import Output
import Strava
import Streams
import Analyze
import Csv
import Sql
import pf.Stdout
import pf.Path
import Curves
import Dates
import Fitness
import Metrics
import Progress
import Scoring
import Thresholds
import Told
import Health
import core.Sports
import core.Fmt
import core.Fit
import core.ZoneSource
import core.WorkShare
import Render
import RenderActivity
import RenderFitness

Report :: [].{
	# ── shared queries ──────────────────────────────────────────────────

	# the load_model confidence tiers as SQL IN-lists. doctor's session counts
	# and summary's load-weighted coverage read these, and the names come from
	# Scoring's tier lists, the same lists the activity screen's unit reads.
	high_models_sql = Metrics.sql_names(Scoring.high_load_models)

	# "is this activity's stored date readable", in SQL, for the sites that need the
	# answer inside a query — `date_known` on `activities` and `top`, and
	# `doctor`'s undateable count. ONE constant, so the '1000-02-30' fixture that
	# value-pins it holds every site by construction.
	# The rule itself lives in Dates.usable_date_days / date_known_sql_for, beside
	# its Roc twin (`Analyze` and `Strava` cannot import Report); this stays as the
	# name they already share. The SQL round-trips through SQLite's own date(),
	# which is version-dependent — 3.43.2 returns '2026-02-30' verbatim, the linked
	# 3.49.1 rejects it — so the e2e fixture is what holds SQL to the Roc rule
	# across a platform upgrade.
	date_known_sql = Dates.date_known_sql_for("a.start_local")
	# ...and the row's RANKABILITY, published beside it: a usable timestamp has a time
	# half as well as a date half, so `2026-08-23T37:00:00Z` needs repair while its date
	# alone reads as known.
	#
	# `rankable`, NOT a `time_known` sibling: every `_known` flag names a value
	# published NEXT TO IT whose magnitude it licenses, and `top` publishes
	# `moving_time` on the same row — a `time_known` there reads as licensing it, so
	# a coach applying the documented rule would discard a good duration. A `time_known`
	# conjunct also
	# conflates causes (false for a bad date with a fine clock, true for two shapes
	# date_known rejects). This is the whole predicate, in the word the engine
	# already uses.
	rankable_sql = Dates.rankable_sql("a.start_local")
	medium_models_sql = Metrics.sql_names(Scoring.medium_load_models)
	low_models_sql = Metrics.sql_names(Scoring.low_load_models)

	# TSS-weighted tier sums for one window: {high, medium, low} as F64 TSS,
	# each session in its Scoring.confidence tier
	coverage_sums! : Str, Str => Try({ high : F64, medium : F64, low : F64 }, _)
	coverage_sums! = |path, cutoff|
		Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT CAST(COALESCE(SUM(CASE WHEN x.conf = 'high' THEN x.tss ELSE 0 END),0) AS REAL) AS hi,
				\\       CAST(COALESCE(SUM(CASE WHEN x.conf = 'medium' THEN x.tss ELSE 0 END),0) AS REAL) AS med,
				\\       CAST(COALESCE(SUM(CASE WHEN x.conf = 'low' THEN x.tss ELSE 0 END),0) AS REAL) AS lo
				\\FROM (SELECT ${Scoring.confidence_sql("m", "a")} AS conf, m.tss AS tss
				\\      FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\      WHERE a.start_local >= :cutoff) x
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			row: |cols| |stmt| {
				hi = Sql.f64("hi")(cols)(stmt)?
				med = Sql.f64("med")(cols)(stmt)?
				lo = Sql.f64("lo")(cols)(stmt)?
				Ok({ high: hi, medium: med, low: lo })
			},
		})

	# Every session since a cutoff ("" for the whole history, undated ones
	# included), counted with its moving time by family, confidence tier and
	# whether the fill estimated it (Scoring.CoverageRow). A session analyze
	# has not reached has no metrics row and counts in the 'none' tier.
	coverage_rows! : Str, Str => Try(List(Scoring.CoverageRow), _)
	coverage_rows! = |path, cutoff|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(x.family AS TEXT) AS family, CAST(x.tier AS TEXT) AS tier, x.estimated AS estimated, COUNT(*) AS sessions, COALESCE(SUM(x.moving_time),0) AS moving_time
				\\FROM (SELECT COALESCE(CAST(a.sport_family AS TEXT), '') AS family, CAST(${Scoring.confidence_sql("m", "a")} AS TEXT) AS tier,
				\\             CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN 1 ELSE 0 END AS estimated, a.moving_time AS moving_time
				\\      FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\      WHERE :cutoff = '' OR a.start_local >= :cutoff) x
				\\GROUP BY x.family, x.tier, x.estimated ORDER BY x.family, x.tier, x.estimated
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: |cols| |stmt| {
				family = Sql.str("family")(cols)(stmt)?
				tier = Sql.str("tier")(cols)(stmt)?
				estimated = Sql.i64("estimated")(cols)(stmt)?
				sessions = Sql.i64("sessions")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				row : Scoring.CoverageRow
				row = { family, tier, estimated: estimated != 0, sessions, moving_time }
				Ok(row)
			},
		})

	# zone + TSS totals for activities on/after a cutoff date
	zone_sum! : Str, Str => Try({ z1 : I64, z2 : I64, z3 : I64, z4 : I64, z5 : I64, load : F64, measured : F64, easy : I64, moderate : I64, hard : I64, unjudged : I64, unjudged_s : I64, unjudged_sports : List(Str), sessions : I64, moving_time : I64, distance_m : F64, hr_streams : I64, intensity_streams : I64, unscored : I64, imputed : I64, imputed_load : F64 }, _)
	zone_sum! = |path, cutoff|
		Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(SUM(m.z1_s),0) AS z1, COALESCE(SUM(m.z2_s),0) AS z2, COALESCE(SUM(m.z3_s),0) AS z3,
				\\       COALESCE(SUM(m.z4_s),0) AS z4, COALESCE(SUM(m.z5_s),0) AS z5, CAST(COALESCE(SUM(m.tss),0) AS REAL) AS load,
				\\       -- load from a MEASURED source — a power meter or distance-measured pace
				\\       -- (high-confidence rungs) — vs estimated from HR/RPE/relative-effort
				\\       CAST(COALESCE(SUM(CASE WHEN m.load_model IN (${high_models_sql}) THEN m.tss ELSE 0 END),0) AS REAL) AS measured,
				\\       -- the per-activity intensity split and which activities count
				\\       -- toward a share are the activity_intensity view's, the same
				\\       -- definition the viz reads
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 THEN ai.easy_s ELSE 0 END),0) AS easy,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 THEN ai.moderate_s ELSE 0 END),0) AS moderate,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 THEN ai.hard_s ELSE 0 END),0) AS hard,
				\\       -- the polarized sessions whose split stands on an unjudged threshold, which
				\\       -- the shares leave out, and their moving time
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN 1 ELSE 0 END),0) AS unjudged,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN COALESCE(a.moving_time, 0) ELSE 0 END),0) AS unjudged_s,
				\\       CAST(COALESCE(group_concat(DISTINCT CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN CAST(a.sport_type AS TEXT) END), '') AS TEXT) AS unjudged_sports,
				\\       COUNT(*) AS sessions, COALESCE(SUM(a.moving_time),0) AS moving_time,
				\\       CAST(COALESCE(SUM(a.distance),0) AS REAL) AS distance_m,
				\\       COALESCE(SUM(CASE WHEN s.raw_json LIKE '%"heartrate"%' THEN 1 ELSE 0 END),0) AS hr_streams,
				\\       COALESCE(SUM(CASE WHEN s.raw_json LIKE '%"heartrate"%' OR s.raw_json LIKE '%"watts"%' OR s.raw_json LIKE '%"distance"%' THEN 1 ELSE 0 END),0) AS intensity_streams,
				\\       COALESCE(SUM(CASE WHEN ${Scoring.unscored_sql("m")} THEN 1 ELSE 0 END),0) AS unscored,
				\\       -- the sessions the fill estimated (Scoring.fill_load) and their load
				\\       COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN 1 ELSE 0 END),0) AS imputed,
				\\       CAST(COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN m.tss ELSE 0 END),0) AS REAL) AS imputed_load
				\\FROM activities a
				\\LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\LEFT JOIN activity_intensity ai ON ai.activity_id = a.id
				\\LEFT JOIN streams s ON s.activity_id = a.id
				\\WHERE a.start_local >= :cutoff
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			row: |cols| |stmt| {
				z1 = Sql.i64("z1")(cols)(stmt)?
				z2 = Sql.i64("z2")(cols)(stmt)?
				z3 = Sql.i64("z3")(cols)(stmt)?
				z4 = Sql.i64("z4")(cols)(stmt)?
				z5 = Sql.i64("z5")(cols)(stmt)?
				load = Sql.f64("load")(cols)(stmt)?
				measured = Sql.f64("measured")(cols)(stmt)?
				easy = Sql.i64("easy")(cols)(stmt)?
				moderate = Sql.i64("moderate")(cols)(stmt)?
				hard = Sql.i64("hard")(cols)(stmt)?
				unjudged = Sql.i64("unjudged")(cols)(stmt)?
				unjudged_s = Sql.i64("unjudged_s")(cols)(stmt)?
				unjudged_sports = List.keep_if(Str.split_on(Sql.str("unjudged_sports")(cols)(stmt)?, ","), |s| !(Str.is_empty(s)))
				sessions = Sql.i64("sessions")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				distance_m = Sql.f64("distance_m")(cols)(stmt)?
				hr_streams = Sql.i64("hr_streams")(cols)(stmt)?
				intensity_streams = Sql.i64("intensity_streams")(cols)(stmt)?
				unscored = Sql.i64("unscored")(cols)(stmt)?
				imputed = Sql.i64("imputed")(cols)(stmt)?
				imputed_load = Sql.f64("imputed_load")(cols)(stmt)?
				Ok({ z1, z2, z3, z4, z5, load, measured, easy, moderate, hard, unjudged, unjudged_s, unjudged_sports, sessions, moving_time, distance_m, hr_streams, intensity_streams, unscored, imputed, imputed_load })
			},
		})

	# activity stats within a half-open [from, to) date window (both are date strings
	# compared against start_local; ISO makes the lexical compare correct). The
	# p_* sums are the activity_intensity view's easy, hard and total split over
	# the activities it marks `polarized`: the same classes and the same
	# population `summary`, `season`, `review` and the window read. `imputed`
	# counts the sessions the fill estimated (Scoring.fill_load) and
	# `imputed_load` the part of load they carry.
	window_stats! : Str, Str, Str => Try({ p_easy : I64, p_hard : I64, p_total : I64, unjudged : I64, unjudged_s : I64, unjudged_sports : List(Str), load : F64, sessions : I64, unscored : I64, imputed : I64, imputed_load : F64 }, _)
	window_stats! = |path, from_str, to_str|
		Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(SUM(CASE WHEN ai.polarized = 1 THEN ai.easy_s ELSE 0 END),0) AS p_easy,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 THEN ai.hard_s ELSE 0 END),0) AS p_hard,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 THEN ai.easy_s + ai.moderate_s + ai.hard_s ELSE 0 END),0) AS p_total,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN 1 ELSE 0 END),0) AS unjudged,
				\\       COALESCE(SUM(CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN COALESCE(a.moving_time, 0) ELSE 0 END),0) AS unjudged_s,
				\\       CAST(COALESCE(group_concat(DISTINCT CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN CAST(a.sport_type AS TEXT) END), '') AS TEXT) AS unjudged_sports,
				\\       CAST(COALESCE(SUM(m.tss),0) AS REAL) AS load, COUNT(*) AS sessions,
				\\       COALESCE(SUM(CASE WHEN ${Scoring.unscored_sql("m")} THEN 1 ELSE 0 END),0) AS unscored,
				\\       COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN 1 ELSE 0 END),0) AS imputed,
				\\       CAST(COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN m.tss ELSE 0 END),0) AS REAL) AS imputed_load
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\LEFT JOIN activity_intensity ai ON ai.activity_id = a.id
				\\WHERE a.start_local >= :from AND a.start_local < :to
			,
			bindings: [{ name: ":from", value: String(from_str) }, { name: ":to", value: String(to_str) }],
			row: |cols| |stmt| {
				p_easy = Sql.i64("p_easy")(cols)(stmt)?
				p_hard = Sql.i64("p_hard")(cols)(stmt)?
				p_total = Sql.i64("p_total")(cols)(stmt)?
				unjudged = Sql.i64("unjudged")(cols)(stmt)?
				unjudged_s = Sql.i64("unjudged_s")(cols)(stmt)?
				unjudged_sports = List.keep_if(Str.split_on(Sql.str("unjudged_sports")(cols)(stmt)?, ","), |s| !(Str.is_empty(s)))
				load = Sql.f64("load")(cols)(stmt)?
				sessions = Sql.i64("sessions")(cols)(stmt)?
				unscored = Sql.i64("unscored")(cols)(stmt)?
				imputed = Sql.i64("imputed")(cols)(stmt)?
				imputed_load = Sql.f64("imputed_load")(cols)(stmt)?
				Ok({ p_easy, p_hard, p_total, unjudged, unjudged_s, unjudged_sports, load, sessions, unscored, imputed, imputed_load })
			},
		})

	# the sport families of the sessions the fill estimated
	# (Scoring.fill_load) within a half-open [from, to) date window, which
	# name what scores one of them (RenderActivity.estimated_lines)
	imputed_sports! : Str, Str, Str => Try(List(Str), _)
	imputed_sports! = |path, from_str, to_str|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT DISTINCT COALESCE(CAST(a.sport_family AS TEXT), '') AS fam
				\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE m.load_model = :imputed AND a.start_local >= :from AND a.start_local < :to
				\\ORDER BY fam
			,
			bindings: [{ name: ":imputed", value: String(Scoring.imputed_load_model) }, { name: ":from", value: String(from_str) }, { name: ":to", value: String(to_str) }],
			rows: Sql.str("fam"),
		})

	# CTL as of a given day (most recent daily_load row on or before it); 0 if none
	ctl_at! : Str, Str => Try(F64, _)
	ctl_at! = |path, day_str|
		match Sql.query!({
			path: Path.utf8(path),
			query: "SELECT ctl AS ctl FROM daily_load WHERE day <= :d ORDER BY day DESC LIMIT 1",
			bindings: [{ name: ":d", value: String(day_str) }],
			row: Sql.f64("ctl"),
		}) {
			Ok(v) => Ok(v)
			Err(NoRowsReturned) => Ok(0.0)
			Err(e) => Err(e)
		}

	# period-over-period: this rolling window vs the one immediately before it
	compare! : Str => Try({}, _)
	compare! = |period| {
		path = Db.open_db!({})?
		if period != "7d" and period != "28d" {
			Output.err_out!("bad_period", "compare 7d | compare 28d (got '${period}')")
		} else {
			days = if (period == "28d") 28 else 7
			match Sql.query!({ path: Path.utf8(path), query: "SELECT COALESCE(CAST(day AS TEXT), '') AS day FROM daily_load ORDER BY day DESC LIMIT 1", bindings: [], row: Sql.str("day") }) {
				Err(NoRowsReturned) => Output.err_out!("no_data", no_series_msg!(path)?)
				Err(e) => Err(e)
				Ok(latest_day) => {
					# PROPAGATE, through the same helper summary_payload! uses on the same anchor
					# (same semantics, not the same statement). Collapsing to epoch day 0 does not
					# fail loudly — it answers: a real 28-day block would come back `has_data: false`,
					# every figure 0, "fitness holding", while `summary` refuses on the same
					# database.
					anchor = canonical_day(latest_day)?
					# AFTER the daily_load anchor, before the windows. After, because `summary` reads
					# its anchor first too, and the two commands must meet the same fault first on
					# the same database (e2e pins the agreement). Before the windows, because an
					# unreadable date removes the row from BOTH windows and the DELTA is what
					# `compare` publishes: one NULLed date can move it across a verdict at exit 0.
					_ = guard_activity_dates!(path)?
					cur_from = Dates.days_to_date_str(anchor - (days - 1))
					cur_to = Dates.days_to_date_str(anchor + 1)
					pri_from = Dates.days_to_date_str(anchor - (2 * days - 1))
					cur = window_stats!(path, cur_from, cur_to)?
					pri = window_stats!(path, pri_from, cur_from)?
					cur_ctl = ctl_at!(path, Dates.days_to_date_str(anchor))?
					pri_ctl = ctl_at!(path, Dates.days_to_date_str(anchor - days))?
					# has_data tells a genuinely empty window (no activities and no accrued
					# fitness) from a real all-easy or zero week, so an empty prior block
					# does not read as a rest week and the delta as a spike.
					# polarization_known is the ambiguous-zero discriminator (ADR 0009) for
					# the two intensity rows, which cover only the activities the
					# activity_intensity view marks `polarized`: an all-zero sum cannot tell
					# "no intensity data" from "no polarized session", so hard_s and
					# easy_pct are measurements only when a polarized activity holds an
					# easy, moderate or hard second. It is not zones_known, which tests
					# hr_samples_total and means "an HR stream existed".
					block = |w, ctl| {
						load: w.load,
						sessions: w.sessions,
						# sessions whose load is no reading; load sums the scored ones
						unscored_sessions: w.unscored,
						# the sessions the fill estimated (Scoring.fill_load) and the part
						# of load they carry
						imputed_sessions: w.imputed,
						imputed_load: w.imputed_load,
						hard_s: w.p_hard,
						easy_pct: (Fmt.shares(w.p_easy, w.p_total - w.p_easy - w.p_hard, w.p_hard)).easy,
						polarization_known: w.p_total > 0,
						# the polarized sessions whose split stands on an unjudged threshold
						# (the activity_intensity view's `unjudged`), which hard_s and
						# easy_pct leave out, and their moving time
						split_unjudged_sessions: w.unjudged,
						split_unjudged_s: w.unjudged_s,
						# their sport types, which the screen names
						split_unjudged_sports: w.unjudged_sports,
						ctl,
						has_data: w.sessions > 0 or ctl > 0.0,
					}
					# where fitness and fatigue started (ADR 0029), labelled under the
					# screen while the seed moves the prior window's closing fitness
					start = Analyze.load_start!(path)?
					note = RenderFitness.seeded_note_on(start, anchor - days)
					estimated_sports = imputed_sports!(path, pri_from, cur_to)?
					Output.out!(
						{ period, current: block(cur, cur_ctl), prior: block(pri, pri_ctl), fitness_start: start },
						|p| RenderFitness.with_note(RenderActivity.compare_screen({ imputed_sports: estimated_sports, period: p.period, window_label: p.period, current: p.current, prior: p.prior }), note),
					)
				}
			}
		}
	}

	# does a row with this id exist? (table is an internal literal, never user input)
	row_exists! : Str, Str, I64 => Try(Bool, _)
	row_exists! = |path, table, id| {
		n = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM ${table} WHERE id = :id",
			bindings: [{ name: ":id", value: Integer(id) }],
			row: Sql.i64("n"),
		})?
		Ok(n > 0)
	}

	# Strength-family activities from the last `strength_missing_window_days` local
	# days that have no stored set rows, newest first. Strava's API never returns a
	# strength log's sets, so these are the sessions a coach still has to import
	# through `stride strength import` (or the athlete has to paste). The family is
	# the same stored `sport_family` gate the set rebuild reads, so a sport counts
	# here exactly when its sets would count anywhere else.
	strength_missing_window_days : I64
	strength_missing_window_days = 30

	strength_without_sets_ids! : Str, I64 => Try(List(I64), _)
	strength_without_sets_ids! = |path, today| {
		cutoff = Dates.days_to_date_str(today - strength_missing_window_days)
		fam = (List.first(Sports.family("strength"))).ok_or("")
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT a.id AS id FROM activities a
				\\WHERE a.sport_family = :fam
				\\  AND a.start_local >= :cutoff
				\\  AND NOT EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id)
				\\ORDER BY ${Dates.rank_ts_sql("a.start_local", Desc)}, a.id DESC
			,
			bindings: [{ name: ":fam", value: String(fam) }, { name: ":cutoff", value: String(cutoff) }],
			rows: Sql.i64("id"),
		})
	}

	# Strength-family activities from the same window whose stored text holds
	# pieces its adapter could not read, newest first, each with those pieces
	# (Analyze.strength_unread_all!). Their sets are missing from tonnage. A
	# pasted line comes in at the next analyze once the description is fixed
	# and synced; a logged set, once the log is imported again, since a stored
	# log wins over the description (Analyze.strength_texts!).
	strength_unread! : Str, I64 => Try(List({ id : I64, lines : List(Str) }), _)
	strength_unread! = |path, today| {
		cutoff = Dates.days_to_date_str(today - strength_missing_window_days)
		fam = (List.first(Sports.family("strength"))).ok_or("")
		recent = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT a.id AS id FROM activities a
				\\WHERE a.sport_family = :fam
				\\  AND a.start_local >= :cutoff
				\\ORDER BY ${Dates.rank_ts_sql("a.start_local", Desc)}, a.id DESC
			,
			bindings: [{ name: ":fam", value: String(fam) }, { name: ":cutoff", value: String(cutoff) }],
			rows: Sql.i64("id"),
		})?
		unread = Analyze.strength_unread_all!(path)?
		Ok(
			List.keep_oks(
				recent,
				|id|
					match List.find_first(unread, |u| u.aid == id) {
						Ok(u) => Ok({ id, lines: u.unread })
						Err(_) => Err(NothingUnread)
					},
			),
		)
	}
	# The daily_load.day guard. BOTH halves — canonical and parseable — because the
	# non-canonical day is the dangerous one: `ORDER BY day DESC` is a string sort,
	# so "2026-3-05" beats every "2026-08-xx" and becomes `latest`.
	# Used by every read of the column that must not ABSORB: the two anchors, the
	# ramp series (a bad day need not BE the anchor — below a canonical day it still
	# slips into the 30-day window and publishes a fabricated ramp under
	# `form_delta_known: true`), and `load_series!`. The predicate is factored into
	# Dates.usable_date_days; what differs per site is which tag it raises.
	canonical_day : Str -> Try(I64, _)
	canonical_day = |d| (Dates.usable_date_days(d)).map_err(|_| BadDailyLoadDay(d))

	# Same rule, different table, so a different tag: an activity date is repaired by
	# re-fetching or deleting the ROW, a daily_load day by rebuilding the table, and the
	# boundary picks the message from the tag. Takes the id rather than inventing one:
	# a message naming only the date does not say which row to repair, and "activity -1"
	# names no row either.
	canonical_activity_day : Str, I64 -> Try(I64, _)
	canonical_activity_day = |d, id| (Dates.usable_date_days(d)).map_err(|_| BadActivityDate(d, id))

	# Today's sessions to ask the athlete about: analyzed, scored on nothing
	# or on less than a rating says (Scoring.rating_wanted_sql), and neither
	# rated, in stride or in Strava, nor declined (`stride rate <id>
	# none`). Only today's, since an effort is told truly on the day it was
	# felt. A session waits until its streams and its detail have been read:
	# the streams may score it, and the detail holds the rating the athlete
	# may have given in Strava, which an answer here would override. A sync
	# stopped by the read limit can hold the one without the other.
	ask_effort! : Str, I64 => Try(List({ id : I64, name : Str, sport : Str, moving_time : I64 }), _)
	ask_effort! = |path, today|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT a.id AS id, COALESCE(CAST(a.name AS TEXT), '') AS name, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport, a.moving_time AS mt
				\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE substr(a.start_local, 1, 10) = :today AND COALESCE(a.moving_time, 0) > 0 AND ${Scoring.rating_wanted_sql("m")}
				\\  AND EXISTS (SELECT 1 FROM streams s WHERE s.activity_id = a.id)
				\\  AND EXISTS (SELECT 1 FROM activity_details d WHERE d.activity_id = a.id)
				\\  AND NOT EXISTS (SELECT 1 FROM session_ratings r WHERE r.activity_id = a.id)
				\\  AND NOT EXISTS (SELECT 1 FROM rating_declined d WHERE d.activity_id = a.id)
				\\ORDER BY a.start_local, a.id
			,
			bindings: [{ name: ":today", value: String(Dates.days_to_date_str(today)) }],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				name = Sql.str("name")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				moving_time = Sql.i64("mt")(cols)(stmt)?
				Ok({ id, name, sport, moving_time })
			},
		})

	# The one body of "latest" activity resolution, shared by `rate latest` and
	# `complete latest`. It returns the id AND the day, because a caller
	# linking a session needs the date and a second query would be a second
	# chance to disagree with this one.
	latest_activity! : Str => Try({ id : I64, day : Str }, _)
	latest_activity! = |path| {
		# "latest" by PARSED day, not string max: `MAX(start_local)` is a byte
		# comparison, so one malformed date outranks every real one, and `rate latest`
		# would attach the rating to that row. That matters most here because it WRITES
		# into `ratings`, one of the two tables prune refuses to
		# touch (human judgment, unrecoverable), and the printed remedy — delete the
		# malformed row — would destroy the rating meant for a different session.
		# Not covered by summary's sweep: `rate!` dispatches straight from main.roc.
		#
		# TWO steps, and the split is the point: Roc GUARDS, SQL RANKS. The guard
		# validates substr(start_local, 1, 19) and the ranker compares the SAME slice —
		# not two lists that must agree. Positions 1..19 are the whole date and time;
		# anything past them cannot reorder rows (a lowercase 'z' in position 20 would
		# outrank an uppercase 'Z' on an identical timestamp).
		# The date half needs Roc (round-trip + year bound), grouped by DAY — grouping
		# by whole timestamp would scale with the number of activities rather than days.
		# The time half is pure comparison and stays in SQL. This calls the shared sweep
		# rather than restating it, so there is one body of the date rule to keep correct.
		_ = Report.guard_activity_dates!(path)?
		# ...and the TIME half. No NULL arm: a NULL start_local is already refused by the
		# date sweep above, so such an arm could never fail. The ORDERING is therefore
		# load-bearing: the date sweep must run before this, or a NULL reaches the
		# decoder as UnexpectedType(Null) — internal_error on a write path.
		bad_time = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT id AS id, COALESCE(substr(CAST(start_local AS TEXT), 11, 9), '') AS t
				\\FROM activities
				\\WHERE NOT (
				\\      length(start_local) >= 19
				\\  AND substr(start_local, 11, 1) = 'T'
				\\  AND substr(start_local, 14, 1) = ':'
				\\  AND substr(start_local, 17, 1) = ':'
				\\  AND substr(start_local, 12, 2) GLOB '[0-9][0-9]'
				\\  AND substr(start_local, 15, 2) GLOB '[0-9][0-9]'
				\\  AND substr(start_local, 18, 2) GLOB '[0-9][0-9]'
				\\  AND CAST(substr(CAST(start_local AS TEXT), 12, 2) AS INTEGER) <= 23
				\\  AND CAST(substr(CAST(start_local AS TEXT), 15, 2) AS INTEGER) <= 59
				\\  AND CAST(substr(CAST(start_local AS TEXT), 18, 2) AS INTEGER) <= 59
				\\)
				\\ORDER BY id LIMIT 1
			,
			bindings: [],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				t = Sql.str("t")(cols)(stmt)?
				Ok({ id, t })
			},
		})?
		# names the component that FAILED, not the one that is fine: for a row whose time
		# is T37 the date half is readable and the time half is not. BadActivityTime's
		# argument is the time COMPONENT — raising `('T37:00:00')` framed as a stored value
		# matches zero rows for anyone who pastes it into a WHERE clause, so the empty
		# case is worded rather than given a fake literal.
		_ = match List.first(bad_time) {
			Ok(r) => Err(BadActivityTime(r.t, r.id))
			Err(_) => Ok({})
		}?
		top = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(MAX(id), 0) AS id FROM activities WHERE substr(start_local, 1, 19) = (SELECT MAX(substr(start_local, 1, 19)) FROM activities)",
			bindings: [],
			row: Sql.i64("id"),
		})?
		id = if (top == 0) (Err(NoActivities)?) else top

		day = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT CAST(substr(start_local, 1, 10) AS TEXT) AS d FROM activities WHERE id = :id",
			bindings: [{ name: ":id", value: Integer(id) }],
			row: Sql.str("d"),
		})?
		Ok({ id, day })
	}

	# Every stored activity date, refused if any is unreadable, naming a row.
	# ONE BODY, so every caller applies the same "canonical and parseable" rule.
	# Its callers reach `rate`, `week`, `compare`, `summary`, `plan` and `stats`.
	# `season` is NOT one: it guards inline over a query grouped by (date,
	# family), so sharing this body would name a different row than its comment
	# promises.
	#
	# CONTRACT FOR CALLERS: a command that reads `daily_load` must guard THAT column
	# first. With both faults present, `analyze` — the daily_load remedy — clears the
	# poisoned day AND surfaces the activity fault in one run; reverse the order and
	# the user meets a second failure nobody warned them about. The fragile holder is
	# `summary`, which holds the order ACROSS TWO FUNCTIONS; only call order and one
	# e2e check pin it.
	#
	# A WHOLE-TABLE sweep rather than a per-query guard because of the failure mode:
	# `compare` and `stats` use the date as a FILTER over an aggregate, and an
	# unreadable date makes the comparison NULL — the row silently LEAVES THE SET.
	# That is an absence, not a fabrication (a verdict computed without the row, an
	# ALL TIME total one short), and a guard on the filtering query cannot catch a
	# row that is already gone.
	guard_activity_dates! : Str => Try({}, _)
	guard_activity_dates! = |path| {
		act_days = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(substr(CAST(start_local AS TEXT), 1, 10), '') AS d, MIN(id) AS example_id
				\\FROM activities GROUP BY d ORDER BY d, example_id
			,
			bindings: [],
			rows: |cols| |stmt| {
				d = Sql.str("d")(cols)(stmt)?
				example_id = Sql.i64("example_id")(cols)(stmt)?
				Ok({ d, example_id })
			},
		})?
		_ = List.map_try(act_days, |r| canonical_activity_day(r.d, r.example_id))?
		Ok({})
	}

	# The sentence a report prints in place of an empty table when the
	# database holds no activity at all: the first run is unfinished, and
	# `stride setup` is the one command that finishes it.
	no_activities_text : Str
	no_activities_text = "no activities yet — run `stride setup`: it connects your Strava account and syncs your history"

	# What an empty report says, on its screen and in its error envelope's
	# message alike: `otherwise`, which names what fills it, while the
	# database holds an activity, and the first-run sentence while it holds
	# none.
	empty_line! : Str, Str => Try(Str, _)
	empty_line! = |path, otherwise| Ok(if (has_activities!(path)?) otherwise else no_activities_text)

	# summary, plan and compare read the load series analyze builds, so an
	# activity on record with no series yet is one `stride analyze` away
	no_series_msg! : Str => Try(Str, _)
	no_series_msg! = |path| empty_line!(path, "nothing analyzed yet — run `stride analyze` to score your activities")

	has_activities! : Str => Try(Bool, _)
	has_activities! = |path| {
		n = Sql.query!({ path: Path.utf8(path), query: "SELECT COUNT(*) AS n FROM activities", bindings: [], row: Sql.i64("n") })?
		Ok(n > 0)
	}

	# ── thresholds and easy training, as Health reads them ─────────────────
	# What Health.row needs for one threshold today: the value scoring uses
	# (Db.sport_ftp! for power, Db.derive_family_threshold_speed! for pace),
	# the test in force, the newest test once it is past its days, and the
	# derivation's window counted (Db.threshold_window!).
	ThresholdInput : { sport : Str, setting : Str, signal : Str, value : F64, test : { value : F64, kind : Str, date : Str }, expired : { kind : Str, date : Str }, window : Health.Window, told : { effort : Str, relation : Str, date : Str }, unjudged : Bool }

	# The thresholds stride scores by, one per population and signal, for every
	# sport trained in the derivation's window: the power of the ride family,
	# the rowing family on an erg and any other population that recorded
	# metered power there, strength-like sports aside (Sports.class), and the
	# pace of every family whose speed scores ahead of heart rate
	# (Sports.speed_scores) on a threshold of its own: an erg's one threshold
	# is its FTP (Sports.erg_paced), so rowing has its power row alone. A
	# family whose pace splits by setting (Sports.pace_splits) has a pace row
	# per pace population (pace_rows), the populations analyze scores by.
	# Busiest first.
	threshold_inputs! : Str, I64 => Try(List(ThresholdInput), _)
	threshold_inputs! = |path, today| {
		cutoff = Dates.days_to_date_str(today - Health.window_days)
		pops = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(${Sports.power_population_sql("a")} AS TEXT) AS pop, CAST(a.sport_family AS TEXT) AS fam, COUNT(*) AS n,
				\\       MAX(CASE WHEN ${Health.metered_sql("a", "m")} THEN 1 ELSE 0 END) AS metered, CAST(COALESCE(GROUP_CONCAT(DISTINCT ${Sports.pace_population_sql("a")}), '') AS TEXT) AS sets
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.start_local >= :cutoff AND COALESCE(a.sport_family, '') <> ''
				\\GROUP BY pop, fam ORDER BY n DESC, pop
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: |cols| |stmt| {
				pop = Sql.str("pop")(cols)(stmt)?
				fam = Sql.str("fam")(cols)(stmt)?
				metered = Sql.i64("metered")(cols)(stmt)?
				sets = Sql.str("sets")(cols)(stmt)?
				Ok({ pop, fam, metered, sets: Str.split_on(sets, ",") })
			},
		})?
		wanted = List.fold(
			pops,
			[],
			|acc, p| {
				power = if ((p.pop == "Ride" or p.pop == "Rowing" or p.metered == 1) and Sports.class(p.fam) == Endurance) [{ sport: p.pop, setting: "", signal: "power" }] else []
				paced = Sports.speed_scores(p.fam) and !(Sports.erg_paced(p.fam))
				at = if (Sports.pace_splits(p.fam)) pace_rows(p.fam, p.sets) else [{ sport: p.fam, setting: "" }]
				pace = if (paced) List.keep_if(List.map(at, |r| { sport: r.sport, setting: r.setting, signal: "pace" }), |w| !(List.any(acc, |a| a.signal == "pace" and a.sport == w.sport and a.setting == w.setting))) else []
				List.concat(acc, List.concat(power, pace))
			},
		)
		List.map_try!(wanted, |w| threshold_input!(path, today, w.sport, w.setting, w.signal))
	}

	# The pace rows of a family whose pace splits by setting, one per pace
	# population (Sports.pace_population) the window holds: its default
	# setting's always, then its other setting's and each type with a
	# population of its own (Sports.own_pace_types) the window's sessions
	# `held`, each named by the word and setting threshold_input! reads.
	pace_rows : Str, List(Str) -> List({ sport : Str, setting : Str })
	pace_rows = |fam, held| {
		at = List.map(Sports.settings(fam), |s| { sport: fam, setting: s, pop: Sports.pace_population(fam, s) })
		own = List.map(List.keep_if(Sports.own_pace_types, |t| Sports.family_head(t) == fam), |t| { sport: t, setting: "", pop: t })
		List.map(List.keep_if(List.concat(at, own), |r| List.first(at).map_ok(|d| d.pop) == Ok(r.pop) or List.contains(held, r.pop)), |r| { sport: r.sport, setting: r.setting })
	}

	expect pace_rows("Run", ["Run@treadmill", "TrailRun"]) == [{ sport: "Run", setting: "outdoor" }, { sport: "Run", setting: "treadmill" }, { sport: "TrailRun", setting: "" }]
	expect pace_rows("Run", ["Run@outdoor"]) == [{ sport: "Run", setting: "outdoor" }]
	expect pace_rows("Swim", ["Swim@open water"]) == [{ sport: "Swim", setting: "pool" }, { sport: "Swim", setting: "open water" }]

	threshold_input! : Str, I64, Str, Str, Str => Try(ThresholdInput, _)
	threshold_input! = |path, today, sport, given, signal| {
		# the setting the row reads, its family's default where none is named
		setting = if (signal == "pace") Db.pace_setting(sport, given) else ""
		value = if (signal == "power") Db.sport_ftp!(path, today, sport)? else Db.derive_family_threshold_speed!(path, today, sport, setting)?
		t = Db.test_in_force_today!(path, today, signal, sport, setting)?
		newest = Db.newest_test!(path, signal, sport, setting)?
		newest_day = (Dates.date_str_to_days(newest.date)) ?? (today + 1)
		expired = if (value <= 0.0 and newest_day < today - Thresholds.test_in_force_days) newest else { kind: "", date: "" }
		owed = Db.threshold_window!(path, today, signal, sport, setting, Strava.stream_owed_sql)?
		# with no Strava account connected the streams owed never arrive, so
		# the sessions waiting on them are counted as an export's
		window = if (Db.strava_connected!(path)?) owed else { ..owed, awaiting: 0, exported: owed.awaiting }
		filling = Db.told_filling!(path, today, signal, sport, setting)?
		told = if (filling.value > 0.0) { effort: Told.describe(filling.words), relation: Told.relation_words(filling.words.relation), date: filling.words.effort_date } else { effort: "", relation: "", date: "" }
		Ok({ sport, setting, signal, value, test: { value: t.value, kind: t.kind, date: t.date }, expired, window, told, unjudged: filling.unjudged })
	}

	threshold_rows : [Metric, Imperial], List(ThresholdInput) -> List(Health.Row)
	threshold_rows = |units, inputs| List.map(inputs, |i| Health.with_told(Health.row(units, { sport: i.sport, setting: i.setting, signal: i.signal, value: i.value, test: i.test, expired: i.expired }, i.window), i.told, i.unjudged))

	# one threshold's row today, for a surface that names a single sport
	threshold_row! : Str, I64, [Metric, Imperial], Str, Str, Str => Try(Health.Row, _)
	threshold_row! = |path, today, units, sport, setting, signal| {
		i = threshold_input!(path, today, sport, setting, signal)?
		Ok(Health.with_told(Health.row(units, { sport: i.sport, setting: i.setting, signal: i.signal, value: i.value, test: i.test, expired: i.expired }, i.window), i.told, i.unjudged))
	}

	# The steady sessions every efficiency and durability reading takes:
	# those the activity_intensity view splits and does not call hard, of at
	# least 20 minutes (a split read against an unjudged threshold is not known, so
	# neither is whether its session was steady), in the ride, run, rowing and swim families, from `cutoff` on,
	# narrowed by `filter` (a fragment on `a`, the activities row, with its
	# bindings), each with its day number and its working stretches' speed a
	# heartbeat (WorkRest), which a run's efficiency reads. A session whose
	# date cannot be read is left out here and counted by doctor's DATA area.
	steady_sessions! : Str, Str, { frag : Str, binds : List({ name : Str, value : [Null, Real(F64), Integer(I64), String(Str), Bytes(List(U8))] }) } => Try(List(Health.Steady), _)
	steady_sessions! = |path, cutoff, filter| {
		rows : List({ row : Progress.ProgressRow, place : Str, work : Health.WorkBeat })
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(a.name AS TEXT), '') AS name, a.id AS id, COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS date, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       CAST(COALESCE(a.distance, 0) AS REAL) AS distance_m, COALESCE(a.moving_time, 0) AS moving_time,
				\\       CAST(COALESCE(m.normalized_power, 0) AS REAL) AS np_w, CAST(COALESCE(a.avg_hr, 0) AS REAL) AS avg_hr,
				\\       CAST(COALESCE(ah.avg_hr_scored, 0) AS REAL) AS avg_hr_scored,
				\\       COALESCE(CAST(m.np_source AS TEXT), '') AS np_source,
				\\       CAST(COALESCE(m.decoupling_pct, 0) AS REAL) AS decoupling_pct,
				\\       CASE WHEN m.decoupling_pct IS NULL THEN 0 ELSE 1 END AS decoupling_known,
				\\       CAST(COALESCE(m.work_speed, 0) AS REAL) AS work_speed, CAST(COALESCE(m.work_hr, 0) AS REAL) AS work_hr,
				\\       CASE WHEN m.work_speed IS NULL OR m.work_hr IS NULL THEN 0 ELSE 1 END AS work_known,
				\\       CAST(${Sports.place_sql("a")} AS TEXT) AS place
				\\FROM activities a
				\\JOIN activity_metrics m ON m.activity_id = a.id
				\\JOIN activity_intensity ai ON ai.activity_id = a.id
				\\LEFT JOIN activity_hr ah ON ah.activity_id = a.id
				\\WHERE a.start_local >= :cutoff AND COALESCE(ai.hard_session, 0) = 0 AND ai.split_by <> 'unjudged' AND COALESCE(a.moving_time, 0) >= 1200${filter.frag}
				\\  AND a.sport_family IN ('Ride', 'Run', 'Rowing', 'Swim')
				\\ORDER BY a.start_local, a.id
			,
			bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], filter.binds),
			rows: |cols| |stmt| {
				name = Sql.str("name")(cols)(stmt)?
				row_id = Sql.i64("id")(cols)(stmt)?
				row_date = Sql.str("date")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				distance_m = Sql.f64("distance_m")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				np_w = Sql.f64("np_w")(cols)(stmt)?
				avg_hr = Sql.f64("avg_hr")(cols)(stmt)?
				avg_hr_scored = Sql.f64("avg_hr_scored")(cols)(stmt)?
				np_source = Sql.str("np_source")(cols)(stmt)?
				dpct = Sql.f64("decoupling_pct")(cols)(stmt)?
				dknown = Sql.i64("decoupling_known")(cols)(stmt)?
				place = Sql.str("place")(cols)(stmt)?
				work_speed = Sql.f64("work_speed")(cols)(stmt)?
				work_hr = Sql.f64("work_hr")(cols)(stmt)?
				work_known = Sql.i64("work_known")(cols)(stmt)?
				Ok({ row: { name, date: row_date, sport, distance_m, moving_time, np_w, avg_hr, avg_hr_scored, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source, decoupling_pct: dpct, decoupling_known: dknown == 1, id: row_id }, place, work: Health.work_beat({ speed: work_speed, hr: work_hr, known: work_known == 1 }) })
			},
		})?
		dated = List.keep_oks(rows, |r| (Dates.date_str_to_days(r.row.date)).map_ok(|day| { day, row: r.row, place: r.place, work: r.work }))
		Ok(dated)
	}

	# The markers an athlete's easy training carries (Health), over the last
	# Health.marker_days: the efficiency trend and durability read the steady
	# sessions (steady_sessions!), a ride's efficiency from its power alone,
	# since a rider's speed follows the terrain; when neither has a reading,
	# every sport's steady sessions say why (Health.steady_cause). The work
	# share reads every session of those families, and of walking and
	# hiking, whose share of work is told (WorkRest), with whether it was
	# scored against a threshold, an FTP or a threshold pace, which
	# Health.work_share judges the athlete by.
	Markers : { efficiency : Health.Efficiency, durability : Health.Durability, zone_check : Health.ZoneCheck, work_share : Health.WorkShare }

	markers! : Str, I64 => Try({ emitted : Markers, unjudged_sports : List(Str) }, _)
	markers! = |path, today| {
		cutoff = Dates.days_to_date_str(today - Health.marker_days)
		dated = steady_sessions!(path, cutoff, { frag: "", binds: [] })?
		steady = List.keep_if(dated, |s| Sports.canonical(s.row.sport) != "Ride" or Progress.lens_score(Ef, s.row).is_ok())
		# the sessions with a stored drift, longest first and the later of two
		# equally long first, read one at a time until one held its output
		# (Health.durability picks the longest that did)
		readings = List.sort_with(
			List.keep_if(dated, |s| s.row.decoupling_known),
			|a, b|
				if (a.row.moving_time > b.row.moving_time) Before
				else if (a.row.moving_time < b.row.moving_time) After
				else if (a.day > b.day) Before
				else if (a.day < b.day) After
				else Same,
		)
		drifts = held_drifts!(path, List.map(readings, |s| s.row), [])?
		zi = zone_inputs!(path)?
		bounds = if (zi.set) zi.global else []
		maxima = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(max_hr AS REAL) AS m FROM activities WHERE max_hr IS NOT NULL AND start_local >= :cutoff",
			bindings: [{ name: ":cutoff", value: String(Dates.days_to_date_str(today - 365)) }],
			rows: Sql.f64("m"),
		})?
		in_z4 = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.start_local >= :cutoff AND COALESCE(m.z4_s, 0) + COALESCE(m.z5_s, 0) > 0",
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			row: Sql.i64("n"),
		})?
		worked = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS date, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       CAST(${Sports.place_sql("a")} AS TEXT) AS place,
				\\       COALESCE(m.work_s, 0) AS work_s, COALESCE(m.work_s, 0) + COALESCE(m.rest_s, 0) AS read_s, COALESCE(m.work_longest_s, 0) AS longest_s,
				\\       CASE WHEN COALESCE(m.ftp_used, 0) > 0 OR COALESCE(m.threshold_pace_used, 0) > 0 THEN 1 ELSE 0 END AS scored
				\\FROM activities a
				\\JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.start_local >= :cutoff AND m.work_s IS NOT NULL
				\\  AND a.sport_family IN (${WorkShare.read_families_sql})
				\\ORDER BY a.start_local, a.id
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: |cols| |stmt| {
				date = Sql.str("date")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				place = Sql.str("place")(cols)(stmt)?
				working_s = Sql.i64("work_s")(cols)(stmt)?
				read_s = Sql.i64("read_s")(cols)(stmt)?
				longest_s = Sql.i64("longest_s")(cols)(stmt)?
				scored = Sql.i64("scored")(cols)(stmt)?
				Ok({ date, sport, place, working_s, read_s, longest_s, scored: scored == 1 })
			},
		})?
		work_sessions = List.keep_oks(worked, |w| (Dates.date_str_to_days(w.date)).map_ok(|day| { day, date: w.date, sport: w.sport, place: w.place, working_s: w.working_s, read_s: w.read_s, longest_s: w.longest_s, scored: w.scored }))
		# every sport's steady sessions of the window, those the markers read
		# and those they do not, and beside them the sessions of 20 minutes or
		# more whose split stands on an unjudged threshold, for why neither marker
		# has a reading (Health.steady_cause)
		census = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(x.sport AS TEXT), '') AS sport, SUM(1 - x.uj) AS n, SUM(x.hr * (1 - x.uj)) AS with_hr, SUM(x.out * (1 - x.uj)) AS with_output, SUM(x.hr * x.out * (1 - x.uj)) AS with_both, SUM(x.uj) AS unjudged
				\\FROM (SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\             CASE WHEN ${Metrics.usable_hr_sql("a.avg_hr", "COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0)")} THEN 1 ELSE 0 END AS hr,
				\\             CASE WHEN COALESCE(m.normalized_power, 0) > 0 OR (COALESCE(a.sport_family, '') <> 'Ride' AND COALESCE(a.distance, 0) > 0) THEN 1 ELSE 0 END AS out,
				\\             CASE WHEN COALESCE(ai.split_by, '') = 'unjudged' THEN 1 ELSE 0 END AS uj
				\\      FROM activities a
				\\      JOIN activity_metrics m ON m.activity_id = a.id
				\\      LEFT JOIN activity_intensity ai ON ai.activity_id = a.id
				\\      WHERE a.start_local >= :cutoff AND COALESCE(ai.hard_session, 0) = 0 AND COALESCE(a.moving_time, 0) >= 1200) x
				\\GROUP BY x.sport ORDER BY n DESC, x.sport
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				sessions = Sql.i64("n")(cols)(stmt)?
				with_hr = Sql.i64("with_hr")(cols)(stmt)?
				with_output = Sql.i64("with_output")(cols)(stmt)?
				with_both = Sql.i64("with_both")(cols)(stmt)?
				unjudged = Sql.i64("unjudged")(cols)(stmt)?
				Ok({ sport, sessions, with_hr, with_output, with_both, unjudged })
			},
		})?
		basis = Health.zone_basis(bounds, { lthr: zi.lthr, age: zi.age })
		Ok({
			emitted: {
				efficiency: Health.efficiency_marker(Health.efficiency(steady, today), census),
				durability: Health.durability_marker(Health.durability(drifts), census),
				zone_check: Health.zone_check({ bounds, basis, maxima, sessions_in_z4: in_z4, age: zi.age }),
				work_share: Health.work_share(work_sessions, today),
			},
			unjudged_sports: Health.unjudged_sports(census),
		})
	}

	# Where the zones that split each session by heart rate since `cutoff`
	# came from, sport by sport, as analyze split them (core ZoneSource): the
	# inputs zone_inputs! reads, and the sport types of the sessions the
	# hr_split_sessions view holds, so a window with no heart-rate split
	# estimates nothing.
	zone_estimate! : Str, Str => Try(ZoneSource.Estimate, _)
	zone_estimate! = |path, cutoff| {
		z = zone_inputs!(path)?
		sports = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT DISTINCT CAST(sport_type AS TEXT) AS s FROM hr_split_sessions WHERE day >= :cutoff ORDER BY s",
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: Sql.str("s"),
		})?
		Ok(if (z.set) ZoneSource.estimate(z.global, z.overrides, sports, { lthr: z.lthr, age: z.age }) else ZoneSource.none)
	}

	# What the zones that judge `sport`'s sessions were estimated from, in
	# words (ZoneSource.estimate_words): an age formula, or one heart rate
	# given at setup; "" when they rest on a measured threshold heart rate,
	# were set by hand or are not set. A critical power or speed fit's
	# heart-rate lines sit where these zones put them, so the reason an
	# absent fit gives names it (RenderFitness.fit_reason).
	fit_zone_words! : Str, Str => Try(Str, _)
	fit_zone_words! = |path, sport| {
		z = zone_inputs!(path)?
		Ok(if (z.set) ZoneSource.estimate_words(ZoneSource.of(ZoneSource.bounds_for(z.global, z.overrides, sport), { lthr: z.lthr, age: z.age })) else "")
	}

	# The inputs core ZoneSource reads the zones' source from, off the views
	# the window reads them from too: whether the global ceilings are set,
	# the ceilings to the beat and the configured age (hr_zone_config), each
	# sport's own keys (hr_zone_overrides) and the tt30 tests' threshold
	# heart rates (hr_zone_tests).
	zone_inputs! : Str => Try({ set : Bool, global : List(I64), overrides : List(ZoneSource.Override), lthr : List(I64), age : I64 }, _)
	zone_inputs! = |path| {
		global = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT zones_set, CAST(z1_max AS REAL) AS z1, CAST(z2_max AS REAL) AS z2, CAST(z3_max AS REAL) AS z3, CAST(z4_max AS REAL) AS z4, CAST(age AS INTEGER) AS age FROM hr_zone_config",
			bindings: [],
			row: |cols| |stmt| {
				set = Sql.i64("zones_set")(cols)(stmt)?
				z1 = Sql.f64("z1")(cols)(stmt)?
				z2 = Sql.f64("z2")(cols)(stmt)?
				z3 = Sql.f64("z3")(cols)(stmt)?
				z4 = Sql.f64("z4")(cols)(stmt)?
				age = Sql.i64("age")(cols)(stmt)?
				Ok({ set, bounds: List.map([z1, z2, z3, z4], |z| (z.round_to_i64_try()).ok_or(0)), age })
			},
		})?
		overrides = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(zone AS INTEGER) AS n, CAST(sport AS TEXT) AS sport, CAST(ceiling AS INTEGER) AS v FROM hr_zone_overrides",
			bindings: [],
			rows: |cols| |stmt| {
				n = Sql.i64("n")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				v = Sql.i64("v")(cols)(stmt)?
				Ok({ n, sport, v })
			},
		})?
		lthr = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(threshold_hr AS INTEGER) AS v FROM hr_zone_tests",
			bindings: [],
			rows: Sql.i64("v"),
		})?
		Ok({ set: global.set == 1, global: global.bounds, overrides, lthr, age: global.age })
	}

	# Each session's drift and output change as the durability marker reads
	# them (Analyze.durability_halves!, from its stored streams, after its
	# warm-up), in the order given, up to and including the first whose output
	# held.
	held_drifts! : Str, List(Progress.ProgressRow), List(Health.DriftSession) => Try(List(Health.DriftSession), _)
	held_drifts! = |path, rows, acc|
		match rows {
			[] => Ok(acc)
			[r, .. as rest] => {
				halves = Analyze.durability_halves!(path, r.id)?
				d =
					match halves {
						Known(h) => { date: r.date, sport: r.sport, moving_time: r.moving_time, drift_pct: h.drift_pct, output_change_pct: h.output_change_pct, output_known: Bool.True }
						Unknown => { date: r.date, sport: r.sport, moving_time: r.moving_time, drift_pct: 0.0, output_change_pct: 0.0, output_known: Bool.False }
					}
				read = List.append(acc, d)
				if (Health.output_held(d)) Ok(read) else held_drifts!(path, rest, read)
			}
		}

	# the whole-athlete report: form, 7d/28d zone split + polarization, derived FTP, per-sport 28d
	# `due!` answers whether a new test is due for a threshold row
	# (ReportHealth.test_due!, which main hands in, since its fits sit above
	# this module)
	summary! : (Str, I64, Health.Row => Try(Health.TestDue, _)) => Try({}, _)
	summary! = |due!| {
		path = Db.open_db!({})?
		# Resolved beside the payload, not inside the renderer: the JSON half of this
		# command must stay SI whatever `units` says, so the setting is applied only to
		# the human closure below.
		units = Db.units!(path)?
		match Analyze.load_zone_config!(path) {
			Err(MissingConfig) => Output.missing_config!(!(Db.export_only!(path)?))
			Err(other) => Err(other)
			Ok(zb) =>
				match summary_payload!(path, Db.resolve_time_mode!(path), zb, due!) {
					Err(NoDataYet) => Output.err_out!("no_data", no_series_msg!(path)?)
					Err(e) => Err(e)
					Ok(payload) => Output.out!(payload, |p| RenderFitness.summary_screen(units, p))
				}
		}
	}
	# The hard-day block of summary_payload!, as its own function. It is the one
	# self-contained stretch in that function -- three inputs, one record out, and
	# nothing downstream re-reads an intermediate. `hard_expr` stays inside: it is SQL
	# text used twice here and nowhere else, and returning it would put a query
	# fragment in a payload record.
	hard_day_stats! = |path, anchor, cutoff28| {
		# most recent day with a real hard stimulus (5+ hard minutes); '' = never.
		# ONE hard-session predicate, the activity_intensity view's `hard_session`,
		# read from its split: HR Z4+Z5 when the session's HR stream is
		# representative, the power or pace split otherwise, so a power ride
		# recorded with a dead strap still counts.
		# MAX(substr(...)) is a STRING max reaching the payload with no Roc-side parse,
		# so a malformed start_local would ship verbatim into a date field — covered by the
		# all-time sweep below, NOT by anything in this query (this one has no cutoff).
		hard_expr = "COALESCE(ai.hard_session, 0) = 1"
		last_hard = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(MAX(substr(CAST(a.start_local AS TEXT), 1, 10)), '') AS d
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\JOIN activity_intensity ai ON ai.activity_id = a.id
				\\WHERE ${hard_expr}
			,
			bindings: [],
			row: Sql.str("d"),
		})?
		# stimulus features: counts, spacing and windowed loads the coach would
		# otherwise re-derive — measurements only, never judgments.
		# ONE sweep over every activity date, before any read below. A per-query guard
		# would name the wrong row (MIN(a.id) inside a GROUP BY names the lowest id IN
		# THE GROUP, not the row whose date is the MAX), and the sweep also covers the
		# two string MAXes with no parse to hang a guard on: `last_hard` is all-time, so
		# a cutoff-scoped guard cannot see a malformed hard session older than the
		# window, and `sports_28d.last_date` has no hard_expr at all.
		_ = guard_activity_dates!(path)?
		hard_days = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS d,
				\\       -- carried so a refused date can name a row, as everywhere else in
				\\       -- #243. MIN because DISTINCT on the date collapses several
				\\       -- activities onto one day and the id has to be reproducible;
				\\       -- ORDER BY makes "first" a stated property rather than SQLite's.
				\\       MIN(a.id) AS example_id
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\JOIN activity_intensity ai ON ai.activity_id = a.id
				\\WHERE ${hard_expr} AND a.start_local >= :cutoff
				\\GROUP BY d ORDER BY d, example_id
			,
			bindings: [{ name: ":cutoff", value: String(cutoff28) }],
			rows: |cols| |stmt| {
				d = Sql.str("d")(cols)(stmt)?
				example_id = Sql.i64("example_id")(cols)(stmt)?
				Ok({ d, example_id })
			},
		})?
		# PROPAGATE, on the same rule and for the same reason as the daily_load reads
		# above — every activity date this fold parses goes through it.
		# `keep_oks` would do both jobs badly: it drops an unparseable date SILENTLY and
		# ACCEPTS a non-canonical one, so the fold would under-count and mis-date, and a
		# fabricated days_since_last would ship under days_since_known: true.
		hard_day_nums = List.map_try(hard_days, |r| canonical_activity_day(r.d, r.example_id))?
		# Str has no ordering — count on parsed day numbers, same anchor math
		hard_d14 = List.len(List.keep_if(hard_day_nums, |d| d >= anchor - 13))
		spacing = Progress.median_gap_days(hard_day_nums)
		days_since_hard =
			match List.sort_with(hard_day_nums, |a, b| if (a > b) Before else if (a < b) After else Same) {
				[newest_hard, ..] => Known(anchor - newest_hard)
				[] => Unknown
			}
		# ANNOTATED Bools: this payload is encode-only, and a bare tag would
		# serialize as the STRING "True" rather than a JSON bool (pinned in e2e)
		spacing_known_b : Bool
		spacing_known_b = match spacing {
			Known(_) => True
			Unknown => False
		}
		days_since_known_b : Bool
		days_since_known_b = match days_since_hard {
			Known(_) => True
			Unknown => False
		}
		# the sessions of each window whose split stands on an unjudged
		# threshold (the view's `unjudged`): no hard session, and not known to
		# be an easy one, so while any is in a window its hard days are a floor
		unjudged = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(SUM(CASE WHEN a.start_local >= :c14 THEN 1 ELSE 0 END), 0) AS n14, COUNT(*) AS n28 FROM activities a JOIN activity_intensity ai ON ai.activity_id = a.id WHERE ai.split_by = 'unjudged' AND a.start_local >= :c28",
			bindings: [{ name: ":c14", value: String(Dates.days_to_date_str(anchor - 13)) }, { name: ":c28", value: String(cutoff28) }],
			row: |cols| |stmt| {
				n14 = Sql.i64("n14")(cols)(stmt)?
				n28 = Sql.i64("n28")(cols)(stmt)?
				Ok({ n14, n28 })
			},
		})?
		Ok({ last_hard, d14: hard_d14, d28: (List.len(hard_day_nums)).to_i64_wrap(), spacing, days_since: days_since_hard, spacing_known: spacing_known_b, days_since_known: days_since_known_b, unjudged_d14: unjudged.n14, unjudged_d28: unjudged.n28 })
	}

	summary_payload! = |path, mode, zb, due!| {
		# empty daily_load (nothing analyzed yet) is a clean "no data" state, not an
		# error to blow up on — map NoRowsReturned to a tag the callers turn into a
		# friendly message instead of leaking a raw SQLite error to the user.
		latest =
			match Sql.query!({
				path: Path.utf8(path),
				query: "SELECT COALESCE(CAST(day AS TEXT), '') AS day, ctl AS ctl, atl AS atl, tsb AS tsb FROM daily_load ORDER BY day DESC LIMIT 1",
				bindings: [],
				row: |cols| |stmt| {
					day = Sql.str("day")(cols)(stmt)?
					ctl = Sql.f64("ctl")(cols)(stmt)?
					atl = Sql.f64("atl")(cols)(stmt)?
					tsb = Sql.f64("tsb")(cols)(stmt)?
					Ok({ day, ctl, atl, tsb })
				},
			}) {
				Ok(v) => Ok(v)
				Err(NoRowsReturned) => Err(NoDataYet)
				Err(e) => Err(e)
			}?
		# PROPAGATE a bad anchor day, exactly as the ramp rows below do — the same guard,
		# applied to the value those rows are compared AGAINST. Defaulting to epoch day 0
		# here is worse than for a row: this one binding drives every cutoff, the ramp
		# window, form_delta_7d and days_in_band. A junk `day` sorts to the top of
		# `ORDER BY day DESC` (string sort), becomes `latest`, and then either lands the
		# cutoffs in the far future (every window returns nothing, and summary prints a
		# confident all-zero report) or in 1969 (every "last 28 days" window silently
		# becomes all-time). Both exit 0 with nothing flagged.
		anchor = canonical_day(latest.day)?
		# Inclusive >= cutoffs: today plus 27/59 prior days are true 28/60-day windows.
		cutoff28 = Dates.days_to_date_str(anchor - 27)
		cutoff60 = Dates.days_to_date_str(anchor - 59)
		# the estimate's window is the one scoring and the plan derive by: the 60
		# days before the anchor (Db.derive_sport_ftp! and period_ftp_sql both
		# reach back `-60 days`), one day wider than the inclusive display windows
		cutoff_ftp = Dates.days_to_date_str(anchor - 60)

		zsum = zone_sum!(path, cutoff28)?

		# the RIDE family's population, same as pz — a global cross-sport MAX
		# equals the ride max only while no other family out-rows it
		best20_row = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT CAST(COALESCE(MAX(m.best_20min_w),0) AS REAL) AS b FROM activity_metrics m
				\\JOIN activities a ON a.id = m.activity_id
				\\WHERE a.sport_family = :fam AND a.start_local >= :cutoff
			,
			bindings: [{ name: ":fam", value: String(Sports.canonical("Ride")) }, { name: ":cutoff", value: String(cutoff60) }],
			row: Sql.f64("b"),
		})?

		# the best the ESTIMATE stands on: the same window, but only once two
		# sessions of the family carry a best there and the window holds threshold
		# evidence (Thresholds.threshold_evidence_sql), the rules scoring uses, so a
		# lone ride, or a family ridden only easily, reports its measured best and
		# an estimate of 0
		ftp_best_row = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT CAST(COALESCE(CASE WHEN COUNT(NULLIF(m.best_20min_w, 0)) >= 2 AND ${Thresholds.threshold_evidence_sql("m.best_20min_w", "m.best_20min_z4_s")} THEN MAX(m.best_20min_w) END, 0) AS REAL) AS b FROM activity_metrics m
				\\JOIN activities a ON a.id = m.activity_id
				\\WHERE a.sport_family = :fam AND a.start_local >= :cutoff
			,
			bindings: [{ name: ":fam", value: String(Sports.canonical("Ride")) }, { name: ":cutoff", value: String(cutoff_ftp) }],
			row: Sql.f64("b"),
		})?
		# a marked ride test in force raises the estimate (ADR 0020), the rule
		# scoring applies through period_ftp_sql
		ride_test = Db.test_in_force_today!(path, Db.today_days!(mode), "power", Sports.canonical("Ride"), "")?
		derived_ftp = Thresholds.ftp_from_best_20min(ftp_best_row)
		ride_test_known : Bool
		ride_test_known = ride_test.value > 0.0
		# a told ride effort sets the estimate where neither a test nor a
		# derivation heart rate judged sets it and no unjudged derivation
		# stands above it (ADR 0032, Db.told_filling!)
		ride_told = Db.told_filling!(path, Db.today_days!(mode), "power", Sports.canonical("Ride"), "")?
		ride_measured = Thresholds.threshold_with_test(derived_ftp, ride_test.value)
		ride_from_told = ride_told.value > 0.0
		# where the sessions behind the estimate were recorded, indoors or out, over
		# the estimate's own window (Db.ftp_setting!)
		ride_setting = Db.ftp_setting!(path, Sports.canonical("Ride"), cutoff_ftp, Thresholds.threshold_with_test(derived_ftp, ride_test.value), if (Thresholds.test_sets_threshold(ride_test.value, derived_ftp)) ride_test.activity_id else 0)?

		sports = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS sport, COUNT(*) AS sessions, CAST(COALESCE(SUM(m.tss),0) AS REAL) AS load,
				\\       COALESCE(SUM(a.moving_time),0) AS moving_time, CAST(COALESCE(SUM(a.distance),0) AS REAL) AS distance_m,
				\\       COALESCE(MAX(substr(CAST(a.start_local AS TEXT), 1, 10)), '') AS last_date,
				\\       COALESCE(SUM(CASE WHEN ${Scoring.unscored_sql("m")} THEN 1 ELSE 0 END),0) AS unscored_sessions,
				\\       COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN 1 ELSE 0 END),0) AS imputed_sessions,
				\\       COALESCE(CAST(MAX(${Thresholds.unscored_reason_sql("a", "m")}) AS TEXT), '') AS unscored_reason_code
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.start_local >= :cutoff
				\\GROUP BY a.sport_type ORDER BY load DESC, a.sport_type
			,
			bindings: [{ name: ":cutoff", value: String(cutoff28) }],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				sessions = Sql.i64("sessions")(cols)(stmt)?
				load = Sql.f64("load")(cols)(stmt)?
				moving_time = Sql.i64("moving_time")(cols)(stmt)?
				distance_m = Sql.f64("distance_m")(cols)(stmt)?
				# when this sport was last seen — '' can't happen inside the
				# window filter, but COALESCE keeps the decoder total
				last_date = Sql.str("last_date")(cols)(stmt)?
				unscored_sessions = Sql.i64("unscored_sessions")(cols)(stmt)?
				unscored_reason_code = Sql.str("unscored_reason_code")(cols)(stmt)?
				imputed_sessions = Sql.i64("imputed_sessions")(cols)(stmt)?
				Ok({ sport, sessions, load, moving_time, distance_m, last_date, unscored_sessions, unscored_reason_code, imputed_sessions })
			},
		})?

		cutoff7 = Dates.days_to_date_str(anchor - 6)
		zsum7 = zone_sum!(path, cutoff7)?
		# Confidence coverage per window: 7d and 28d speak for the load
		# numbers beside them; 90d spans two CTL time constants, so it is the
		# honest provenance for CTL/ATL/TSB. The percentages share out the
		# load, sum to exactly 100 (Scoring.coverage_pcts), and known=false
		# marks a window with no load: 0/0/0 with known true would claim a
		# measurement nobody took (ADR 0009). An unscored session carries no
		# load, so the tiers also count sessions and moving time, the
		# unscored ones included (Scoring.tally).
		cutoff90 = Dates.days_to_date_str(anchor - 89)
		cov_block! = |cutoff| {
			c = coverage_sums!(path, cutoff)?
			t = Scoring.tally(coverage_rows!(path, cutoff)?)
			pcts = Scoring.coverage_pcts(c.high, c.medium, c.low)
			known : Bool
			known = c.high + c.medium + c.low > 0.0
			Ok({ high_pct: pcts.high_pct, medium_pct: pcts.medium_pct, low_pct: pcts.low_pct, known, sessions: t.sessions, moving_time: t.moving_time, high: t.high, medium: t.medium, low: t.low, estimated: t.estimated, unscored: t.unscored })
		}
		cov7 = cov_block!(cutoff7)?
		cov28 = cov_block!(cutoff28)?
		cov90 = cov_block!(cutoff90)?
		# fitness and fatigue per sport family on the anchor day, each family
		# walked over its own load alone (the families `load` reports), for
		# every family with load in the same 90 days the form coverage spans,
		# and the families trained only before them as one remainder, so the
		# parts sum to the overall fitness and fatigue. Form stays the
		# combined series' alone. Every walk starts where the combined series
		# started (load_start!).
		start = Analyze.load_start!(path)?
		standing = Fitness.family_standing(opening_of(start), family_loads(family_load_rows!(path)?), anchor - 89, anchor)
		family_fitness = List.map(
			standing.families,
			|f| { family: f.family, ctl: f.ctl, atl: f.atl, last_date: Dates.days_to_date_str(f.last_day) },
		)
		earlier_sports = standing.earlier

		pending = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM planned_sessions WHERE COALESCE(status, 'open') = 'open'",
			bindings: [],
			row: Sql.i64("n"),
		})?

		hd = hard_day_stats!(path, anchor, cutoff28)?
		last_hard = hd.last_hard
		hard_d14 = hd.d14
		spacing = hd.spacing
		days_since_hard = hd.days_since
		spacing_known_b : Bool
		spacing_known_b = hd.spacing_known
		days_since_known_b : Bool
		days_since_known_b = hd.days_since_known
		# windowed loads + prior windows of the SAME length, deltas raw. The
		# prior-7d window is [-13..-7] and prior-28d is [-55..-28]: adjacent,
		# non-overlapping, same width — the delta compares like with like.
		loadw = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT CAST(COALESCE(SUM(CASE WHEN a.start_local >= :c90 THEN m.tss ELSE 0 END),0) AS REAL) AS d90,
				\\       CAST(COALESCE(SUM(CASE WHEN a.start_local >= :p7lo AND a.start_local < :c7 THEN m.tss ELSE 0 END),0) AS REAL) AS p7,
				\\       CAST(COALESCE(SUM(CASE WHEN a.start_local >= :p28lo AND a.start_local < :c28 THEN m.tss ELSE 0 END),0) AS REAL) AS p28
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
			,
			bindings: [
				{ name: ":c90", value: String(Dates.days_to_date_str(anchor - 89)) },
				{ name: ":p7lo", value: String(Dates.days_to_date_str(anchor - 13)) },
				{ name: ":c7", value: String(cutoff7) },
				{ name: ":p28lo", value: String(Dates.days_to_date_str(anchor - 55)) },
				{ name: ":c28", value: String(cutoff28) },
			],
			row: |cols| |stmt| {
				d90 = Sql.f64("d90")(cols)(stmt)?
				p7 = Sql.f64("p7")(cols)(stmt)?
				p28 = Sql.f64("p28")(cols)(stmt)?
				Ok({ d90, p7, p28 })
			},
		})?
		# threshold trajectory: the ride-family best-20-min of the PRIOR 60-day
		# window ([-119..-60]) beside the current one — the delta says which way
		# the demonstrated ceiling moved; known=false when the prior window has
		# no power (a delta against nothing is not 0, ADR 0009)
		prior_best20 = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT CAST(COALESCE(MAX(m.best_20min_w),0) AS REAL) AS b,
				\\       CASE WHEN MAX(m.best_20min_w) IS NULL THEN 0 ELSE 1 END AS bk
				\\FROM activity_metrics m
				\\JOIN activities a ON a.id = m.activity_id
				\\WHERE a.sport_family = :fam AND a.start_local >= :lo AND a.start_local < :hi
			,
			bindings: [
				{ name: ":fam", value: String(Sports.canonical("Ride")) },
				{ name: ":lo", value: String(Dates.days_to_date_str(anchor - 119)) },
				{ name: ":hi", value: String(cutoff60) },
			],
			row: |cols| |stmt| {
				b = Sql.f64("b")(cols)(stmt)?
				bk = Sql.i64("bk")(cols)(stmt)?
				Ok({ b, bk })
			},
		})?
		# flag decodes the stored NULL, never the magnitude (ADR 0009)
		prior_b20_known_b : Bool
		prior_b20_known_b = prior_best20.bk != 0

		# polarization covers the activities the view marks `polarized`, split by
		# the activity_intensity view: HR zones (easy Z1-Z2, moderate Z3, hard
		# Z4-Z5) for a session with a representative HR stream, else its power or
		# pace split. A session whose split stands on an unjudged threshold holds no
		# class (the view's `unjudged`), so the shares cover the rest, and
		# split_unjudged_sessions and split_unjudged_s say what they leave out.
		# polarization_known is the ambiguous-zero discriminator (ADR 0009) for
		# the three shares: a window whose sessions are all lifting, or all
		# unjudged, has a zero total, and its shares are absent rather than 0%.
		total = zsum.easy + zsum.moderate + zsum.hard
		easy = zsum.easy
		hard = zsum.hard
		# what fraction of the 28d load is measured (power OR distance-measured pace) vs estimated
		# (HR/RPE/RE) —
		# so the fitness number carries its own confidence, not just doctor's
		measured_pct = if (zsum.load > 0.0) ((zsum.measured / zsum.load) * 100.0).round_to_i64_try().ok_or(0) else 0
		total7 = zsum7.easy + zsum7.moderate + zsum7.hard
		easy7 = zsum7.easy
		hard7 = zsum7.hard
		# whole percents summing to 100, the easy share floored (Fmt.shares):
		# the window's weeks tile reads the same split the same way
		sh28 = Fmt.shares(easy, zsum.moderate, hard)
		sh7 = Fmt.shares(easy7, zsum7.moderate, hard7)

		# The days the series covers. A series that started from zero without knowing zero
		# was right (fitness_start) reads LOW rather than unknown while it is short: one
		# 42-day time constant only gets CTL to ~63% of its true value, so the warning holds
		# for two constants (~90 d, ~88% converged), past which the form bands, absolute
		# numbers, start meaning something. COUNT(*) always returns a row, so this query
		# cannot hit the absent-key crash.
		load_days = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM daily_load",
			bindings: [],
			row: Sql.i64("n"),
		})?

		# ramp: reuses the `anchor` this function already computed, rather than
		# deriving the same day again — two bindings for one day can drift, and then the
		# ramp window and summary's 7d/28d windows would disagree about which day "now"
		# is. 30 days of series covers the 28-day ramp lookback with room for gaps, and
		# also bounds days_in_band, which has NO natural upper limit. That is why the streak
		# returns AtLeast when it fills this window rather than a bare number: widening the
		# window moves the truncation point, it does not remove it.
		ramp_rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(CAST(day AS TEXT), '') AS day, CAST(ctl AS REAL) AS ctl, CAST(tsb AS REAL) AS tsb FROM daily_load WHERE day >= :cutoff ORDER BY day DESC",
			bindings: [{ name: ":cutoff", value: String(Dates.days_to_date_str(anchor - 30)) }],
			rows: |cols| |stmt| {
				d = Sql.str("day")(cols)(stmt)?
				c = Sql.f64("ctl")(cols)(stmt)?
				# tsb rides along on the ramp query rather than getting its own: the two
				# lookbacks want the same rows over the same window, and a second query
				# could disagree with this one about which days exist.
				t = Sql.f64("tsb")(cols)(stmt)?
				Ok({ d, ctl: c, tsb: t })
			},
		})?
		# Convert OUTSIDE the decoder, whose error union has no room for BadDate, and
		# PROPAGATE rather than defaulting a bad day to epoch-day 0. That default is not
		# harmless: a day-0 row is a valid candidate for any lookback, so where the series
		# genuinely does not reach back far enough, ctl_as_of would return that row's ctl
		# as Found instead of Missing — a fabricated ramp exactly where the honest answer
		# is 0. daily_load days are engine-written and canonical, so this is a guard
		# against corruption, and corruption should stop the command rather than quietly
		# change the number it prints.
		# Prepend, not append: ctl_as_of takes the max qualifying day and so does not care
		# about order, and appending inside a fold is the quadratic trap.
		dated_load = List.fold(
			ramp_rows,
			Ok([]),
			|acc, r|
				match acc {
					Err(e) => Err(e)
					Ok(xs) =>
						match canonical_day(r.d) {
							Ok(day) => Ok(List.prepend(xs, { day, ctl: r.ctl, tsb: r.tsb }))
							Err(e) => Err(e)
						}
				},
		)?
		# one validated series, two views — each helper takes a closed record, so the
		# projections keep the date validation above from being done twice
		ramps = Fitness.ramp_rates(List.map(dated_load, |e| { day: e.day, ctl: e.ctl }), anchor)
		form_delta = Fitness.form_delta_7d(List.map(dated_load, |e| { day: e.day, tsb: e.tsb }), anchor)
		# how long the band has held — the thing the label itself cannot say
		band_days = Fitness.days_in_band(List.map(dated_load, |e| { day: e.day, tsb: e.tsb }), anchor)
		# ANNOTATED Bool, not a bare tag: the builtin JSON serializes an unconstrained
		# tag as the STRING "True". This payload happens to escape already — it is
		# RENDERED too, and the renderer's `if` flows Bool back through — but an
		# encode-only payload has no such constraint, so annotate. Neighbouring Bool
		# fields are irrelevant: record fields do not constrain one another.
		band_capped : Bool
		band_capped = match band_days {
			AtLeast(_) => True
			_ => False
		}
		timezone_known = Db.timezone_known(mode)
		delta_known : Bool
		delta_known = match form_delta {
			Known(_) => True
			Unknown => False
		}

		# what leads the screen: the week in one sentence of state, the next
		# open planned session, every threshold stride scores by with why an
		# absent one is absent, and what easy training shows (Health)
		today = Db.today_days!(mode)
		thr_inputs = threshold_inputs!(path, today)?
		thr_rows = threshold_rows(Metric, thr_inputs)
		due_rows = List.map_try!(thr_rows, |r| Ok(Health.with_test_due(r, due!(path, today, r)?)))?
		marks = (markers!(path, today)?).emitted
		asks = ask_effort!(path, today)?
		planned = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(target_date AS TEXT), '') AS d, COALESCE(CAST(session_type AS TEXT), '') AS t, COALESCE(CAST(detail AS TEXT), '') AS x
				\\FROM planned_sessions WHERE COALESCE(status, 'open') = 'open' AND target_date >= :today
				\\ORDER BY target_date, id LIMIT 1
			,
			bindings: [{ name: ":today", value: String(Dates.days_to_date_str(today)) }],
			rows: |cols| |stmt| {
				d = Sql.str("d")(cols)(stmt)?
				t = Sql.str("t")(cols)(stmt)?
				x = Sql.str("x")(cols)(stmt)?
				Ok({ d, t, x })
			},
		})?
		planned_known : Bool
		planned_known = !(List.is_empty(planned))
		next_planned =
			match List.first(planned) {
				Ok(p) => { known: planned_known, date: p.d, session_type: p.t, detail: p.x }
				Err(_) => { known: planned_known, date: "", session_type: "", detail: "" }
			}
		week_verdict = Health.week_sentence({ sessions: zsum7.sessions, moving_time: zsum7.moving_time, easy_pct: sh7.easy, polarization_known: total7 > 0, ctl: latest.ctl, ramp_7d: ramps.ramp_7d, tsb: latest.tsb, form_label: Fitness.form_label(latest.tsb) })
		easy_only_b : Bool
		easy_only_b = Health.easy_only(threshold_rows(Metric, thr_inputs), hd.d28, total > 0)
		zone_est = zone_estimate!(path, cutoff28)?
		zones_estimated_b : Bool
		zones_estimated_b = zsum.hr_streams > 0 and !(List.is_empty(zone_est.sports))

		Ok({
			as_of: latest.day,
			# false while no recognised `timezone` is set, so "today" may be the UTC day
			timezone_known,
			ctl: latest.ctl,
			family_fitness,
			earlier_sports,
			ramp_7d: ramps.ramp_7d,
			ramp_28d_avg: ramps.ramp_28d_avg,
			atl: latest.atl,
			tsb: latest.tsb,
			# stable machine identifier for the form band; clients switch on
			# this instead of re-deriving band boundaries from raw TSB
			form_state: Fitness.form_state(latest.tsb),
			# ADDITIVE field, so the envelope version stays (same precedent as `converged`
			# and the ramp fields). Unknown flattens to 0.0 here, which is the house
			# meaning of a numeric 0 — "not available", not "form did not move". The human
			# renderer keeps the distinction and simply omits the clause.
			form_delta_7d: match form_delta {
				Known(d) => d
				Unknown => 0.0
			},
			# 0.0 is ambiguous HERE in a way the house "0 = not available" rule does not
			# cover: form genuinely level for a week is a real, useful answer that is also
			# exactly 0. So the flag carries what the number cannot, for machine consumers
			# as much as for the renderer.
			form_delta_known: delta_known,
			# 0 = not available, per the house rule; a real streak is always >= 1.
			# The value alone cannot say whether it is exact or truncated by the window,
			# so it travels with a flag — see form_band_days_capped.
			form_band_days: match band_days {
				Known(n) => n
				AtLeast(n) => n
				Unknown => 0
			},
			# TRUE means the streak filled the whole series and is a FLOOR, not a count.
			# `dated_load` is a 31-day window sized for the ramp, so a 45-day streak
			# arrives here as 31; without this flag the coach reads 31 as fact. Annotated
			# Bool for the same reason delta_known is.
			form_band_days_capped: band_capped,
			load_days: load_days,
			# true while fitness started from zero and the start is not yet known
			# to be right: the opening is under four weeks, or the series predates
			# the judgment and is under two 42-day constants long
			ctl_warming_up: load_days < 90 and start.start != "seeded" and start.start != "zero_rising",
			# where fitness and fatigue started (ADR 0029)
			fitness_start: start,
			last_hard_session_date: last_hard,
			# stimulus features — counts and spacing are MEASUREMENTS; the
			# spacing/days-since flags are the ADR 0009 null (0 with known false)
			hard_days: {
				d14: (hard_d14).to_i64_wrap(),
				d28: hd.d28,
				# the sessions in each window whose split is not known (an
				# unjudged threshold): while above 0, d14 and d28 are a floor
				unjudged_d14: hd.unjudged_d14,
				unjudged_d28: hd.unjudged_d28,
				spacing_median_days_28d: match spacing {
					Known(g) => g
					Unknown => 0
				},
				spacing_known: spacing_known_b,
				days_since_last: match days_since_hard {
					Known(d) => d
					Unknown => 0
				},
				days_since_known: days_since_known_b,
			},
			# windowed loads with same-width adjacent prior windows; deltas raw
			load_windows: {
				d7: zsum7.load,
				d28: zsum.load,
				d90: loadw.d90,
				prior_d7: loadw.p7,
				prior_d28: loadw.p28,
				delta_7d: zsum7.load - loadw.p7,
				delta_28d: zsum.load - loadw.p28,
			},
			pending_sessions: pending,
			last_7d: {
				load: zsum7.load,
				polarization_known: total7 > 0,
				split_unjudged_sessions: zsum7.unjudged,
				split_unjudged_s: zsum7.unjudged_s,
				split_unjudged_sports: zsum7.unjudged_sports,
				z1_s: zsum7.z1,
				z2_s: zsum7.z2,
				z3_s: zsum7.z3,
				z4_s: zsum7.z4,
				z5_s: zsum7.z5,
				easy_pct: sh7.easy,
				moderate_pct: sh7.moderate,
				hard_pct: sh7.hard,
				sessions: zsum7.sessions,
				unscored_sessions: zsum7.unscored,
				imputed_sessions: zsum7.imputed,
				imputed_load: zsum7.imputed_load,
				moving_time: zsum7.moving_time,
				distance_m: zsum7.distance_m,
				hr_streams: zsum7.hr_streams,
				intensity_streams: zsum7.intensity_streams,
				load_coverage: cov7,
			},
			last_28d: {
				load: zsum.load,
				polarization_known: total > 0,
				split_unjudged_sessions: zsum.unjudged,
				split_unjudged_s: zsum.unjudged_s,
				split_unjudged_sports: zsum.unjudged_sports,
				z1_s: zsum.z1,
				z2_s: zsum.z2,
				z3_s: zsum.z3,
				z4_s: zsum.z4,
				z5_s: zsum.z5,
				easy_pct: sh28.easy,
				moderate_pct: sh28.moderate,
				hard_pct: sh28.hard,
				measured_pct: measured_pct,
				sessions: zsum.sessions,
				unscored_sessions: zsum.unscored,
				imputed_sessions: zsum.imputed,
				imputed_load: zsum.imputed_load,
				moving_time: zsum.moving_time,
				distance_m: zsum.distance_m,
				hr_streams: zsum.hr_streams,
				intensity_streams: zsum.intensity_streams,
				load_coverage: cov28,
			},
			# provenance for the CTL/ATL/TSB numbers above: what the trailing ~two
			# CTL time constants of load are MADE of. Descriptive only —
			# stride states the mix, the coach decides whether it matters.
			form_coverage_90d: cov90,
			ftp: {
				best_20min_w_60d: best20_row,
				estimated_ftp_w: if (ride_from_told) ride_told.value else ride_measured,
				derived_ftp_w: derived_ftp,
				# which number the estimate is: a marked test in force that beats the
				# derivation, a told effort, or the derivation, unjudged where
				# heart rate judged none of its bests; test_known says whether a
				# test is in force
				source: Told.source_beside(Thresholds.test_sets_threshold(ride_test.value, derived_ftp), ride_told.value, ride_told.unjudged),
				told_effort: if (ride_from_told) Told.describe(ride_told.words) else "",
				told_date: if (ride_from_told) ride_told.words.effort_date else "",
				test_known: ride_test_known,
				test_ftp_w: ride_test.value,
				test_kind: ride_test.kind,
				test_date: ride_test.date,
				ftp_setting: ride_setting,
				# trajectory: the PRIOR 60d window's best beside the current —
				# which way the demonstrated ceiling moved; known=false = no power
				# in that window (a delta against nothing is not 0)
				prior_60d_best_20min_w: prior_best20.b,
				prior_60d_known: prior_b20_known_b,
			},
			hr_zones: { z1_max: zb.z1_max, z2_max: zb.z2_max, z3_max: zb.z3_max, z4_max: zb.z4_max },
			# the week in one sentence, the next planned session, and the
			# thresholds and markers the screen leads with (Health)
			verdict: week_verdict,
			next_planned,
			ask_effort: asks,
			thresholds: due_rows,
			markers: marks,
			# no hard session in 28 days and no threshold set (Health.easy_only):
			# no time in zone 5 is how she trains, not a gap
			easy_only: easy_only_b,
			# heart rate split sessions in the 28 days under zones built from
			# one untested number (core ZoneSource.estimate, sport by sport as
			# analyze split them), so the easy/moderate boundary those shares
			# read is an estimate; which sports, and what their zones came from
			zones_estimated: zones_estimated_b,
			zones_estimate: if (zones_estimated_b) zone_est else ZoneSource.none,
			sports_28d: sports,
		})
	}
	# sport-word filter shared by top/activities/power-curve: the human word
	# widens to its Strava family (Sports.family), matched IN (...) with
	# NOCASE. Placeholders are numbered so the bindings stay real bindings.
	sport_filter_sql : Str -> { frag : Str, binds : List({ name : Str, value : [Null, Real(F64), Integer(I64), String(Str), Bytes(List(U8))] }) }
	sport_filter_sql = |word|
		if Str.is_empty(word) {
			# a lone SPACE, never "": a fragment that is non-empty by construction
			# keeps the compile-time-constant empty-string interpolation trap (roc#10595)
			# out of reach, the same rule Plan.roc follows
			{ frag: " ", binds: [] }
		} else {
			fam = Sports.family(word)
			names = List.map_with_index(fam, |_, i| ":sp${(i).to_str()}")
			{ frag: " AND a.sport_type COLLATE NOCASE IN (${Str.join_with(names, ", ")})", binds: List.map_with_index(fam, |s, i| { name: ":sp${(i).to_str()}", value: String(s) }) }
		}

	# Pace's sport filter is EXACT, where power's is by family (ADR 0002 amendment).
	# A pool swim, an open-water swim and a trail run share the arithmetic of a speed
	# model and nothing else: still water, chop and a rocky descent produce speeds that
	# are not comparable at all, so pooling them the way sport_filter_sql pools a power
	# family would fit one curve through three unrelated populations. Empty word = no
	# filter, matching sport_filter_sql's contract (a lone SPACE, never "").
	sport_exact_sql : Str -> { frag : Str, binds : List({ name : Str, value : [Null, Real(F64), Integer(I64), String(Str), Bytes(List(U8))] }) }
	sport_exact_sql = |word|
		if Str.is_empty(word) {
			{ frag: " ", binds: [] }
		} else {
			{ frag: " AND a.sport_type COLLATE NOCASE = :spx", binds: [{ name: ":spx", value: String(word) }] }
		}

	# Which sports actually hold a speed ladder in the window — the no-silent-empty hint for
	# `pace-curve`, which refuses a pooled fit and has to say what the athlete CAN ask for.
	# Each rung is tested separately rather than COALESCEd into one: COALESCE returns the
	# first NON-NULL, so a stored 0.0 in the 20-min rung would mask positive 5- and 10-min
	# ones — and Db.roc documents these columns as "0/NULL = no data", so 0 is an admitted
	# stored value, and a COALESCEd test would deny a sport whose curve fits.
	# Ordered by row count so the sport they train most is named first.
	sports_with_speed! : Str, I64, U64 => Try(List(Str), _)
	sports_with_speed! = |path, today, days| {
		cutoff = Dates.days_to_date_str(today - (days).to_i64_wrap())
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(a.sport_type AS TEXT), '') AS s
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\WHERE a.start_local >= :cutoff
				\\  AND (COALESCE(m.best_20min_speed, 0) > 0 OR COALESCE(m.best_600s_speed, 0) > 0
				\\       OR COALESCE(m.best_300s_speed, 0) > 0)
				\\GROUP BY a.sport_type
				\\ORDER BY COUNT(*) DESC
			,
			bindings: [{ name: ":cutoff", value: String(cutoff) }],
			rows: Sql.str("s"),
		})
	}

	# The scored load rebuild_daily_load! sums per day, summed per day and
	# sport family instead: every analyzed activity's load on its local day,
	# keyed by the family activity_family_month names it with. The rows run
	# by family, then by day, so a family's first row is its first day.
	family_load_rows! = |path|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS day,
				\\       CAST(COALESCE(a.sport_family, a.sport_type, '') AS TEXT) AS fam,
				\\       CAST(COALESCE(SUM(m.tss), 0) AS REAL) AS fam_tss
				\\FROM activity_metrics m
				\\JOIN activities a ON a.id = m.activity_id
				\\GROUP BY day, fam ORDER BY fam, day
			,
			bindings: [],
			rows: |cols| |stmt| {
				day = Sql.str("day")(cols)(stmt)?
				fam = Sql.str("fam")(cols)(stmt)?
				fam_tss = Sql.f64("fam_tss")(cols)(stmt)?
				Ok({ day, fam, t: fam_tss })
			},
		})

	# those rows as Fitness.family_fitness reads them. A day that does not
	# parse is left out here exactly as the combined rebuild leaves it out,
	# which refuses by name on the next analyze.
	family_loads : List({ day : Str, fam : Str, t : F64 }) -> List({ day : I64, family : Str, tss : F64 })
	family_loads = |rows| List.keep_oks(rows, |r| Dates.usable_date_days(r.day).map_ok(|d| { day: d, family: r.fam, tss: r.t }))

	# the start as the family walks read it; a start that is not seeded
	# walks every family from zero, so its days do not matter
	opening_of : Analyze.LoadStart -> Fitness.Opening
	opening_of = |s|
		match (Dates.usable_date_days(s.first_date), Dates.usable_date_days(s.opening_date)) {
			(Ok(d), Ok(o)) => { first_day: d, opening_day: o, seed: if (s.start == "seeded") s.seed else 0.0, opening_load: s.early_load + s.late_load }
			_ => { first_day: 0, opening_day: 0, seed: 0.0, opening_load: 0.0 }
		}

	load_series! : U64 => Try({}, _)
	load_series! = |days| {
		path = Db.open_db!({})?
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT COALESCE(CAST(day AS TEXT), '') AS day, tss AS tss, ctl AS ctl, atl AS atl, tsb AS tsb FROM daily_load ORDER BY day DESC LIMIT ${(days).to_str()}",
			bindings: [],
			rows: |cols| |stmt| {
				day = Sql.str("day")(cols)(stmt)?
				tss = Sql.f64("tss")(cols)(stmt)?
				ctl = Sql.f64("ctl")(cols)(stmt)?
				atl = Sql.f64("atl")(cols)(stmt)?
				tsb = Sql.f64("tsb")(cols)(stmt)?
				Ok({ day, tss, ctl, atl, tsb })
			},
		})?
		# Every day is guarded here rather than in Render: a pure renderer can
		# drop an unreadable row but cannot name it, and collapsing it to epoch
		# day 0 would render a 1969 week and anchor the verdict on it. Dropping
		# it would under-count the rollup instead. daily_load is derived, so
		# refusing with a one-command remedy (`stride analyze`) loses nothing,
		# and a lexically high garbage day sorts to the top of `ORDER BY day
		# DESC`, so it is inside every window. Every other daily_load.day
		# reader refuses through the same helper.
		days_known = List.map_try(rows, |r| canonical_day(r.day))?
		ordered = Render.reverse_list(rows)
		# Per-family fitness and fatigue beside the combined series
		# (family_load_rows!). It walks each family's whole history, so a
		# day's family values are the same whatever window was asked for. A
		# family is listed while it has load in the window, and the families
		# trained only before it are each day's remainder, so the families and
		# the remainder sum to the day's fitness and fatigue. The combined row
		# stays the only source of form; no family carries one.
		fam_loads = family_load_rows!(path)?
		loads = family_loads(fam_loads)
		# rows arrive newest first
		hi = List.first(days_known).ok_or(0)
		lo = List.last(days_known).ok_or(0)
		start = Analyze.load_start!(path)?
		by_day = List.fold(Fitness.family_fitness(opening_of(start), loads, lo, hi), Dict.empty(), |acc, d| Dict.insert(acc, d.day, { families: d.families, earlier: d.earlier }))
		none : Fitness.Earlier
		none = { known: Bool.False, ctl: 0.0, atl: 0.0 }
		split_of = |d| Dict.get(by_day, d).ok_or({ families: [], earlier: none })
		# each day's sessions and those of them that carry no load, analyzed or
		# not, so the table counts a day's sessions rather than its load and
		# reads an unscored one as unscored, never as rest or a 0; and those the
		# fill estimated (Scoring.fill_load) with the part of the load they carry
		day_counts = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS day, COUNT(*) AS n,
				\\       COALESCE(SUM(CASE WHEN ${Scoring.unscored_sql("m")} THEN 1 ELSE 0 END), 0) AS u,
				\\       COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN 1 ELSE 0 END), 0) AS i,
				\\       CAST(COALESCE(SUM(CASE WHEN m.load_model = '${Scoring.imputed_load_model}' THEN m.tss ELSE 0 END), 0) AS REAL) AS it
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id
				\\GROUP BY day
			,
			bindings: [],
			rows: |cols| |stmt| {
				day = Sql.str("day")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				u = Sql.i64("u")(cols)(stmt)?
				i = Sql.i64("i")(cols)(stmt)?
				it = Sql.f64("it")(cols)(stmt)?
				Ok({ day, n, u, i, it })
			},
		})?
		by_count = List.fold(day_counts, Dict.empty(), |acc, r| Dict.insert(acc, r.day, { n: r.n, u: r.u, i: r.i, it: r.it }))
		count_of = |day| Dict.get(by_count, day).ok_or({ n: 0, u: 0, i: 0, it: 0.0 })
		# every row carries where the series started (ADR 0029), so a row whose
		# fitness and fatigue hold a seed says so; the screen labels it under the
		# table while the window reaches the seeded weeks
		payload : List({ day : Str, sessions : I64, unscored_sessions : I64, imputed_sessions : I64, imputed_load : F64, load : F64, ctl : F64, atl : F64, tsb : F64, fitness_start_code : Str, families : List({ family : Str, load : F64, ctl : F64, atl : F64 }), earlier_sports : Fitness.Earlier })
		payload = List.map2(
			ordered,
			Render.reverse_list(days_known),
			|r, d| { day: r.day, sessions: (count_of(r.day)).n, unscored_sessions: (count_of(r.day)).u, imputed_sessions: (count_of(r.day)).i, imputed_load: (count_of(r.day)).it, load: r.tss, ctl: r.ctl, atl: r.atl, tsb: r.tsb, fitness_start_code: start.start, families: (split_of(d)).families, earlier_sports: (split_of(d)).earlier },
		)
		note = RenderFitness.seeded_note_on(start, lo)
		estimated_sports = imputed_sports!(path, Dates.days_to_date_str(lo), Dates.days_to_date_str(hi + 1))?
		# an empty series is a sentence rather than a header row: `analyze`
		# builds daily_load from the activities on record, and with none on
		# record the first run is what is missing. A zero-day window is empty
		# by request, so it says nothing about what the history holds.
		no_history = List.is_empty(payload) and days > 0
		empty = if (no_history) empty_line!(path, "no load history yet — run `stride analyze` to score your activities")? else "-"
		# the screen splits the last day shown, the series' today, by sport
		today = split_of(hi)
		Output.out!(payload, |p| if (no_history) empty else RenderFitness.with_note(RenderFitness.load_screen(List.map(p, |r| { day: r.day, sessions: r.sessions, unscored: r.unscored_sessions, imputed: r.imputed_sessions, imputed_tss: r.imputed_load, tss: r.load, ctl: r.ctl, atl: r.atl, tsb: r.tsb }), estimated_sports, RenderFitness.split_of(today.families, today.earlier)), note))
	}

	# Whether a session's best at one rung of a critical power or speed fit
	# stands for an all-out effort, over `m`, its activity_metrics row, and
	# `t`, its threshold_tests row LEFT JOINed. A marked test always does.
	# Otherwise the 20-minute rung stands on ADR 0024's judgement of the
	# session's best 20 minutes, and the 5- and 10-minute rungs each on the
	# heart rate of the best's own window (Thresholds.all_out), so a hard
	# threshold ride's own shorter stretches do not stand with it: a power
	# best against its rung's seconds, which its window spans exactly, and a
	# speed best against the wall seconds its window spans. A swim's short
	# speed bests keep the 20-minute judgement, for the reason the
	# Thresholds section on all-out bests states.
	fit_hard_at_sql : U64, [Power, Speed, Swim] -> Str
	fit_hard_at_sql = |rung_s, signal| {
		test = "t.activity_id IS NOT NULL"
		twenty = "m.best_20min_z4_s >= ${Thresholds.effort_hard_s.to_str()}"
		rung = "m.best_${rung_s.to_str()}s"
		if rung_s >= 1200 {
			"(${twenty} OR ${test})"
		} else {
			match signal {
				Power => "(${Thresholds.all_out_sql("${rung}_w_z5_s", rung_s.to_str())} OR ${test})"
				Speed => "(${Thresholds.all_out_sql("${rung}_speed_z5_s", "${rung}_speed_wall_s")} OR ${test})"
				Swim => "(${twenty} OR ${test})"
			}
		}
	}

	# Whether heart rate judged a session's best at one rung of a critical
	# power or speed fit, over the columns fit_hard_at_sql reads: the heart
	# rate of the best's own window for the 5- and 10-minute rungs, the
	# session's best 20 minutes for the 20-minute rung and a swim's, each
	# recorded (NULL where the session carries too little heart rate to
	# judge); a marked test is judged by being one.
	fit_judged_at_sql : U64, [Power, Speed, Swim] -> Str
	fit_judged_at_sql = |rung_s, signal| {
		test = "t.activity_id IS NOT NULL"
		twenty = "m.best_20min_z4_s IS NOT NULL"
		rung = "m.best_${rung_s.to_str()}s"
		if rung_s >= 1200 {
			"(${twenty} OR ${test})"
		} else {
			match signal {
				Power => "(${rung}_w_z5_s IS NOT NULL OR ${test})"
				Speed => "(${rung}_speed_z5_s IS NOT NULL OR ${test})"
				Swim => "(${twenty} OR ${test})"
			}
		}
	}

	# Whether one rung of a fit qualifies, inside an aggregate over sessions
	# whose activity_metrics row is `m` and threshold_tests row `t` (LEFT
	# JOINed): `carries` says the row holds a best at the rung of `rung_s`
	# seconds on `signal`.
	fit_evidence_for : Str, U64, [Power, Speed, Swim] -> Str
	fit_evidence_for = |carries, rung_s, signal| Curves.fit_evidence_sql(carries, fit_hard_at_sql(rung_s, signal))

	# The athlete's CP/W' fit for ONE SPORT FAMILY as of a DATE, over the same
	# 2-20 minute band power-curve fits and by the same rule (time to exhaustion
	# and W' balance spend this model, so they must not fit a second,
	# differently-shaped one): only rungs whose bests stand for an all-out
	# effort or a marked test (fit_hard_at_sql) are fitted (Curves.gated_fit),
	# the fit is kept only with a W' an athlete holds (core Fit), and
	# `status` says why a fit is absent.
	# `points` counts the bests on record, `qualified` those that qualify, and
	# `pts` keeps every best on record, for what a reader measures against the
	# model.
	#
	# Strictly BEFORE the date, not on-or-before: a ride inside its own fit
	# window raises the very W' it is then measured against. A breakthrough
	# session can more than double W' that way, and that change in the
	# denominator scales every W' number for that ride, precisely on the rides
	# where the athlete did something new.
	#
	# The family is the CALLER's, never a hardcoded Ride: a rowing session scored
	# against a cyclist's CP and flagged known is worse than having no number at
	# all. It is read as a power population (Sports.power_population), so a row
	# on the water is fitted from the water's bests and an erg row from the erg's.
	cp_fit_as_of! = |path, family, on_date, days| {
		pop = Sports.population_columns(Sports.power_population(family))
		q = |col, rung_s| "CASE WHEN ${fit_evidence_for("COALESCE(${col}, 0) > 0", rung_s, Power)} THEN 1 ELSE 0 END"
		row = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT CAST(COALESCE(MAX(m.best_300s_w), 0) AS REAL) AS d300,
				\\       CAST(COALESCE(MAX(m.best_600s_w), 0) AS REAL) AS d600,
				\\       CAST(COALESCE(MAX(m.best_900s_w), 0) AS REAL) AS d900,
				\\       CAST(COALESCE(MAX(m.best_20min_w), 0) AS REAL) AS d1200,
				\\       ${q("m.best_300s_w", 300)} AS q300,
				\\       ${q("m.best_600s_w", 600)} AS q600,
				\\       ${q("m.best_20min_w", 1200)} AS q1200
				\\FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
				\\LEFT JOIN threshold_tests t ON t.activity_id = a.id
				\\WHERE a.sport_family = :fam AND ${Sports.on_water_sql("a")} = :water
				\\  AND substr(a.start_local, 1, 10) < :on
				\\  AND a.start_local >= date(:on, '-' || :days || ' days')
			,
			bindings: [
				{ name: ":fam", value: String(pop.family) },
				{ name: ":water", value: Integer(pop.water) },
				{ name: ":on", value: String(on_date) },
				{ name: ":days", value: String((days).to_str()) },
			],
			row: |cols| |stmt| {
				d300 = Sql.f64("d300")(cols)(stmt)?
				d600 = Sql.f64("d600")(cols)(stmt)?
				d900 = Sql.f64("d900")(cols)(stmt)?
				d1200 = Sql.f64("d1200")(cols)(stmt)?
				q300 = Sql.i64("q300")(cols)(stmt)?
				q600 = Sql.i64("q600")(cols)(stmt)?
				q1200 = Sql.i64("q1200")(cols)(stmt)?
				Ok({ d300, d600, d900, d1200, q300, q600, q1200 })
			},
		})?
		rungs = [
			{ dur_s: 300.0, y: row.d300, qualified: row.q300 == 1 },
			{ dur_s: 600.0, y: row.d600, qualified: row.q600 == 1 },
			{ dur_s: 1200.0, y: row.d1200, qualified: row.q1200 == 1 },
		]
		# every best on record at the fit's rungs and at 15 minutes, which the
		# fit does not read (core Fit.fit_secs) but which is held as surely
		pts = List.keep_if([{ dur_s: 300.0, watts: row.d300 }, { dur_s: 600.0, watts: row.d600 }, { dur_s: 900.0, watts: row.d900 }, { dur_s: 1200.0, watts: row.d1200 }], |p| p.watts > 0.0)
		f = Curves.gated_fit(rungs, |_, w| Fit.usable_power(w))
		Ok({ cp: f.intercept, w_prime: f.slope, points: f.available, qualified: f.qualified, status: f.status, family, r2: f.r2, pts, over_dur_s: f.over_dur_s, over: f.over })
	}

}
