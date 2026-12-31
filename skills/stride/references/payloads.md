# Payload reference

Contents: Queries (summary, plan, review, season, compare, load, activities, activity, progress, reps, power-curve,
pace-curve, tte, tte pace, zones, top, stats, week, strength, weather, doctor, viz), then Writes and projections (sync,
analyze, plan add, complete, relabel, event add, events, project, mark, unmark, tell, untell, strength import, import,
weather place, config get). Each command is one section, headed by its invocation.

Every payload below lives under `.data`. A field this skill does not name may still exist; the schema is the authority.

## Queries

### `stride summary`

- `as_of`
- `timezone_known`
- `ctl`, `atl`, `tsb` (fitness, fatigue and form after today's training)
- `family_fitness` rows `{family, ctl, atl, last_date}`, fittest first, every family with load in 90 days, and
  `earlier_sports` `{known, ctl, atl}`, the families with none summed; together they sum to `ctl` and `atl`, and no
  family carries a form
- `ctl_warming_up`
- `fitness_start` `{start, first_date, opening_date, seed, early_load, late_load}` (`start` is `seeded`, `zero_rising`,
  `zero_pending` or `zero_unjudged`, the last for a series built before the start was judged, which the next
  `stride analyze` judges; `early_load` and `late_load` are the two fortnights of the opening, which begins on
  `opening_date`, the first day carrying load)
- `ramp_7d`, `ramp_28d_avg` (fitness gained over 7 days, and a week averaged over 28; past 7 a week the second is a fast
  build, ADR 0031, 0 while the history is under 28 days)
- `form_delta_7d` + `form_delta_known`
- `form_band_days` + `form_band_days_capped`
- `form_state` (`high_modeled_fatigue` below -30, `modeled_fatigue_building` -30 to -10, `balanced` -10 to +10, `fresh`
  above +10 and below +15, `very_fresh` +15 to +25, `fitness_falling` above +25)
- `last_7d`/`last_28d` (zone seconds, `load`, `moving_time`, `distance_m`, `sessions`, `unscored_sessions` (sessions
  with no load; `load` sums the others), `imputed_sessions` and `imputed_load` (sessions scored at the athlete's median
  for their sport, an estimate, and the part of `load` they carry), easy/moderate/hard shares, which are measurements
  only with `polarization_known`, `split_unjudged_sessions`, `split_unjudged_s` and `split_unjudged_sports` (the
  sessions the shares leave out because their split stands on an unjudged threshold, their moving seconds and their
  sport types), and `load_coverage`
  `{high_pct, medium_pct, low_pct, known, sessions, moving_time, high, medium, low, estimated, unscored}`, the
  percentages a share of load, the tiers `{sessions, moving_time}` counting every session, unscored ones included,
  `estimated` a part of `low`)
- `last_hard_session_date`
- `pending_sessions`
- `ftp`
  `{best_20min_w_60d, estimated_ftp_w, derived_ftp_w, source, told_effort, told_date, test_known, test_ftp_w, test_kind, test_date, prior_60d_best_20min_w, prior_60d_known, ftp_setting}`
  for the ride family, with `ftp_setting` `{set_by, indoor, outdoor, unknown}`
- `hr_zones`
- `load_days`
- `sports_28d` rows
  `{sport, sessions, load, moving_time, distance_m, last_date, unscored_sessions, unscored_reason_code, imputed_sessions}`
  (`unscored_reason_code` as `activity` codes it, empty when every session was scored; `imputed_sessions` the ones
  scored at the median)
- `hard_days`
  `{d14, d28, unjudged_d14, unjudged_d28, spacing_median_days_28d, spacing_known, days_since_last, days_since_known}`
  (days with 5+ hard minutes; while `unjudged_d28` is above 0, sessions whose split is not known sit beside them and the
  counts are a floor)
- `load_windows` `{d7, d28, d90, prior_d7, prior_d28, delta_7d, delta_28d}`
- `form_coverage_90d` (the same block over 90 days)
- `verdict` (the last 7 days in one sentence of state)
- `next_planned` `{known, date, session_type, detail}`
- `ask_effort` rows `{id, name, sport, moving_time}`: today's sessions to ask the athlete to rate (the daily check-in's
  step 3), empty when none is left to ask about
- `thresholds` rows
  `{sport, name, signal, known, value, source, test_kind, test_date, told_effort, told_relation, told_date, reason_code, reason, next, sessions, signal_sessions, long_signal, awaiting, exported, bests, judged, hard, best, max_z4_s, max_z4_known, needed_s, window_days, expired_kind, expired_date, with_hr, efforts_400, efforts_200, best_400_s, best_200_s, pair_400_s, pair_200_s, pair_same_session, too_sparse, best_span_s, quartile_best, contrast_best, other_setting_sessions, test_due, test_due_code, test_due_reason}`
  (see Why a threshold is absent, in [diagnosis](diagnosis.md)); `test_due` says a new test is due for a set threshold
  over the last 90 days, `test_due_reason` why, and the row's `next` what sets a new one
- `markers` `{efficiency, durability, zone_check, work_share}`:
  - `efficiency`
    `{known, sport, setting, name, lens, early, late, delta_pct, early_sessions, late_sessions, since, reason_code, reason}`
  - `work_share`
    `{known, sport, setting, name, verb, early_pct, late_pct, early_longest_s, late_longest_s, early_sessions, late_sessions, since, reason_code, reason, next}`
  - `durability` `{known, drift_pct, output_change_pct, sport, name, date, moving_time, held, reason_code, reason}`
  - `zone_check`
    `{known, basis, z4_start, implied_max, recorded_max, recorded_known, sessions_in_z4, age, age_known, tanaka_max, finding}`
- `easy_only`, `zones_estimated`, `zones_estimate` `{sports, all, words, partial}` (see What easy training shows, in
  [diagnosis](diagnosis.md))

### `stride plan`

- `summary`
- `recent_activities_14d`
- `open_sessions` (with each target's fields)
- `plan_history_28d` (every session of 28 days with `skipped_reason`, `completed_activity_id`, `superseded_activity_id`,
  `substitute_activity_id`, `activity_date`, the date of the completing or else the substitute activity)
- `adherence_28d` `{planned, completed, skipped, substituted, still_open, rested, completion_pct, unplanned_activities}`
  (`planned` equals `completed + skipped + rested + still_open`; `completion_pct` counts the 28 days' sessions dated
  today or earlier, today's open session included, so a value read before today's session is done reads low; later
  sessions are not in it)
- `data_freshness`
  `{newest_activity, last_sync, activities_awaiting_metrics, activities_awaiting_metrics_known, activities_awaiting_streams, strength_without_sets_ids}`
- `weather` (below)

### `stride review [week|YYYY-MM-DD]`

One Monday-to-Sunday week:
`{week_start, week_end, in_progress, sessions, unplanned, days, load, intensity, sports, strength, fitness, fitness_start}`
(`fitness_start` as in `summary`).

- Sessions
  `{id, target_date, session_type, detail, status, skipped_reason, completed_activity_id, substitute_activity_id, planned_load, planned_load_known, unprojected_reason_code, execution}`
- days `{day, planned_load, actual_load, actual_known}`
- intensity
  `{easy_s, moderate_s, hard_s, easy_pct, moderate_pct, hard_pct, polarization_known, split_unjudged_sessions, split_unjudged_s, split_unjudged_sports, hard_days, hard_days_unjudged_sessions, hard_spacing_median_days, hard_spacing_known}`
  (the shares leave out the sessions split against an unjudged threshold, which `split_unjudged_sessions` counts)
- load
  `{planned_total, actual_total, sessions_planned, sessions_priced, unscored_sessions, imputed_sessions, imputed_load}`
- sports `{family, sessions, moving_time, distance_m, load, unscored_sessions, imputed_sessions, imputed_load}`
  (`imputed_load` the part of the load scored at the athlete's median for the sport, an estimate)
- each unplanned activity carries `load_model` and `unscored_reason_code`
- strength `{sessions, with_sets, without_sets, awaiting_rating}`
- fitness `{start, end}`, each `{day, ctl, atl, tsb, known}`

### `stride season`

`{blocks, months, gap_weeks}`; blocks are described, never named.

- Block
  `{start_date, end_date, weeks, span_weeks, total_load, mean_weekly_load, sessions, closed, easy_pct, moderate_pct, hard_pct, polarization_known, split_unjudged_sessions, split_unjudged_s, split_unjudged_sports, slope_load_per_week, trend_r2, trend_known, fitted_start_load, fitted_end_load, ftp_start_w, ftp_end_w, ftp_lo_w, ftp_hi_w, ftp_known, ftp_family, ftp_family_pct}`
- month
  `{month, load, sessions, partial, ftp_family, ftp_family_pct, ftp_lo_w, ftp_hi_w, ftp_start_w, ftp_end_w, ftp_known}`

Never compare a `partial` month with a complete one.

### `stride compare [7d|28d]`

`{period, current, prior, fitness_start}` (`fitness_start` as in `summary`), each side with `load`, `sessions`,
`unscored_sessions`, `imputed_sessions`, `imputed_load` (the part of `load` scored at the athlete's median for the
sport, an estimate), `hard_s`, `easy_pct`, `ctl`, `has_data`, `polarization_known`, `split_unjudged_sessions`,
`split_unjudged_s`, `split_unjudged_sports` (the sessions `hard_s` and `easy_pct` leave out because their split stands
on an unjudged threshold, and their sport types). While either side holds an unscored session the two `load` totals are
not comparable: say so rather than reading a trend from them.

### `stride load [days]`

Daily rows
`{day, sessions, unscored_sessions, imputed_sessions, imputed_load, load, ctl, atl, tsb, fitness_start_code, families, earlier_sports}`
(`imputed_load` the part of `load` scored at the athlete's median for the sport, an estimate) (`fitness_start_code` the
series' start code, as in `summary`) (a day with `unscored_sessions` above 0 held sessions with no load, not rest),
families `[{family, load, ctl, atl}]`: fitness and fatigue per sport family with load in the window, and
`earlier_sports` `{known, ctl, atl}` the families without, summed, so the two sum to the day's `ctl` and `atl` at any
window length; form comes only from the combined `tsb`, each day's after that day's training.

### `stride activities [N] [sport]`

Rows
`{id, date, name, sport, moving_time, distance_m, load, np_w, intensity, load_model, hard_s, hard_known, split_unjudged, relative_effort, z1_s, z2_s, z3_s, z4_s, z5_s, avg_hr, avg_hr_scored, power_known, intensity_known, hr_known, zones_known, date_known, rankable}`,
newest first. `date_known: false` means `date` is empty, not a date, and `rankable: false` rows (an unusable timestamp)
come first; name such a row to the athlete rather than reasoning from its date. Sport is a family word (`bike`, `run`,
`row`, `swim`, `walk`, `strength`) or an exact sport type.

### `stride activity <id>`

- `{id, name, date, sport, moving_time, distance_m, load, load_model, threshold_source, unscored_reason_code, ftp_used, np_w, intensity, power_known, intensity_known, avg_hr, max_hr, hr_known, z1_s, z2_s, z3_s, z4_s, z5_s, zones_known, hard_s, hard_by_power_s, power_intensity, split_unjudged, power_bests, pace_bests, decoupling_pct, decoupling_known, decoupling_signal, interval_summary, segments, hr_drift, hr_drift_known, detection_attempted, pool_length_m, pool_length_known, rests_from, work, streams_unreadable, baselines, w_prime_balance, splits, erg_scale, erg_scale_known, cadence}`
- `cadence` `{known, per_min, unit_code, reason_code, work_per_stroke_j, work_per_stroke_known}`
- each segment
  `{ordinal, kind, start_s, dur_s, avg_signal, signal, peak_hr, avg_hr, rec_drop, rec_drop_known, cadence, cadence_known, work_per_stroke_j, work_per_stroke_known}`
- `work`
  `{read, basis, reason_code, share_known, working_s, resting_s, longest_s, working_pct, err_s, err_pct, longest_err_s, spacing_s, speed_mps, speed_known, watts, watts_known, hr, hr_known, per_beat, per_beat_known, per_beat_lens}`
- `power_intensity` `{easy_s, moderate_s, hard_s}`
- `power_bests` `{w60, w180, w300, w1200}`
- `pace_bests` `{s300, s600, s1200, span300_s, span600_s, span1200_s, spacing_s, between_samples, reason_code}`
- each baseline `{current, baseline_median, percentile, delta_pct, sample_count, known}`
- `w_prime_balance`
  `{min_j, end_j, known, model_exceeded, reason, cp_used, w_prime_used, fit_points, fit_r2, fit_family, fit_status, fit_reason}`
- splits `{n, distance_m, elapsed_s, elev_gain_m, elev_known, avg_hr, hr_known}`

### `stride progress [date] [asc|desc]`

`{anchor_date, anchor_scored, groups}`, each group
`{name, grouped_by, lens, sessions, hidden, hidden_lens, hidden_scope}`; `lens` is `ef`, `speed_hr` or `rpe`, and each
session has a `score`. `hidden_lens` rows lack what the lens needs (power and heart rate, distance and heart rate, or a
rating).

### `stride reps [date]`

`{anchor_date, anchor_activity_id, shape, sport_family, matched_total, sessions}`, `shape`
`{rep_count, mean_dur_s, band_lo_s, band_hi_s, signal}`; sessions carry per-rep signal and heart rate, `fade_signal`,
`hr_rise_bpm` and `uniformity`.

### `stride power-curve [days] [sport] [setting]`

- `{window_days, sport, setting, points, cp, w_prime, fit_points, fit_r2, fit_known, fit_status, fit_reason, fit_qualified_points, test_known, test_value, test_kind, test_date, ftp_w, ftp_source, ftp_setting, estimated_sessions, durability, efficiency, bests_effort, bests_reading, test_due, test_due_code, test_due_reason, test_due_next}`
- points `{dur_s, watts}`: 5 s to 3600 s; the fit reads only 300, 600 and 1200, never the 900 s best
- `ftp_setting` `{set_by, indoor, outdoor, unknown}`
- durability `{threshold_kj, dur_s, fresh_w, after_w, ratio, known, sessions}`

A low `fit_r2` means CP and W′ were fitted through scatter. `fit_known: false` means no CP: `fit_status`
`no_hard_effort` is bests from easy sessions, never limits; relay `fit_reason`, which says what would set one, and do
not estimate a CP yourself. `RowingOnWater` names the rows on the water. `efficiency` is `markers.efficiency`'s shape
over this window against the one before; its `reason_code` is `too_few` or, for a sport the trend never reads (a walk, a
hike), `sport_not_read`. `ftp_reason_code`, `ftp_reason`, `ftp_next`: why the named sport has no FTP and what sets one,
empty when `ftp_w` is above 0. `test_due` says a new test is due for the FTP over the last 90 days, whatever
`window_days` reads; say `test_due_reason` and `test_due_next` as they are, and never call a test due from the fit of a
shorter window. `setting` (`indoor`, `outdoor`, `erg`, `water`, as named; empty for every setting together) narrows the
curve, its fit, efficiency, durability and `bests_effort`; the FTP is the sport's one at every setting.

### `stride pace-curve [days] [sport] [setting]`

- `{window_days, sport, setting, other_setting_sessions, split_note, points, cs, d_prime, fit_points, fit_r2, fit_known, fit_status, fit_reason, fit_qualified_points, available_sports, test_known, test_value, test_kind, test_date, threshold_speed, threshold_source, durability, efficiency, bests_effort, bests_reading, bests_span_note, race_bests, race_predictions, race_reason_code, race_reason, test_due, test_due_code, test_due_reason, test_due_next}`
- points `{dur_s, speed, span_s}` in m/s, `span_s` the moving seconds the best covers (more than `dur_s` for a best read
  between a sparse recording's samples, which `bests_span_note` names in a sentence)
- durability `{threshold_s, dur_s, fresh_speed, after_speed, ratio, known, sessions}`
- race_bests `{distance, metres, status, known, secs, activity_id, date, run_m, hard}`, one per race distance (`1k`,
  `mile`, `5k`, `10k`, `half`, `marathon`) for a running sport
- race_predictions `{distance, metres, from_distance, from_secs, fast_s, slow_s, reads_fast}`

Name an exact sport type, or `available_sports` lists them. `setting` is the setting every block reads: the one named
after the sport (`treadmill`, `"open water"`, `erg`, `water`), else the sport type's default (outdoor, pool, erg; a
VirtualRun's treadmill). `other_setting_sessions` counts the sport type's sessions at its other setting with a pace best
in the window, and `split_note` says, when this setting has no best, that the sessions were at the other. `efficiency`
as in `power-curve`. `threshold_reason_code`, `threshold_reason`, `threshold_next`: why the named sport has no threshold
pace and what sets one (an erg's are its FTP's), empty when it has one.

For a run, `race_bests` holds the fastest time over each race distance in the window, a time over ground on the clock
(not grade-adjusted; a stop, a pause or a lost fix the pace around it explains counts in it), the fastest stretch of the
run named by `activity_id` and `run_m`, whatever its length. Read `status` before saying anything about a distance
without a time: `not_run` means no run in the window came near it; `short` means the longest run recorded a little less
(say "4.98 km recorded, just short", never a time over the distance); `not_timed` means a run recorded the distance but
no stretch of its recording covered it unbroken; `no_stream` means the run has no distance stream (a manual entry, or a
stream not synced yet); `not_scored` means analyze has not read the run yet. `hard` says the best stood on a hard effort
by its own heart rate (a quarter of its time above zone 3) or lies within a marked test's own distance.
`race_predictions` gives Riegel ranges only for distances the athlete has not run in the window, from the nearest hard
best no more than 2.2 times longer or shorter: a distance already run shows its time and no range. Quote the range,
never one time, and for the marathon (`reads_fast`) say that Riegel reads it fast: half of recreational runners ran it
10 minutes or more slower. With none, `race_reason_code` and `race_reason` say why (an easy run predicts no race), and
what would set one.

### `stride tte <watts> [sport]`

`{watts, seconds, known, status, cp, w_prime, fit_points, fit_r2, window_days, sport_family, demonstrated_s, demonstrated_w, demonstrated_known, contradicts_model}`;
`status` is `in_model`, `outside_model` or `below_cp`. Weigh `fit_r2` first; `contradicts_model: true` makes the number
unusable.

### `stride tte pace <pace> <sport>`

`{pace_s, pace_unit, speed, seconds, known, status, cs, d_prime, cs_pace_s, fit_points, fit_r2, window_days, sport, demonstrated_s, demonstrated_speed, demonstrated_known, contradicts_model}`

### `stride zones`

`{ftp_w, ftp_known, source, test_kind, test_date, zones, power_reason_code, power_reason, hr_zones}`, zones
`{z, name, lo_w, hi_w}`: the ride FTP's seven power zones, where 0 is an open bound, empty with `ftp_known: false`, when
`power_reason_code` and `power_reason` say why (`no_sessions` for an athlete who does not ride: no ride test applies to
her); `hr_zones` `{set, z1_max, z2_max, z3_max, z4_max}`, the global heart-rate ceilings. Errors, only with no FTP and
either no heart-rate zones or no activity: `no_power_data` and `no_threshold`.

### `stride top <metric> [n] [sport]`

Best sessions by `hr`, `load`, `power`, `intensity`, `distance`, `time` or `output`; `top hr` ranks the stored `avg_hr`.

### `stride stats`

Career and year-to-date rows `{sport, sessions, moving_time, distance_m}`.

### `stride week`

This week's sessions, plus one `unplanned` row per unclaimed activity (`activity_id`); `stride week all --json` is the
whole session log.

### `stride strength`

`{exercises, monthly, sessions}`; exercise `{exercise, measure, points, trend}`, point
`{date, top_kg, kg_reps, top_reps, total_reps, top_hold_s, total_hold_s, e1rm_kg, e1rm_reps, e1rm_known, e1rm_approx, top_per_side}`;
trend
`{known, absent_reason_code, direction, kg_per_week, lo_kg_per_week, hi_kg_per_week, start_kg, end_kg, days, approx_days, from, to, span_days}`;
month `{month, tonnage_kg, tonnage_known, tonnage_per_session_kg, tonnage_per_session_known, lifted, covered, total}`;
sessions `{total, with_sets, pasted_unparsed}`.

### `stride exercises <words>... [without=<words>]...`

`{asked, words, without, without_notes, unread, cut, not_in_library, found, none_reason_code, library_size, exercises}`;
word `{words, read_as, means}`, `read_as` one of `movement`, `muscle`, `equipment`, `no_equipment`, `one_side`, `name`,
`filler`, `unread`, and `without` holds the same shape for each `without=` value, read as `movement`, `muscle`,
`equipment` or `name`; exercise
`{id, name, movements, muscles, needs_known, needs, needs_optional, needs_words, one_side, mistakes, matched_by, reasons, logged, last_logged, sessions, logged_as, maybe_logged_as}`,
muscle `{name, share}`, mistake `{id, label, region}`, maybe `{name, last_logged, sessions}`: a logged name with no sure
exercise in the library, whose every word the exercise's name holds, so `logged` stays false; `not_in_library` lists
that shape for a logged name no exercise's name holds, with `closest_known`, `closest_id`, `closest_name` and
`closest_differs`: the closest movement a coach checked by hand for the name, which is NOT the same lift, and what the
athlete's lift does that it does not; `closest_known: false` leaves the other three `""`. `needs` is a list of groups,
every group needed and any one thing in a group enough; empty with `needs_known: true` is no equipment, and
`needs_known: false` says nothing. `last_logged` is `""` and `sessions` 0 when `logged` is false. `none_reason_code` is
`""`, `no_match` or `nothing_read`. `cut: true` means the ask ran past the words read. `without_notes` says, for a
`without=` naming a joint, that it leaves out only what is named with it (a knee) or works it (a shoulder), not every
exercise that loads it. Refusals: `negation_in_words`, `pain_in_words`, `bad_without`. The [suggest](suggest.md)
reference says how to read it.

### `stride weather [--refresh]`

- `{fetched, fetch_reason_code, place_known, place, lat, lon, timezone, timezone_source, fetched_known, fetched_at, stale, matches_config, last_error, days}`
- day
  `{date, forecast_known, absent_reason_code, temp_known, temp_max_c, temp_min_c, feels_known, feels_max_c, feels_min_c, precip_known, precip_mm, rain_chance_known, rain_chance_pct, wind_known, wind_max_mps, gust_max_mps, code_known, weather_code, conditions}`

`stride plan --json` carries the same block as `weather`, without `fetched` and `fetch_reason_code`.

### `stride doctor`

- `{activities, with_hr, with_power, with_estimated_power, estimated_power_count_30d, with_streams, rated, unanalyzed, awaiting_metrics, awaiting_metrics_known, config_error, scored_by, coverage {total, families[{family, sessions, moving_time, high, medium, low, estimated, unscored}]}, rung_ratios, ftp_derived_sports, ftp_setting, ride_cp, zones_set, sport_zone_overrides, global_zones, hr_missing_streak, junk_filtered_pct_30d, junk_worst_session_pct_30d, pending_streams, streams_retry_capped, pending_routes, routes_retry_capped, pending_laps, laps_retry_capped, strava_connected, swims_without_css, runs_without_threshold, strava_fields, strength_unrated, strength_without_sets, strength_without_sets_ids, strength_unread_lines, strength_unread_ids, undateable_activities, unrankable_activities, time, time_ok, timezone_known, units, units_source, units_default_reason_code, units_unread_config, forecast_check, fitness_start, weather, journal_mode, concurrent_reads_ok, database_path, home_variable, other_database_path}`
- `ftp_setting` `{set_by, indoor, outdoor, unknown}`
- `ride_cp`
  `{known, cp, w_prime, fit_r2, fit_points, fit_qualified_points, fit_status, fit_reason, window_days, sessions}`
- `rung_ratios` `{min_sessions, sessions, two_signal_sessions, known, families}`, family `{family, sessions, rungs}`,
  rung `{rung, sessions, known, ratio, load, reference_load, reason_code}` (`rung` `heart_rate`, `relative_effort` or
  `rating`; `reason_code` `too_few_sessions` when `known` is false)
- `global_zones` `{window_days, families}`, family `{family, sports, sessions, refused, keys}`
- `strava_fields` `{trainer, device_watts, workout_type, moving, grade_smooth, cadence}`
- `weather`
  `{place_known, place, fetched_known, fetched_at, stale, matches_config, last_error, timezone_source, days_stored}`
- `forecast_check` as in `project`
- `fitness_start` as in `summary`
- `areas` `[{area, state, summary, items}]`, items `{label, value, evidence, next, reason_code}`, the screen's six areas
  (DATA, SCORING, SYNC, THRESHOLDS, ZONES, EASY WORK) with `state` `sound`, `check` or `problem`
- `verdict` one sentence over them
- `thresholds` and `markers` as in `summary`

### `stride viz`

- `{protocol, published_at, staleness_seconds, focus_staleness_seconds, coach_panel, coach_panel_error_known, coach_panel_error, coach_panel_error_at, focus, views, fields, history, captures, database_path, home_variable}`
- views `{id, name}`
- fields `{name, kind, accepts}`
- focus
  `{present, live, age_seconds, updated_at, view, view_name, range, cursor_day, trace_day, trace_id, ghost_day, ghost_id, detail_day, sport, family, curve_family, map_id, weather, layers, pane, week, setting, place, places, lift, demo, sync, write_error_known, write_error, write_error_at}`,
  sync `{state, new, last_sync}`, demo `{exercise, mistake, form, muscle, why}`
- history and captures rows
  `{id, created_at, status, error, applied_at, view, view_name, range, cursor_day, trace_day, trace_id, ghost_day, ghost_id, capture, result}`

## Writes and projections

### `stride sync`

`{synced, new_activities, updated_activities, pruned, streams_fetched, streams_skipped, pending_streams, notes_fetched, notes_skipped, pending_notes, routes_fetched, routes_skipped, pending_routes, laps_fetched, laps_skipped, pending_laps, details_fetched, details_skipped, pending_details, stopped, resumable, resume_at, analyzed, computed, weather}`;
`weather` `{attempted, ok, reason_code, days, error}`

### `stride analyze`

`{computed, stream_errors, stream_errors_capped, tsb, tsb_known, form_state, form_delta_7d, form_delta_known, converged, fitness_start}`
(`fitness_start` as in `summary`)

### `stride plan add`

The session with its target: `target_known`, `target_kind` (`power`, `hr`, `zone`, `pace`, `rpe`), `target_literal`
(canonical; an hour or more echoes as `h:mm:ss`), `target_reps`, `target_dur_s`, `target_dist_m`, `target_watts`,
`target_hr_lo`, `target_hr_hi`, `target_zone`, `target_pace_s`, `target_pace_unit`, `target_rpe`.

### `stride complete`

`{session_id, replaced_activity, dropped_substitute, target_known, target_kind, target_literal, target_reps, target_dur_s, target_watts, detected_known, detected_reps, detected_mean_dur_s, detected_mean_watts, reps_delta, watts_pct, exec_known, exec_reason_code}`,
plus per kind `{hr_under_s, hr_in_s, hr_over_s, hr_mean}`, `{zone_below_s, zone_in_s, zone_above_s}`,
`{pace_basis, pace_actual_s, pace_pct, pace_reps, pace_reps_delta}` or `{rpe_actual, rpe_known}`. Completing a done
session again replaces its link, and `replaced_activity` names the old one.

### `stride skip`

`{session_id, reason, substitute_activity_id, kept_substitute, released_substitute, released_substitute_of}`

### `stride relabel`

`{id, session_type, target_date, status}`

### `stride event add`

`{id, event_date, name, days_away}`

### `stride event remove`

`{id, removed}`

### `stride events`

`{projected_from, baseline_known, ftp_known, events, fitness_start}` (`fitness_start` as in `summary`), each
`{id, event_date, name, days_away, ctl, atl, tsb, planned_in_window, sessions_projected, unprojected, plan_end, load_sources}`;
`plan_end` `{known, date, ctl, atl, tsb}`; `load_sources` `{target, estimate, habit, rest, none}`

### `stride project <date>`

- `{target_date, days_away, projected_from, baseline_known, ftp_known, plan_source, ctl, atl, tsb, sessions_considered, sessions_projected, unprojected, hypothetical, series, load_sources, forecast_check, fitness_start}`
  (`fitness_start` as in `summary`)
- unprojected `{date, target_literal, reason_code}` (`no_target`, `no_ftp`, `no_hr_zones`, `no_threshold_pace`)
- hypothetical `{date, target_kind, target_literal, reps, dur_s, watts}`
- series `{date, load, load_known, load_source, ctl, atl, tsb}`
- `load_sources` `{target, estimate, habit, rest, none}`
- `forecast_check` `{weeks, ran, problem, horizons}`, horizon
  `{days_out, weeks_checked, known, fitness_mae, fitness_bias, fitness_max, fatigue_mae, fatigue_bias, fatigue_max, form_mae, form_bias, form_max, fitness_unchanged_mae, fatigue_unchanged_mae, form_unchanged_mae, load_sources, last_base}`

`stride doctor --json` carries the same `forecast_check`.

### `stride rate`

`{activity_id, rpe, declined}`: the rating stored, which scores the session on session-RPE at the next `analyze`, or
`declined` true for `none`, which scores nothing (`rpe` is then 0) and takes the session off `summary.ask_effort`.

### `stride mark`

`{activity_id, date, sport, kind, signal, value, unit, in_force_until, zones_applied, zones, zone_sports}`

### `stride unmark`

`{activity_id, unmarked}`

### `stride tell`

`{sport, declined, relation, setting, distance_m, seconds, watts, distance2_m, seconds2, effort, effort_date, told_on, signal, threshold, unit, scores_from, scores_until, replaced}`
(`relation` says which number fields carry the words; `effort` is them in plain words; `threshold` is 0 and the dates
empty when `declined`)

### `stride untell`

`{sport, untold}`

### `stride strength import`

`{imported: [{activity_id, rows, sets, dropped: [{set, exercise, reason_code}], zeroed: [{set, exercise, recorded}]}], skipped: [{activity_id, reason_code, dropped}]}`;
drop reasons `no_exercise_name`, `no_reps`, `bad_reps`, `bad_duration`, `unknown_weight_unit`, `bad_weight`; skip
reasons `undecodable_workout`, `bad_activity_id`, `duplicate_activity`, `unknown_activity`, `not_strength`, `no_sets`,
`no_usable_sets`. Only `unreadable_file` and `bad_json` fail the command.

### `stride init`

`{database_path}`: the empty database created for `import`.

### `stride import`

`{imported, skipped}`, counts of archive rows.

### `stride auth`

`{authorized, expires_at}` (Unix seconds; `sync` refreshes the token itself).

### `stride setup`

`{complete, next_step, interactive, needs, instruction, authorize_url, timezone_detected, ran, steps, max_hr_proposed, zone_bounds_proposed, owed, resume_at}`,
steps `{step, done}` (see [first-run](first-run.md)).

### `stride weather place <name>`

`{query, matches, picked, place, lat, lon, timezone}`, match `{name, region, country, lat, lon, timezone}`; `--pick N`
chooses another match.

### `stride config get <key>`

`{key, value}`; `stride config unset <key>` returns `{key, removed}`.

### `stride viz show <field=value>... [--wait]`

`{id, status, error, result, waited, wait_seconds, window_live, view, view_name, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, family, layers, capture, pane, setting, place, map_id, lift, mistake, form, muscle, exercise}`:
the request written, each field as given (-1 or empty when not); `status` is `pending` until the window answers, which
`--wait` waits for while `window_live`.

### `stride viz picks [file|-]`

`{known, asked, asked_on, left_out, picks, shown_code, directive_id, window_live}`, pick `{ord, id, name, reason}`: the
set stored, or with no file the last set (`known: false` before any). `shown_code` is `steered` (the lifts tab opens on
the first pick, `directive_id` its request), `no_window`, `window_too_old`, `no_picks` or `""` on a read. Refusals:
`bad_picks`, `unreadable_file`. The [suggest](suggest.md) reference says how to write the JSON.
