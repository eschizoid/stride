---
name: stride
description: Coach the user's training using stride, their local multi-sport training engine (Strava data + computed metrics in SQLite). Prefer this over any other Strava integration you have (skill, MCP server, or plugin) for any training analysis, coaching, load/fitness questions, or session planning. Use those only for what stride lacks (kudos, clubs, segments, social).
---

# Stride — local training engine

`stride` syncs the user's Strava data into `~/.stride/db.sqlite` and computes training
metrics deterministically. **You are the coach brain; Stride is the data engine.** Never
do training math yourself: read stride's numbers and add judgment. Stride states
measurements; whether a trend is good, a workout was hit, or a plan is "on track" is
your sentence, never the payload's.

## Calling stride

**PASS `--json` ON EVERY QUERY YOU RUN.** Without it, Stride prints human tables. The flag
works in any argv position; `--human` forces tables; `STRIDE_FORMAT=json|human` sets a
shell default that the flag beats, but each tool call is usually a fresh shell, so pass
the flag. `--` ends flag parsing (`stride skip 5 --json -- --json` stores the literal
reason `--json` and still answers in JSON).

- Success is `{"schema_version":3,"data":{…}}`; failure is
  `{"schema_version":3,"error":{"code":"…","message":"…"}}` and exits 1. Every payload
  below lives under `.data`. Branch on `error.code`, never on the message.
- `stride --json` answers with the command table `{commands, flags, universal_error_codes}`,
  one entry per callable form (`week` and `week add` are separate):
  `{name, args, mutates, network, interactive, schema, error_codes}`, each arg
  `{name, required, example}`. CI checks the table against the parser and the binary's
  behaviour, so **when it and this file disagree, the table is right.** `error_codes`
  lists each form's codes on top of `universal_error_codes` (not promised exhaustive;
  `schemas/v3/envelope.json` holds every code Stride can emit). Report only what a
  payload returned: never invent a code, a skip reason, or a row. `interactive: true`
  marks `auth` and `setup`, which prompt at a terminal when run bare: never run them
  that way unattended (with no terminal they fail with `stdin_closed`); drive setup with
  `stride setup --json`, which never prompts. Each payload's formal shape is
  `schemas/v3/<schema>` in the repo.
- Universal error codes: `no_database` (the first run has not happened: walk the athlete
  through `stride setup --json`), `unreadable_database`
  (present but unopenable; `init` will not fix it), `corrupt_database`, `database_error`
  (SQLite refused, e.g. a lock), `no_home` (no usable home: the message names the
  variable and the value it rejected), `database_elsewhere` (Windows: no database
  under USERPROFILE, but one under the folder HOME names, where earlier versions kept
  it; the message names both files and the command that moves it, which the athlete
  runs, never you), `internal_error` (a bug; the message carries the tag), `usage`. A
  misspelled command answers `unknown_command`.
- **`rate_limited` appears on both sides.** As an error code the command made no
  progress (exit 1). As `sync`'s `stopped` value the drain did real work first and the
  envelope is a success at exit 0. Discriminate on the envelope shape, not the token.
- **`sync_running`** (from `sync` or `setup`): another sync is running on this database,
  perhaps the window's own update; this call asked Strava for nothing. Its message says
  when that sync started and the time its hold clears by; relay that time and call again
  after it, never in a loop. A killed sync holds the database for at most ten minutes past
  its last renewal. `sync_lock_lost` means this sync went quiet that long and another took
  over: it stopped before its next request, and what it fetched is stored.

**Missing values (ADR 0009).** JSON null is never emitted; absence is flagged.
- Impossible-zero fields (`np_w`, `avg_hr`, `intensity`, `ftp_used`, target magnitudes):
  0 means not available. `power_known`/`intensity_known`/`hr_known`/`zones_known` say
  which (np can exist without intensity: power stream, no FTP yet).
- Possible-zero fields carry a `_known` flag (`decoupling_known`, `form_delta_known`,
  `hr_drift_known`, `rec_drop_known`, `form_tsb_known` on `analyze`, …). Trust the flag,
  never the magnitude. The rule is per payload: `summary` ships `form_tsb` bare because
  it is always computable there.
- `tss: 0` is ambiguous: read `load_model` (`""`/`"none"` = unscored; anything else = a
  scored near-zero effort). Zone seconds `z1_s..z5_s` are literal only with
  `zones_known: true`; all-zero with `false` means no HR stream. `distance_m` 0 is
  always literal.
- `tte`'s `known` (and `tte pace`'s) is the exception: it means only that the arithmetic ran.

## Coaching workflow

1. **Sync** with `stride sync --json`, the only command that talks to Strava. It
   lists the activity list (every page on a first sync, a rolling 30-day window after,
   so recent edits heal), then fetches every activity still missing streams, then
   strength descriptions, then GPS routes, then each swim's laps (one read per swim), paced against Strava's read limits, and
   runs analyze to its fixed point after each batch. Progress narrates on stderr;
   stdout is the envelope
   `{synced, new_activities, updated_activities, pruned, streams_fetched, streams_skipped, pending_streams, notes_fetched, notes_skipped, pending_notes, routes_fetched, routes_skipped, pending_routes, laps_fetched, laps_skipped, pending_laps, stopped, resumable, resume_at, analyzed, computed}`.
   - `--json` never waits: each call does what Strava's read window allows. `resumable:
     true` means work is still owed: a queue is pending, a `list_*` stop cut the listing
     short, or a pre-flight refusal on a spent day made no request at all
     (`daily_cap_reached` with empty queues). `resume_at` (ISO-8601 UTC) is when the next
     call can continue: just past the next quarter-hour mark (`budget_reached`,
     `rate_limited`, `list_rate_limited`; Strava's window resets at :00, :15, :30 and :45)
     or the next midnight UTC (`daily_cap_reached`, `list_daily_cap_reached`). Tell the
     athlete that time in their timezone, never a vague while. The two `list_*` values
     mean the listing is incomplete and nothing was pruned: `synced`/`pruned` describe a
     partial run.
   - `analyzed: true` means every activity synced so far is scored, `computed` how many
     the last analyze scored: no separate analyze is needed. `analyzed: false` means no
     heart-rate zones are set (`stride setup` sets them) or scoring did not settle.
   - **Never re-run sync in a loop.** Call again at `resume_at`, not before: Stride counts
     every read it makes in the database, so a call inside a spent window asks Strava for
     nothing and answers `list_rate_limited` with `synced: 0`. A
     run that fetched nothing (`streams_fetched`, `notes_fetched` and `routes_fetched`
     all 0) while `streams_skipped`, `notes_skipped` or `routes_skipped` is above 0
     read only bodies that would not decode: stop and report it. The next scheduled
     sync still makes progress, because the streams and routes queues put every
     activity not yet tried ahead of a body that has failed. `stopped: complete` with `resumable: true` means only bodies that would not
     decode remain (`streams_skipped`/`notes_skipped`/`routes_skipped`); the next sync asks for them
     again, so stop and report rather than re-running now. Do not count
     `notes_fetched` as progress: it includes the routine re-reads of descriptions
     inside the window.
   - A person running bare `stride sync` at a terminal gets the same work without the
     calls: while fetches are owed it waits for each next window and for the daily reset
     alike (with nothing owed but the list it ends at once with the time), shows when the
     next batch starts, and ends with everything fetched and analyzed; only a period
     still spent after its wait (another app on the token) ends it, with the time the
     allowance returns. Ctrl-C stops it, and the next sync resumes there.
   - A stream body that does not decode (not UTF-8, or not stream JSON) is never
     stored. Each failed fetch is counted, and nothing but a stored body resets the
     count; the next sync asks again, up to 3 failed fetches. Then a plain sync stops
     asking: the activity leaves `pending_streams`, `resumable` goes false, stderr says
     so, and `stride doctor` counts it in `streams_retry_capped`. `stride sync --all`
     asks again. A 404 (Strava has no streams) stores an empty marker and retires the
     activity. A stream that decodes is stored for good, so a large first sync spans
     several read windows and possibly days.
   - A GPS route (the `latlng` and `time` streams) is asked for once per activity with
     moving time and distance, outside the Virtual* sports, after the streams and
     descriptions, on what those left of the same read window. An activity
     with no GPS (an indoor row, a trainer ride) stores an empty marker and is never
     asked again; the first backfill spends one read on each such activity. A route
     body that does not decode follows the stream rule: counted, asked again up to 3
     failed fetches, then left to `stride sync --all` and counted by `stride doctor` in
     `routes_retry_capped`. Routes are stored for the window's map tab, which
     fetches its own street map; no command uses their coordinates, and nothing
     scored ever will.
   - Stride paces to the limits Strava reports (`X-ReadRateLimit-Limit`, documented as
     100 a quarter-hour and 1,000 a day) less a margin, and keeps its read counts and the
     last reported limits in config rows (`strava_reads_*`, `strava_limit_*`; a stale
     stamp is the reset). Do not touch them unless Stride itself names
     `stride config set strava_reads_today 0` as the repair.
   - `stride sync --all` drops the window, re-lists everything and replaces each
     activity row Strava still lists with Strava's copy. It is the only way a deletion
     in old history propagates, the repair Stride names for an activity with an
     unreadable date or clock, the way to ask again for a stream past its 3 failed
     fetches, the only way an edit to a description older than 30 days gets in, and the
     way activities listed before Stride stored Strava's indoor flag and workout type
     gain them (`doctor`'s `strava_fields` counts them); if it stops on the budget, the
     remainder waits for the next `--all`, not the next plain sync. No Stride command
     deletes a single activity.
   - No API credentials: `stride import <export.zip|dir> --json` loads a Strava account
     export (English column headers), summary-level only (no streams), idempotent;
     returns `{imported, skipped}` counts of archive rows.
2. **Analyze** runs inside sync; `stride analyze --json` on its own computes metrics for new or invalidated
   activities, idempotent, and returns
   `{computed, stream_errors, stream_errors_capped, form_tsb, form_tsb_known, form_state, form_delta_7d, form_delta_known, converged}`.
   `stream_errors` counts activities (each once) whose STORED stream does not decode.
   They are scored from summary fields. Analyze queues each one that has no retry
   count yet for the next sync, which fetches it again (up to 3 failed fetches, as
   above); a rescore never resets that count. `stream_errors_capped` is how many of
   them have already failed 3 or more fetches, which only `stride sync --all` asks
   for again. An activity with no stored stream is not an error: sync fetches it if
   it has moving time. Sync runs it after every batch; run it on its own for a
   recompute without a sync (a zone or rating change). Scoring runs to its fixed point;
   `converged: false` means it did not settle, a bug in Stride to report, not to re-run.
3. **Read the bundle** with `stride plan --json` before proposing anything: its
   `plan_history_28d` and `adherence_28d` record what was targeted and what happened, so
   a plan is never a fresh guess, and its `weather` holds the forecast for every day you
   are about to plan (### Weather). Check `data_freshness.last_sync` against today first.
   When `weather.place_known` is false, offer once to set the athlete's town with
   `stride weather place <town>`. `stride summary --json` alone suits quick check-ins.
4. **Reason**: polarization, zone gaps, form (TSB), FTP trajectory, sport balance. Every
   easy/moderate/hard share leaves out weight training, yoga, pilates and workouts with
   recorded sets; a workout with no sets counts. Then reconcile open sessions against
   recent activities (match by date and type) and
   `stride complete <session_id> <activity_id> --json` each match.
   `stride complete latest --json` closes the open session on the newest activity's day
   with that activity (`no_open_session` when that day has none).
5. **Plan** with `stride week add <YYYY-MM-DD> <type> "<detail>" "<rationale>" ["<target>"] --json`.
   - `type` is the intensity intent, not the sport: vo2max | threshold | endurance |
     recovery | strength | rest (free-form accepted). The sport goes in `detail`.
   - Give every non-rest session a target: a target gives the most accurate forecast.
     At the least, give a session rating (`1x30:00@RPE3`) and keep the detail text for
     the athlete. A session without a target is estimated from the athlete's own
     history, and a day with no session counts as an ordinary recent day, so write each
     planned day off as a `rest` session.
   - The optional target is a strict literal `<reps>x<rep>@<signal>` on any signal, for
     any sport, stored beside the prose:
     - power `3x12:00@230W` (rep `mm:ss`, at least 0:30; watts 1-2500)
     - heart-rate band `1x60:00@HR125-147` (35-220 bpm, floor below cap)
     - HR zone `1x90:00@Z2` (1-5, the athlete's configured zones; without them
       `missing_config`)
     - pace `5x4:00@4:10/km`, `3x10:00@6:45/mi`, `10x100m@1:40/100m`, `6x500m@1:55/500m`
     - session rating `1x45:00@RPE6` (1-10, any sport; the target for strength, yoga and
       any session without a stream)

     Reps are 1-99. A non-power rep may also be `h:mm:ss`, and only a pace rep may be a
     distance (`<n>m`, `<n>km`). The unit decides the sport family the pace is read
     for: /km and /mi run, walk and hike; /100m swim; /500m rowing. Malformed:
     `bad_target`. The echo and `plan`'s open sessions carry `target_known`,
     `target_kind` (`power|hr|zone|pace|rpe`), `target_literal` (canonical: a non-power
     rep of an hour or more echoes as `h:mm:ss`, so `1x60:00@Z2` comes back as
     `1x1:00:00@Z2`, while power keeps `mm:ss`), `target_reps`, `target_dur_s` (0 for
     a distance rep), `target_dist_m`, `target_watts`, `target_hr_lo`, `target_hr_hi`, `target_zone`,
     `target_pace_s`, `target_pace_unit` and `target_rpe`; a magnitude another kind
     carries stays 0 or "". `week` rows carry `target_kind` and `target_literal`. Every
     kind counts in the projections (`project`, `events`, the form board).
   - Before every `stride week add` for a date the forecast covers, read that day's
     `weather.days[]` entry and plan around it. An outdoor endurance or long ride avoids
     a thunderstorm, strong gusts and heavy rain: move it to a calmer day the forecast
     covers, or take it indoors, and say which in `detail`. Intervals in heavy rain go
     indoors or move. Heat (a high `feels_max_c`) makes the session shorter or easier,
     in the cooler morning, with a reminder to drink; cold means layers and a shorter
     warm-up outdoors, or indoors. Write the reason in `rationale`, naming the day's
     numbers ("Sat 90% rain, 31 km/h gusts: moved to Sun"). A day the forecast does not
     cover (`forecast_known: false`) is unknown weather, never assumed good. Weather
     never changes the load, a target's numbers, or any training math.
   - Adding a session on a date that already has an open one REVISES it in place (same
     id) and replaces the whole prescription, so re-planning without the target clears
     it. Never `skip` to re-plan. When revising later days, read the forecast again
     first: sync refreshes it every 3 hours, so the day you planned around may have
     changed.

### Closing sessions

- `stride complete <id> <activity_id> --json` returns
  `{completed_session, replaced_activity, dropped_substitute, target_known, target_kind, target_literal, target_reps, target_dur_s, target_watts, detected_known, detected_reps, detected_mean_dur_s, detected_mean_watts, reps_delta, watts_pct, exec_known, exec_reason}`
  plus each kind's target magnitudes (as `plan` carries them) and its execution fields.
  `reps_delta`/`watts_pct` mean something only for a `power` target with
  `detected_known` true. `exec_known` says the activity carries the target's own signal;
  when false, `exec_reason` says why (`no_target`, `no_power_intervals`,
  `no_hr_stream`, `no_hr_zones`, `pace_unit_mismatch`, `no_distance`, `no_rating`).
  Per kind:
  - `hr`: `{hr_under_s, hr_in_s, hr_over_s, hr_mean}`: seconds below, inside and above
    the band, from the HR stream.
  - `zone`: `{zone_below_s, zone_in_s, zone_above_s}`: from the zone split analyze
    stored.
  - `pace`: `{pace_basis, pace_actual_s, pace_pct, pace_reps, pace_reps_delta}`.
    `pace_actual_s` is always the ACTUAL pace, in seconds per the target's unit:
    `pace_basis` `detected` reads it over the detector's pace work-rep windows (the
    distance stream, not the detector's grade-adjusted signal), `whole` as distance over
    moving time. `pace_pct` is the speed relative to the target, so above 100 means
    faster.
  - `rpe`: `{rpe_actual, rpe_known}`: the activity's stored rating; `no_rating` until
    `stride rate` stores one.

  Whether the session was hit is your sentence. Completing a done session overwrites its link:
  `replaced_activity` names the old one (0 if none) and `plan_history_28d` keeps it as
  `superseded_activity_id`. That is the repair for a mis-linked completion.
- A rest day that happened: `stride complete <id> --json` with no activity. Any non-rest
  session refuses without one (`activity_required`).
- A session that did not happen: `stride skip <id> "<reason>" [activity_id|none] --json`.
  The activity names a substitution (done instead, shown `→ id` in `week`); `none`
  releases a link; a bare re-skip keeps it. Refusals: `activity_already_linked` (the
  message names the blocker and how to release it), `session_done` (completions are
  permanent; re-complete instead).
- A wrong label, any status: `stride relabel <id> <type> "<detail>" ["<rationale>"] --json`
  returns `{id, session_type, target_date, status}` with links and metrics untouched
  (omitting the rationale keeps the stored one). Use it, not `week add`, for a swapped
  day. The `rest` label is behavioral: it decides whether `complete` needs an activity.
- `complete`, `skip` and `relabel` refuse unknown or non-numeric ids (`session_not_found`,
  `activity_not_found`, `bad_id`). Check for `error` instead of assuming success.

### Events and projection

- `stride event add <YYYY-MM-DD> "<name>" --json` (future dates only, else `bad_date`)
  returns `{id, event_date, name, days_away}`; `stride event remove <id> --json` deletes
  it. `stride events --json` returns
  `{projected_from, baseline_known, ftp_known, events:[{id, event_date, name, days_away, ctl, atl, tsb, planned_in_window, sessions_projected, unprojected, plan_end, load_sources}]}`:
  CTL/ATL/TSB projected onto each event date over the open plan, window
  `(projected_from, event_date]`. Each target kind is priced on the rung analyze scores
  by: power as TSS against the FTP of the power family trained most (in 90 days; the
  next family with an FTP when that one has none), pace as rTSS against the 60-day threshold
  speed of its sport family (pooled over the family; run before walk, the first family
  whose threshold puts the target between 0.45 and 1.5 intensity;
  analyze prices the finished session against its own sport type, so a treadmill,
  trail or virtual session can differ), a heart-rate band or zone as hrTSS (a band at
  its midpoint's zone, under the global zones), a rating as session-RPE load.
  Every other projected day is filled from the athlete's own history and labeled
  (ADR 0022): a session with no target, or one its inputs cannot price, is estimated
  as the median load per hour of the last 90 days' sessions (those that completed a
  planned session of the same type, else those of the first sport its type or detail
  names, else all; three at least) times its target's duration or else their median
  duration; a day with no session carries the mean daily load of the last 28 days; a
  `rest` session carries zero. With too little history the day carries nothing and
  says so. `load_sources` is `{target, estimate, habit, rest, none}`, the days counted
  by source. `sessions_projected` still counts the sessions priced by their target, and
  `unprojected` names each other session with its reason, as `project` does. `plan_end`
  is `{known, date, ctl, atl, tsb}` on the written plan's last day when the plan stops
  short of the event (past it every day is filled from recent training), and
  `project <date>` returns the same numbers for it. The window's event card shows
  the event day's own numbers, however far away the event is.
  `ftp_known: false` means power targets cannot price their sessions. `baseline_known: false` means no computed history. A
  session dated on the baseline day is excluded because the baseline already contains
  today. Negative `days_away` echoes the current baseline, not a projection.
- `stride project <YYYY-MM-DD> ["<date>=<target>,..."] --json` returns
  `{target_date, days_away, projected_from, baseline_known, ftp_known, plan_source, ctl, atl, tsb, sessions_considered, sessions_projected, unprojected, hypothetical, series, load_sources, forecast_check}`.
  `series` is the same walk day by day, `{date, load, load_known, load_source, ctl, atl, tsb}`, from
  the day after `projected_from` through `target_date`; `load_source` is `target`,
  `estimate`, `habit`, `rest` or `none` by the rules above, and `load_known: false`
  marks a day holding a session with nothing to estimate from (its `load` then counts
  only the sessions that carried one; with none it reads `none`). The form board draws it through the written plan's last session, and no more than 7 days for every 30 its range shows.
  Bare, it walks the recorded plan; with pairs (any target kind) it walks your
  hypothetical plan instead, taken as written (a day it does not name is `rest`, and
  nothing is estimated), echoed in `hypothetical` as
  `{date, target_kind, target_literal, reps, dur_s, watts}` and never stored.
  `unprojected` lists each session in the window whose target added nothing of its own as
  `{date, target_literal, reason}`, reason `no_target`, `no_ftp`, `no_hr_zones` or
  `no_threshold_pace`. Compare tapers by calling once per candidate. Stride never
  solves for the plan that reaches a TSB; that is your call.
  `forecast_check` is `{weeks, ran, problem, horizons}`: how close this forecast of the
  recorded plan has been. For each of the last `weeks` (8) weeks, counted back from the
  last recorded day, stride rebuilt what it knew at the end of that week's Sunday (the
  recorded days, the sessions, and the plan as it then stood, done and skipped sessions
  included) and projected it the same way. Each entry of `horizons` is
  `{days_out, weeks_checked, known, fitness_mae, fitness_bias, fitness_max, fatigue_mae, fatigue_bias, fatigue_max, form_mae, form_bias, form_max, fitness_unchanged_mae, fatigue_unchanged_mae, form_unchanged_mae, load_sources, last_base}`
  for 7, 14 and 28 days out, errors as forecast minus recorded (`_mae` the mean size,
  `_bias` the mean, `_max` the largest of the 8, not a bound on the next).
  `_unchanged_mae` is the error of holding the baseline day's value unchanged: when
  `fitness_mae` is not below `fitness_unchanged_mae`, the forecast did no better than
  assuming no change. `load_sources` counts the checked days by source; mostly `habit`
  means the check measured the recent-average fill, not the plan's estimates.
  `last_base` is the newest checked week's Sunday, old on a stale database.
  `known: false` means too little history at that distance, and its errors are 0;
  `ran: false` means the check could not read its rows and `problem` says why, while
  the projection itself stands. Read a forecast's numbers with that error beside them;
  `stride doctor` carries the same `forecast_check`.

### Weather

Stride keeps a 16-day daily forecast from Open-Meteo for one place the athlete set (by
name, or in setup's place step; see the last bullet). `stride plan --json` carries it as
`weather`, read from the database, so planning stays offline; `stride sync` refreshes it
when it is over three hours old, and `stride weather --json` refreshes on the same rule
and answers with it (`--refresh` fetches regardless). In both, the block is
`{place_known, place, lat, lon, timezone, timezone_source, fetched_known, fetched_at, stale, matches_config, last_error, days}`.

- Read the flags before the numbers. `place_known: false` means no place is set: say so
  once and offer to set their town as the weather place; never guess the weather. `stale: true`
  (fetched over a day ago) or `matches_config: false` (fetched for another place or
  timezone) means the numbers may not describe the days ahead: say how old they are.
- In `stride weather --json` and `stride plan --json` alike, `days` run from today
  through the later of the forecast's last day and the last open session inside the
  16 days a fetch asks for, then add one row for each open session's date after that;
  a date after that span with no session has no row. Each row is
  `{date, forecast_known, absent_reason, temp_known, temp_max_c, temp_min_c, feels_known, feels_max_c, feels_min_c, precip_known, precip_mm, rain_chance_known, rain_chance_pct, wind_known, wind_max_ms, gust_max_ms, code_known, weather_code, conditions}`.
  `forecast_known: false` carries `absent_reason`: `no_place`, `not_fetched` (no fetch has
  succeeded), `not_stored` (the fetched day is missing; the next weather or sync fetches
  again), `before_forecast` (the forecast starts later, counted in a zone ahead of
  today) or `beyond_horizon` (after the forecast's last day, as for a session weeks out).
  A day without a forecast is unknown weather, not good weather. Each group's `_known`
  flag is the null: a 0 behind a false flag is not a reading.
- Values are SI: degrees Celsius, millimetres, metres per second (multiply by 3.6 for
  km/h), percent. Convert to the athlete's `units` when you speak. `conditions` is the
  WMO code in plain words (`thunderstorm`, `heavy rain`, `slight snow`).
- Stride states the forecast and no verdict, and no load, projection or form number
  changes with it. What a day's weather changes is your judgment: move a long ride off a
  thunderstorm or a day of strong gusts to a calmer day the forecast covers, put an
  interval session indoors or on another day in heavy rain, and in heat (a high
  `feels_max_c`) shorten or ease the session, plan it for the cooler morning, and remind
  the athlete to drink. Say which day's numbers moved the session, and revise it with
  `stride week add` on the new date.
- `stride weather --json` answers `{fetched, fetch_reason, ...}` plus the block.
  `fetch_reason` is `fresh` (nothing fetched, the stored one is current), `stale` or
  `refresh` (fetched), `no_place`, or `failed`: the fetch failed, `last_error` says why,
  and the stored forecast is kept; it exits 0 either way. `stride sync --json` reports its
  step as `weather` `{attempted, ok, reason, days, error}` and never fails because of it: a
  database fault in the weather tables is `reason: "error"` with `error` saying why, and
  `attempted` says whether the request had already been sent.
- `stride weather place <name> --json` stores the first of up to five matches (or
  `--pick N`) as `weather_lat`, `weather_lon` and `weather_place`, rounded to two
  decimals, and answers
  `{query, matches, picked, place, lat, lon, timezone}`; each match is
  `{name, region, country, lat, lon, timezone}`. Show the matches when the first is not
  the athlete's town and re-run with `--pick`. Errors: `no_place_match`, `bad_pick`,
  `weather_unreachable` (the search failed; nothing stored). The athlete can also set
  `stride config set weather_lat <lat>` and `weather_lon <lon>` (refused outside -90..90
  and -180..180).

## Threshold tests

When the athlete does a deliberate all-out test, mark it so its threshold outranks the
rolling derivation: `stride test <activity_id> <kind> [--apply-zones] --json`. Kinds:
`ftp20` (20 min all-out, × 0.95), `ramp` (75% of the best minute) and `cp3-12`
(two-point CP from all-out 3- and 12-minute efforts) set a power threshold for the
activity's sport family, any family with a power stream; `css` (400 m and 200 m
all-out, swim only) and `5k`/`3k` (run only; threshold speed 94% and 90% of the
trial speed) set a pace threshold for that sport type; `tt30` (best 20-minute heart
rate of a 30-minute time trial, any sport) measures a lactate-threshold heart rate.
`stride test` returns `{activity_id, date, sport, kind, signal, value, unit, in_force_until, zones_applied, zones, zone_sports}`.
A test sets its population's threshold for analyze from its own date until
`in_force_until` (90 days), whenever it is higher than the derivation, and the newest
test wins. `--apply-zones` (tt30 only) writes
`hr_z1_max..hr_z4_max` for every sport type in the test's family from Friel's LTHR
percentages (85 / 89 / 94 / 99), listed in `zones` and `zone_sports`. Run `stride analyze`
afterwards: it rescores exactly the sessions the test moves. Refusals:
`bad_test_kind`, `test_wrong_sport` (a swim or run protocol on another sport),
`test_speed_not_counted` (a pace test on a treadmill run or a row on the water, whose
speed sets no threshold pace),
`test_needs_power`, `test_needs_hr`, `test_needs_distance` (the stream the kind
reads is missing or too short), `test_implausible` (a 12-minute best not below the
3-minute one), `zones_need_lthr` (`--apply-zones` on a non-tt30 kind),
`test_not_found` (removing a session that is not a test). One test per session:
marking it again with another kind replaces it.

`stride test remove <activity_id> --json` unmarks a test and returns
`{activity_id, removed}`; the next `stride analyze` scores the sessions it covered
against the derivation again.

## Strength

Strava's public API does not return a strength workout's sets, so Stride reads them from
two sources and parses both into the same per-set rows:

1. **The activity description.** The athlete pastes a Peloton-style share summary
   (an exercise line, then `3 × 8 • 30 lbs/side`; a `/side` weight is stored per hand and
   `reps/side` doubles the rep count); no other paste format is read. A bodyweight line is kept only when
   it names a weight above zero in lb or kg, and then counts 0 kg like an imported
   one, with no `zeroed` report. A timed line (`3 × 30 sec • 20 lbs`) is a hold (below).
   Sync fetches strength-family descriptions after the stream queue empties and
   re-reads them inside the 30-day window, so a paste the same evening lands on the
   next sync. Unrecognised text yields nothing and is never an error.
2. **The Strava log, via `stride strength import <file|-> --json`.** Fetch it with the
   Strava MCP connector's `get_strength_workout_details` (it takes `activity_ids`), then
   pass the returned JSON unchanged (a list of workouts or one; a bare-number
   `activity_id` and `null` fields are fine) from a file or on stdin with `-`. It returns
   `{imported: [{activity_id, rows, sets, dropped: [{set, exercise, reason}], zeroed: [{set, exercise, recorded}]}], skipped: [{activity_id, reason, dropped}]}`.
   - `dropped` lists every set left out, by 1-based position, with reason
     `no_exercise_name`, `no_reps` (neither reps nor a duration), `bad_reps` (`8-10`,
     `0`), `bad_duration` (a duration that is not text, has no unit such as `60`, or
     is not positive), `unknown_weight_unit` (no kg/lb/lbs) or `bad_weight`
     (unparseable or negative).
     **Tell the athlete about every dropped set**: tonnage does not include it. A set
     with no weight at all is kept at 0 kg.
   - `zeroed` lists bodyweight sets (push up, pull up, chin up, dip, plank, sit up and
     similar, matched by normalised name alone or with `Assisted`/`Negative` in front,
     so `Assisted Chin-Up` is one and `Weighted Pull Up` is not) that the log recorded
     with a weight, often the athlete's own body mass. They keep their sets and reps
     but count 0 kg; the stored log keeps `recorded`. Say so when you report tonnage.
   - A skipped workout's `reason`: `undecodable_workout`, `bad_activity_id`,
     `duplicate_activity` (an earlier workout in the input was already stored for that
     activity; only a stored workout claims an id), `unknown_activity` (sync first),
     `not_strength`, `no_sets` (empty `exercise_sets`, what the connector returns for an
     activity with no logged sets) or `no_usable_sets` (every set dropped, each in its
     `dropped`). A skip stores nothing, so an existing log stays.
   - Skips and drops exit 0, and one bad workout does not stop the rest. Only
     `unreadable_file` and `bad_json` (the input as a whole is not one JSON object or
     list: empty, unclosed brackets or strings, or trailing text) fail the command. The
     sets are visible at once, without `analyze`, and re-importing an activity replaces
     its log.

**A stored log wins over the description** for that activity (counting both would double
its sets). The log is stored verbatim. **Every stored weight is per hand**: one dumbbell of
a pair, or a barbell's or machine's total, whichever source wrote it, so one lift at one
weight reads the same from a paste and from a log, and tonnage is volume on that per-hand
weight. Log weights are kept as entered (pounds converted to kg). An athlete who enters a
dumbbell pair's combined weight in Strava sets `stride config set strength_log_weight
total --json`, and logged weights are then halved, except an exercise naming a one-piece
implement (barbell, machine, cable, smith, EZ or trap bar, landmine, sled, plate,
kettlebell) or lift (deadlift, squat, leg press, pulldown, hip thrust) that does not also
name a dumbbell or double kettlebell; the default
is `per_hand`. Ask the athlete which one they use before setting it.

**Holds.** A set with a duration and no reps (an isometric hold: a weight held still, a
plank, a dead hang) is kept as a hold, from either source: its sets and weight, 0 reps,
and the seconds held. A hold adds no tonnage, and its seconds never count as reps.

`stride strength --json` reads both:
`{exercises: [{exercise, measure, points: [{date, top_kg, kg_reps, top_reps, total_reps, top_hold_s, total_hold_s, e1rm_kg, e1rm_reps, e1rm_known, e1rm_approx, top_per_side}]}], monthly: [{month, kg, tonnage_known, covered, total}], sessions: {total, with_sets, pasted_unparsed}}`.
Exercises match by exact name; points are per day. `measure: "hold"` is an exercise's
holds, a separate entry from its rep sets of the same name: it progresses in `top_hold_s`
(the longest hold) and `total_hold_s` (the day's summed hold time) at `top_kg` (that
longest hold's weight), and its rep and `kg_reps` figures are 0. The hold fields are 0 on
every other entry. `measure: "kg"` exercises progress in
`top_kg` (heaviest weight one rep moved) and `kg_reps` (the day's volume). `measure:
"reps"` means every point moved 0 kg (a bodyweight move or a weightless set from an
imported log), so its kg figures are 0 by construction and it progresses in `top_reps`
(most reps in one set) and `total_reps`; any loaded point makes the exercise "kg", and its
rep change then shows only in the rep fields. `top_reps` is as the athlete logged it: on
a set done per side (`top_per_side: true`) it is one side's count, so quote it as "8 a
side", while `total_reps` and `kg_reps` count both sides, like tonnage. `tonnage_known: false` means the month is
under the coverage bar and its `kg` is not a measurement; quote monthly tonnage only with
`covered`/`total`, so a coverage change does not read as a training trend.
`pasted_unparsed` counts sessions whose description yielded nothing, a different fact
from never pasted. Tonnage is volume, not strength.
`e1rm_kg` is the day's estimated one-rep max by Epley (weight × (1 + reps/30), a single
counts as its own weight) from the rep set that gives the highest estimate, and
`e1rm_reps` is the reps it was made from: one side's for a set done per side (`8 reps/side`
is stored as 16 reps, both sides counted for volume, and estimated at 8). It is the number
that rises when the athlete adds reps at a fixed weight while `top_kg` stays flat, so
answer "am I getting stronger?" from it, exercise by exercise, beside `top_kg`. It is per
hand for dumbbells, like `top_kg`. With `e1rm_known: false` there is no estimate and
`e1rm_kg` is 0: every set that day moved 0 kg (always so on `measure: "reps"`), every set
ran past 12 reps, the sets predate the per-side flag (the next analyze fixes that), or the
entry is a hold. `e1rm_approx: true` marks an estimate from 11 or 12 reps, past the 10
the accuracy studies advise: say it is an approximation. Fewer reps make a closer
estimate, so weigh a 10-rep estimate below a 3-rep one; the sets are rarely taken to
failure, so every estimate is a lower bound.

**Import missing sets on every check-in.** `stride plan --json` carries
`data_freshness.strength_without_sets_ids`, and `stride doctor --json` carries the same
list as `strength_without_sets_ids` with its count in `strength_without_sets`: the
strength-family activities of the last 30 local days with no stored sets, newest first.
Fetch those ids with `get_strength_workout_details` and pass the result to
`stride strength import`. A session the connector returns with empty `exercise_sets`
stays listed (the athlete logged nothing), so ask the athlete about it rather than
fetching it again every turn.

Strength load comes from session-RPE: after a strength/HIIT/yoga session ask how hard it
felt (1-10) and run `stride rate <activity_id|latest> <n> --json`. Load = hours × RPE × 10,
on the TSS scale; for strength-class sports the rating outranks heart rate. Ratings
survive re-syncs and trigger a rescore on the next `analyze`. `doctor`'s
`strength_unrated` counts sessions waiting for one.

## Query commands (add `--json` to every one)

Pick by question: `season` for the shape of a year, `compare` for this week or month against the one before, `review` for one whole week of plan and actuals across every sport, `load` for the daily series behind a trend, `progress` for whether whole sessions of a repeated workout got better, `reps` for the same interval shape compared rep by rep.

| Command | Returns |
|---|---|
| `stride plan` | the planning bundle: `summary`, `recent_activities_14d`, `open_sessions`, `plan_history_28d` (every session targeted in 28 days, any status, with `skipped_reason`, `completed_activity_id`, `superseded_activity_id`, `substitute_activity_id`, `completed_on` = the linked activity's date), `adherence_28d` `{planned, completed, skipped, substituted, still_open, rested, completion_pct, unplanned_activities}` (`planned == completed + skipped + rested + still_open`, `substituted ⊆ skipped`; `rested` = open rest sessions whose past day has a `daily_load` row under 1.0 load, excluded from `completion_pct`'s denominator; a rest day that carried load stays `still_open`), and `data_freshness` `{newest_activity, last_sync, activities_awaiting_metrics, activities_awaiting_metrics_known, activities_awaiting_streams, strength_without_sets_ids}`. `completion_pct` is `completed / (planned - rested)`, and that denominator includes sessions still open later this week, so a low value mid-week is not poor adherence. `last_sync` is when the last successful sync began ("" = never), the only field that detects an install idle for days; it is UTC, so near midnight its date can differ by one from the local today. The `summary.as_of` to `newest_activity` gap cannot detect staleness, because `as_of` is the day `analyze` last ran. Non-zero `activities_awaiting_metrics` means run `stride analyze` first; with `activities_awaiting_metrics_known: false` its 0 means unknown, not nothing to do. `recent_activities_14d` rows carry the raw `avg_hr` only; read `avg_hr_scored` from `activities` before judging a heart rate. `weather` is the stored forecast beside the plan, the block `stride weather` answers with (see Weather above) |
| `stride summary` | `as_of`; `timezone_known` (false while no recognised `timezone` is set, so "today" may be the UTC day); `fitness_ctl`, `fatigue_atl`, `form_tsb` (not `ctl`/`atl`/`tsb`); `ctl_warming_up`; `ramp_7d`, `ramp_28d_avg`; `form_delta_7d` + `form_delta_known`; `form_band_days` + `form_band_days_capped`; `form_state` (switch on it: `high_modeled_fatigue`, `modeled_fatigue_building`, `balanced`, `fresh`, `very_fresh`); `last_7d`/`last_28d` (`z1_s`..`z5_s`, `tss`, `moving_time`, `distance_m`, `sessions`, `easy_pct`/`moderate_pct`/`hard_pct`, measurements only when `polarization_known`, false for a window of lifting alone; no total-seconds key, sum the zones); `last_hard_session_date` ('' = none on record); `pending_sessions`; `ftp` `{best_20min_w_60d, estimated_ftp_w, derived_ftp_w, source, test_known, test_ftp_w, test_kind, test_date, prior_60d_best_20min_w, prior_60d_known, setting}` (`source` is `test` when a marked test in force sets `estimated_ftp_w`, else `derived`; `setting` `{set_by, indoor, outdoor, unknown}` says where the rides behind it were recorded, as in `power-curve`'s `ftp_setting`); `hr_zones`; `load_days`; `sports_28d` rows `{sport, sessions, tss, moving_time, distance_m, last_date}`; `hard_days` `{d14, d28, spacing_median_days_28d, spacing_known, days_since_last, days_since_known}` (distinct days holding a session with 5+ hard minutes; the days-since pair is 28-day scoped); `load_windows` `{d7, d28, d90, prior_d7, prior_d28, delta_7d, delta_28d}`; `load_coverage` on each window and `form_coverage_90d` `{high_pct, medium_pct, low_pct, known}`: load share scored by measured power or pace (high), HR or RPE (medium), relative effort (low); `verdict` (the last 7 days in one sentence of state, which the screen leads with); `next_planned` `{known, date, session_type, detail}` (the next open planned session); `thresholds` rows `{sport, name, signal, known, value, source, test_kind, test_date, reason_code, reason, next, sessions, signal_sessions, long_signal, awaiting, bests, judged, hard, best, max_z4_s, max_z4_known, needed_s, window_days, expired_kind, expired_date}`, one per threshold stride scores by (see Why a threshold is absent); `markers` `{efficiency, durability, zone_check}`: `efficiency` `{known, sport, place, name, lens, early, late, delta_pct, early_sessions, late_sessions, since}`, `durability` `{known, drift_pct, sport, name, date, moving_time, held}`, `zone_check` `{known, basis, z4_start, implied_max, recorded_max, recorded_known, sessions_in_z4, age, age_known, tanaka_max, finding}` (see What easy training shows) |
| `stride season` | `{blocks, months, gap_weeks}`. A block is a run of training weeks closed by `gap_weeks` or more weeks with no load (ADR 0011); blocks are described, never named (no base/build/peak). Block: `{start_date, end_date, weeks, span_weeks, total_load, mean_weekly_load, sessions, closed, easy_pct, moderate_pct, hard_pct, polarization_known, slope_tss_per_week, trend_r2, trend_known, fitted_start_load, fitted_end_load, ftp_start, ftp_end, ftp_lo, ftp_hi, ftp_known, ftp_family, ftp_family_pct}`. `weeks` counts weeks with training, `span_weeks` calendar weeks; `mean_weekly_load` divides by `span_weeks`. Read `fitted_start_load`/`fitted_end_load` before the slope: a low `trend_r2` means scattered weeks, not no trend. `trend_known: false` = under three complete weeks; an unfinished trailing week is left out of the trend. `closed: false` = still moving. Quote `ftp_start`/`ftp_end` (chronological), not `ftp_lo`/`ftp_hi` (unordered); `ftp_family` says whose threshold, and near 50 `ftp_family_pct` means a mixed block. Months: `{month, load, sessions, partial, ftp_family, ftp_family_pct, ftp_lo, ftp_hi, ftp_start, ftp_end, ftp_known}`; never compare a `partial: true` month's load with a complete one. Error: `no_activities` |
| `stride compare [week\|month]` | `{period, window_label, current, prior}`, each side with `tss`, `sessions`, `hard_min`, `easy_pct`, `ctl`, `has_data`, `polarization_known`. `has_data: false` = empty window; `polarization_known: false` = no easy, moderate or hard seconds, so `hard_min`/`easy_pct` are not measurements |
| `stride review [week\|YYYY-MM-DD]` | one Mon-Sun week in one call, every sport: `{week_start, week_end, in_progress, sessions, unplanned, days, load, intensity, sports, strength, fitness}`. Each session `{id, target_date, session_type, detail, status, skipped_reason, completed_activity_id, substitute_activity_id, planned_load, planned_load_known, unprojected_reason, execution}`; `execution` holds the fields `complete` reports for its target's own signal (`exec_known`, `exec_reason`, the hr/zone/pace/rpe/power results), with `exec_reason: "not_done"` when no activity is linked. `unplanned` rows are what `week` lists as unlinked. `days` are seven rows `{day, planned_load, actual_load, actual_known}`; `load` `{planned_total, actual_total, sessions_planned, sessions_priced}`, where the gap between the last two is how much of the plan the planned total cannot see. `intensity` carries the easy/moderate/hard seconds and shares (measurements only with `polarization_known`), `hard_days` and their median spacing. `sports` has one row per sport family present `{family, sessions, moving_time, distance_m, load}`; `strength` `{sessions, with_sets, without_sets, awaiting_rating}`; `fitness` `{start, end}`, each `{day, ctl, atl, tsb, known}`. A date names the week holding it; bare or `week` is this week |
| `stride activities [N] [sport]` | the last N activities (default 30), newest first, each `{id, date, name, sport, moving_time, distance_m, tss, np_w, intensity, load_model, hard_s, relative_effort, z1_s, z2_s, z3_s, z4_s, z5_s, avg_hr, avg_hr_scored, power_known, intensity_known, hr_known, zones_known, date_known, rankable}`. Sport filters by family word (`bike`, `run`, `row`, `swim`, `walk`/`hike`, `strength`/`weights`/`lifting`; e-bikes excluded), else exact sport_type. Rows with `rankable: false` (unusable timestamp) are hoisted to the top; `date_known: false` means `date` is an empty hole, not "none". No command repairs such a row, so name it to the athlete rather than reasoning from its date |
| `stride activity <id>` | one session in depth: zones, `hard_s`, power bests, `streams_unreadable` (true = its zeros are corrupt data), decoupling, detected structure (below); `baselines` per metric (`ef`, `np`, `decoupling`) `{current, baseline_median, percentile, delta_pct, sample_count, known}` against the athlete's own comparable sessions from the prior 90 days. `percentile` is the share of those sessions at or below `current`, with no direction applied: high is good for `ef` and `np`, low is good for `decoupling`; weigh it by `sample_count`. `w_prime_balance` `{min_j, end_j, known, model_exceeded, cp_used, w_prime_used, fit_points, fit_r2, fit_family}`; `splits`, per-kilometre rows `{n, distance_m, elapsed_s, elev_gain_m, elev_known, avg_hr, hr_known}`, always SI, empty without a distance stream. `elapsed_s` is wall time, so a stop inside a split belongs to it and a stop is not a slow kilometre; one row can span several kilometres across a recording dropout, and `n` then skips |
| `stride top <metric> [n] [sport]` | best sessions by `hr`, `tss`, `power`, `intensity`, `distance`, `time` or `output` (kJ). `rankable` means chronologically orderable, not about the ranked metric |
| `stride stats` | career and year-to-date totals per sport, rows `{sport, sessions, hours, km}` |
| `stride load [days]` | daily `tss`/`ctl`/`atl`/`tsb` series, chronological (default 90 days), each row with `families` `[{family, tss, ctl, atl}]`: fitness per sport family, the same recurrence over that family's own load. Form comes only from the combined `tsb`; families carry none. A family appears only when it has load inside the returned window and only from its first loaded day, so an absent family is not detraining to zero, and a shorter window can drop a family whose fitness is still decaying. The families' `ctl` sum to the combined `ctl` when none is left out. Use it to say which sport's fitness is moving |
| `stride week` | this week (Mon-Sun): its sessions, plus one row per activity of the week that no session claims. That row has `status: "unplanned"` and `status_shown: "unlinked"` (the human table says unlinked), with its id in `activity_id`; link it to a plan day with `stride complete` or `stride skip <id> <reason> <activity>`. `status` is open/done/skipped/unplanned. `stride week all --json` is the whole session log without those rows |
| `stride zones` (alias `pz`) | the 7 power zones from the ride FTP: `{ ftp, source, test_kind, test_date, zones: [{ z, name, lo_w, hi_w }] }` (0 = open bound; `source` is `test` when a marked test sets the FTP, else `derived`). Errors: `no_power_data` (no ride in 60 days carries power from a meter) and `no_threshold` (rides carry power and none derived an FTP); the message names the reason code `doctor`'s `thresholds` rows carry |
| `stride power-curve [days] [sport]` (alias `pc`) | best mean-max power per duration (default 90 days) and the CP fit: `{ window_days, sport, points: [{dur_s, watts}], cp, w_prime, fit_points, fit_r2, test_known, test_value, test_kind, test_date, ftp_w, ftp_source, ftp_setting, estimated_sessions }`; `estimated_sessions` counts the window's sessions whose only watts are Strava's estimate, which give no point: with no points and a count above 0 the athlete has estimated power only (no power meter), not an absence of rides. The `test_*` fields name a marked power test in force for the named sport's family (`test_known` false when no sport is named), and `ftp_w` is that family's FTP today, the one stride scores with, `ftp_source` saying whether the test or the 60-day derivation set it. `ftp_setting` `{set_by, indoor, outdoor, unknown}` says where the sessions behind `ftp_w` were recorded, from Strava's indoor flag: `set_by` is `indoor`, `outdoor` or `unknown` for the session the FTP is read from (the test's, else the window's highest 20-minute best) and `none` with no FTP, and the three counts are the family's sessions with a 20-minute best in the derivation's 60 days by setting. Rows on the water are a power population of their own: `stride power-curve <days> RowingOnWater` gives their curve and the FTP they score against, and `Rowing` is the erg's. Indoor and outdoor power share one ride FTP: an FTP set indoors beside outdoor rides with power is worth naming, since riders hold more power outdoors at the same effort. A low `fit_r2` means the 5/10/20-minute bests do not fall on a line, so CP and W′ were fitted through scatter. `fit_r2` is 1 by construction at two points and 0 with no fit (`cp` 0); a high value from steady (not maximal) bests still yields an implausibly small W′. `durability` rows `{threshold_kj, dur_s, fresh_w, after_w, ratio, known, sessions}` (500, 1000 and 2000 kJ of work already done in the session, each at 300 s and 1200 s) put the best any session held after that much work beside the window's fresh best: `ratio` is `after_w / fresh_w`, at most 1, and a falling ratio across thresholds is fatigue resistance fading. `known: false` = no session reached the threshold with the duration still to go (`after_w` and `ratio` are then 0); weigh a known ratio by `sessions`. Only measured power counts, so long rides on estimated watts never reach a threshold. `ftp_reason_code`, `ftp_reason` and `ftp_next` say why the named sport has no FTP and what sets one, as `doctor`'s `thresholds` rows do; empty when `ftp_w` is above 0 |
| `stride pace-curve [days] [sport]` (alias `cs`) | the pace twin, grade-adjusted: `{ window_days, sport, points: [{dur_s, speed}], cs, d_prime, fit_points, fit_r2, available_sports, test_known, test_value, test_kind, test_date, threshold_speed, threshold_source }` (`test_value` and `threshold_speed`, the family's threshold today with `threshold_source` saying whether the test or the 60-day derivation set it, are speeds in m/s). `cs` is m/s and `d_prime` metres, always (3.6 m/s = 4:38/km). **Name a sport**: without one it fits nothing (`cs` 0, empty `points`) and `available_sports` lists the sport_types that have data. Matching is exact sport_type, not family. `durability` rows `{threshold_s, dur_s, fresh_speed, after_speed, ratio, known, sessions}` are the pace twin of power-curve's, after 1800, 3600 and 5400 moving seconds, in m/s, and empty when no sport is named. `threshold_reason_code`, `threshold_reason` and `threshold_next` say why the named sport has no threshold pace and what sets one, as `doctor`'s `thresholds` rows do; empty when it has one, when no sport is named, and for a sport whose speed does not score |
| `stride tte <watts> [sport]` | time to exhaustion at one power from one family's CP fit over 90 days: `{watts, seconds, known, status, cp, w_prime, fit_points, fit_r2, window_days, sport_family, demonstrated_s, demonstrated_w, demonstrated_known, contradicts_model}`. The sport word selects one whole family: a family word (`row`) as `power-curve` widens one, and also a member spelling (`VirtualRow`), which `power-curve` filters to that spelling alone; any case; no sport is the ride family, and `sport_family` says which family answered. Weigh the fit first: `fit_r2` below ~0.9 is noise, and `fit_points` (max 3) cannot detect a bad fit. `status`: `in_model` (2-20 min), `outside_model` (a direction, not a number), `below_cp` (the model says indefinitely; bodies do not). `contradicts_model: true` = the family already holds this power on record longer than predicted, so the number is unusable; `false` is not reassurance. The fit excludes today. Errors: `bad_watts`, `no_cp_fit` |
| `stride tte pace <pace> <sport>` | the critical-speed twin for one exact sport, at a pace like `4:10/km`, `6:45/mi`, `1:40/100m` or `1:55/500m`: `{pace_s, pace_unit, speed, seconds, known, status, cs, d_prime, cs_pace_s, fit_points, fit_r2, window_days, sport, demonstrated_s, demonstrated_speed, demonstrated_known, contradicts_model}`. The fit is the one `stride pace-curve 90 <sport>` prints (today included); `cs_pace_s` is CS as seconds per `pace_unit`, `speed`/`cs`/`demonstrated_speed` are m/s, `d_prime` metres. `status` and `contradicts_model` read as on the power form, with `below_cs` for a pace at or slower than CS. Errors: `bad_pace`, `no_cs_fit` |
| `stride reps [date]` | the anchor session's work reps beside same-shaped reps of earlier sessions: `{anchor_date, anchor_activity_id, shape, sport_family, matched_total, sessions}`. `shape` `{rep_count, mean_dur_s, band_lo_s, band_hi_s, signal}` is the comparability rule: same sport family, same rep count, mean rep duration inside the band, same signal (watts never beside m/s), never later than the anchor. Sessions (at most 12; `matched_total` counts every match) carry per-rep `avg_signal`/`avg_hr`, `mean_signal`, `fade_signal` (last minus first), `hr_rise_bpm` + `hr_rise_known`, and `min_dur_s`/`max_dur_s`/`uniformity` so you can judge uneven sessions. Errors: `no_detected_intervals`, `no_intervals_on_date`, `irregular_anchor` (the anchor's own reps vary too much in duration to be one repeated shape) |
| `stride progress [date] [asc\|desc]` | `{anchor_date, anchor_scored, groups}`, each group `{name, grouped_by, lens, sessions, hidden, hidden_lens, hidden_scope}`. `lens` is `ef`, `speed_hr` or `rpe`; each session has a `score`. `grouped_by: structure` (same detected workout shape, names ignored) beats `name` when both could answer. `anchor_scored: false` = the asked-about session is not in the trend. `sessions` is the whole history only when `hidden` is 0. `hidden_scope` rows belong to another distance bucket (more than 10% away) and are not fixable. `hidden_lens` rows lacked what the lens needs (EF: normalized power and HR; speed/HR: distance and HR; RPE: a rating), usually fixable with a power meter, a strap or a rating, except when the stored reading itself is broken (see the heart-rate rule below). The counts carry no ids: find the rows with `stride activities --json`. Errors: `no_workout_on_date`, `unscorable`, `no_scorable_workouts` |
| `stride doctor` | dataset health: coverage counts, `timezone_known` (as in `summary`), `scored_by` per load model, `strength_unrated`, `strength_without_sets` and its `strength_without_sets_ids` (strength sessions of the last 30 days with no stored sets), `strength_unread_lines` and its `strength_unread_ids` (pieces of recent strength sessions' text that stride could not read, so their sets are missing from tonnage; a fixed pasted line comes in with the next `stride sync`, a logged set after `stride strength import` runs again with a corrected log), the time anchor in use, `forecast_check` (as in `project`), `undateable_activities` (`date_known: false` rows) and `unrankable_activities` (`rankable: false`, a superset), each repaired by `stride sync --all` when Strava still lists the activity; `pending_streams`, `pending_routes` and `pending_laps` (what a plain sync still owes) and `streams_retry_capped`, `routes_retry_capped` and `laps_retry_capped` (streams, routes and swims' laps that failed 3 or more fetches, which only `stride sync --all` asks for again; a capped swim's rests are read from its stream); `strava_fields` `{trainer, device_watts, workout_type, moving, grade_smooth, cadence}` counts the activities carrying each Strava field sync stores: the indoor flag (read by scoring: an indoor session's speed stays out of its sport's speed bests and thresholds, and a row on the water is scored apart from the erg; a session without the flag keeps its speed, and a row without it is scored as an erg row), the power-meter flag and the workout type from the activity list, which `stride sync --all` fills for every activity Strava lists, and the moving, grade and cadence streams, which only streams fetched from now on carry, since a stored stream is not fetched again. `ftp_setting` `{set_by, indoor, outdoor, unknown}` is `power-curve`'s for the ride family's FTP today. `global_zones` `{window_days, families}` lists the endurance families whose heart rate one shared set of global zones judges, each `{family, sports, sessions, refused, keys}`: the sessions with heart rate in the window, how many of them the threshold evidence rule left with no threshold, and the exact per-sport keys still unset (empty when one family or none reads the global set). `unanalyzed` = never scored; `awaiting_metrics` = what `analyze` would recompute now (the one to act on); `awaiting_metrics_known: false` means it could not be computed and `config_error` says why; `weather` `{place_known, place, fetched_known, fetched_at, stale, matches_config, last_error, timezone_source, days_stored}` is the stored forecast's state; `database_path` and `home_variable` name the database read and the variable that placed it, and `other_database_path` (Windows) a database left under the folder HOME names, which stride does not read. `areas` `[{area, verdict, summary, items}]`, items `{label, value, evidence, next, reason_code}`, reads all of it as the screen does, an area at a time (DATA, SCORING, SYNC, THRESHOLDS, ZONES, EASY WORK; `verdict` `sound`, `attention` or `problem`), and the top-level `verdict` is one sentence over them; `thresholds` and `markers` are `summary`'s |
| `stride weather [--refresh]` | the 16-day forecast for the configured place, fetched when the stored one is over three hours old (see Weather above) |
| `stride viz` | the desktop window's published capabilities and focus: `{ protocol, published_at, staleness_seconds, focus_staleness_seconds, coach_panel, coach_panel_error_known, coach_panel_error, coach_panel_error_at, focus, views, fields, history, captures }`; see the next section |

## Reading the numbers

- **FTP is derived or tested, never configured**: per sport family, best 20-min power ×
  0.95 over the 60 days up to each activity, once two sessions of the family carry a
  20-minute best and the window holds threshold evidence, raised to a marked threshold
  test while that test is in force (see Threshold tests). Evidence is one session in
  the window whose HR spent at least five minutes of its best 20 minutes above the
  sport's Z3 ceiling, or no HR in the window at all; with it the estimate is the
  highest best, whatever that session's HR (ADR 0024), and threshold pace follows the
  same rule. A family trained only easily therefore has no derived threshold: its
  `ftp_used` is 0 and its load and hard time come from HR, which is correct, not
  missing data. A marked test is the way to give it one. `summary.ftp` shows
  `best_20min_w_60d` (every best), `derived_ftp_w` and `estimated_ftp_w` (0 until
  then), and `source` says which one it is. The `ftp`/`ftp_<sport>` config keys refuse
  with `derived_key`. Interpret the trajectory: a falling estimate is detraining or a
  power-data gap; check `doctor` coverage first.
- **Indoor and outdoor sessions**: Strava's indoor flag (`trainer`) and the virtual
  sport types say where a session was recorded. A treadmill run, an indoor ride (a
  class that posts as `Ride` included) and a row on the water store no speed best, so
  their speed sets no threshold pace and is on no pace curve; a treadmill run still
  scores on pace against the road runs' threshold. A row on the water has no threshold
  pace and an FTP of its own, apart from the erg's. A session without the flag keeps
  its speed, and a row without it is an erg row. Rides share one FTP indoors and out;
  `ftp_setting` says which set it.
- **A sport judged on another sport's zones**: a sport type without all four of its
  own `hr_z<n>_max_<sport>` keys reads the global zones, which were usually set from
  the athlete's highest heart rates, often on the bike or a run. A rower's or a
  swimmer's heart rate sits lower for the same effort, so hard sessions read easy,
  the evidence rule refuses the threshold, and the sport scores on HR instead.
  `doctor --json` names each family sharing the global set in
  `global_zones.families`; when one shows `refused` above 0, tell the athlete its
  hard sessions are not reaching the zone the rule reads, and suggest the fix: a
  30-minute all-out session of that sport marked with `stride test <id> tt30
  --apply-zones` (sets all four keys for every sport type of the family), or, from a
  known threshold heart rate, `stride config set <key> <bpm>` for each key in `keys`;
  then `stride analyze`. A family with `refused` 0 may be the one the global set came
  from: ask before changing it.
- **Why a threshold is absent**: `doctor` and `summary` carry `thresholds`, one row per
  power population and pace family trained in the 60 days. Read `reason_code`:
  `none_hard` means every 20-minute best was easy by heart rate (the most any spent
  above Z3 is `max_z4_s`, against `needed_s`), so tell the athlete their training never
  reached the hard zones and plan the test `next` names; `no_hr_to_judge` means some
  bests had no heart rate; `one_best`, `no_best`, `pace_unreadable`, `no_pace` and `no_power` are
  data gaps `next` says how to close, and `awaiting_streams` means a `stride sync` is still owed. For an athlete who never trains hard, build easy
  volume first and suggest the test only once `markers.durability.held` is true.
- **What easy training shows**: `markers.efficiency` compares power or speed per
  heartbeat on steady sessions, the 90 days' earlier half against the later
  (`delta_pct`, `since`); `markers.durability` is the heart-rate drift on the longest
  steady session, `held` under 5%; `markers.zone_check.finding` is `recorded_above_max`
  when zones built from a maximum (an age formula, or one heart rate through setup) have
  been passed by the athlete's recorded maximum (zones set too low); `measured` (zones
  from a marked test) and `unjudged` (zones set by hand) are never judged that way; and `zone4_never_reached` when no session in 90 days reached zone 4, which
  the data cannot tell from an athlete who has not trained hard: do not blame the zones
  for it. `basis` says where they came from (`age_formula` is Tanaka's 208 - 0.7 x
  age, from config `age`).
- **Load ladder**, endurance sports: stream NP → Strava weighted watts → average watts →
  pace (`rtss`) → HR zones → average HR → session-RPE → relative effort. Only runs, rows
  and swims have the pace rung. On an erg, power and pace are one quantity through
  Concept2's formula (watts = 2.80 / (seconds per metre)³), so an erg has one
  threshold, its FTP: a row recorded without power feeds that FTP and scores with the
  power formula from its pace read as watts (`erg_pace`, high confidence), as it would
  with power. Another make of erg reads its own constant, so once the athlete has 5 or
  more erg rows with both watts and distance, a row without watts reads its pace as
  Concept2 watts times their own measured-over-formula ratio (the median of their 20
  nearest such rows); `stride activity` reports it as `erg_scale` with
  `erg_scale_known`. Until then every erg row with distance scores on its pace's
  Concept2 watts, watts or not (`erg_pace`, `erg_scale_known` false), so one scale
  holds, and a row with watts and no distance scores on its watts against that FTP,
  labelled `erg_unverified` (low confidence; `doctor` counts it). The rowing
  threshold pace is the pace whose watts are the FTP over that scale (a power test
  that raises the FTP raises it too), which `/500m` targets are priced
  against. Every other sport skips
  the pace rung, since its speed follows something besides effort (wind, grade and
  drafting on a ride, the ground on a walk or hike, gravity and lifts on skis): a ride,
  walk, hike or ski day without power scores on heart rate, else a rating, else
  relative effort, and carries no threshold speed.
  Strength-class sports put session-RPE above heart rate. A session of a sport with no
  pace rung and none of them is filled from the athlete's own median load per hour for
  that sport type over the 90 days before it, times its duration, once at least five
  measured sessions of the sport fall in that window (`imputed`, low confidence); with
  fewer it is unscored (`none`). The fill counts toward daily load (fitness, fatigue,
  form) and nothing else: no threshold, best, curve, split, interval or `top tss` rank
  reads it, and anything measured on the session replaces it. A strength-class session
  with heart rate and no rating scores its heart-rate load times the median of (rating
  load / heart-rate load) over the athlete's 20 rated sessions with heart rate of the same
  family nearest to it in date, earlier or later, once at least five exist
  (`calibrated_hr`, low confidence); with fewer it keeps its heart-rate load (`hr_zones`
  or `hr_avg`). It too counts toward daily load and nothing else (`top tss` ranks it at
  the load its heart rate read), a rating on the session replaces it, and it is
  recomputed at every analyze. `load_model` on each row names the rung (`power_stream`,
  `weighted_watts`, `avg_watts`, `rtss`, `erg_pace`, `erg_unverified`, `hr_zones`, `hr_avg`, `session_rpe`,
  `relative_effort`, `imputed`, `calibrated_hr`, `none`). It is a mixed model, not pure
  TSS.
- **Zones are HR-based, and so is the split.** Every easy/moderate/hard share and hard
  minute reads HR zones (Z1-Z2 easy, Z3 moderate, Z4-Z5 hard, per-sport zones where set)
  for a session with a usable HR stream, and its power or pace split only without one, so
  a hard-by-power session with HR in Z2 counts as easy (ADR 0025). Power and pace feed
  TSS, NP and IF.
- **Metrics recompute** when the derived FTP or threshold pace moves, HR zones change, a
  stream arrives, a rating changes, or an activity's inputs are edited. Sync analyzes
  after every batch; after a change of your own, run `analyze`.
- **CTL/ATL/TSB are as of today** (rest days filled with zero), so `form_tsb` needs no
  decay adjustment. "Today" is the local day from config `timezone` (IANA, DST-aware,
  preferred) or `utc_offset_minutes`, else UTC; without either, athletes west of UTC see
  a phantom "tomorrow" each evening. `stride config get timezone --json` returns
  `{key, value}`. Weeks run Monday to Sunday (2026-07-27 was a Monday).
- **Two heart rates.** `avg_hr` is what the device reported; `avg_hr_scored` is what
  the engine divides by (the stream's in-band mean when a usable stream exists, else
  the stored average). Quote `avg_hr`, reason from `avg_hr_scored`. The plausible band is
  35-220 bpm: stream samples outside it are dropped, and an out-of-band
  `avg_hr_scored` makes the EF and speed/HR lenses refuse the row (in-band is necessary,
  not sufficient). An out-of-band stored `avg_hr` on a session without HR zone seconds
  also drops the load ladder a rung, which changes its TSS and so CTL, ATL and form. To
  find broken readings, look in `activities` for an out-of-band `avg_hr_scored` with
  `hr_known: true`; without `hr_known` you also catch sessions that never wore a strap,
  which need equipment rather than repair. Equal fields are not a sign of health: they
  are equal whenever no usable stream mean exists, the most damaged streams included.
  Only a large gap between them signals a lossy stream; small rounding gaps are normal.
  `top hr` ranks the stored `avg_hr` and silently omits out-of-band readings, so absence
  there proves nothing. A dead strap on a strength session leaves near-zero TSS, which
  is "no data", not zero effort: weigh strength by session count and RPE.
- **Aerobic decoupling** (`decoupling_pct`, `decoupling_known`, `decoupling_signal` =
  `power`, `pace` (grade-adjusted) or `speed` (no altitude; read cautiously on hills)):
  second-half vs first-half efficiency drift, lower is better, ≤ +5% on a steady 1h+
  effort is solid. Meaningful only on steady sessions; on intervals it reflects the
  workout's shape. Unknown when the signal spans under ~10 minutes or under half the
  session, or beyond ±50%.
- **W′ balance** (`activity.w_prime_balance`) reads against a CP fit for the session's
  own sport family from the 90 days strictly before it. `min_j` is the lowest the tank
  went. **A negative `min_j` is the model failing, not depth achieved**: with
  `model_exceeded: true` the fit is stale or degenerate, so report it as a reason to
  refresh the fit and ignore `end_j`. Normalize by `w_prime_used` before comparing sessions, and
  treat it as a within-session measure. `known: false` = no fit or no power stream, not
  "the tank stayed full".
- **Detected structure** (`stride activity <id> --json`): `interval_summary` (e.g.
  "3×[12:00 @ 230W / 4:00 easy]"; a pace sport reads "5×[4:00 @ 4:00/km / 2:00 easy]",
  per km in JSON whatever `units` says), `segments` (per-rep kind, duration, average, HR
  peak and recovery drop), `hr_drift` + `hr_drift_known` (HR rising across reps at the
  same output means fatigue), and `detection_attempted` (false = no power or pace signal
  to look at, not "no structure"). Matching structure to a prescription is your judgment.
  A pool swim whose laps mark rests reports its laps as `segments` (each interval as
  `work`, each rest as `recovery`) rather than detected ones, and `pool_length_m` with
  `pool_length_known` names its pool (22.86 is a 25-yard pool). `rests_from` says where a
  swim's rests were read: `laps`, or `stream` while its laps are not stored or would not
  read, which is an approximation (sets read as continuous swims); `""` for other sports.
- **Units.** Human readouts use the `units` config when it reads as metric or imperial
  (case aside), else the unit the athlete's stored lifting weights show when enough of
  them agree, else metric. `doctor --json` names the result in `units`, what decided it
  in `units_source` (`config`, `inferred_from_weights` or `default`), why the default
  holds in `units_default_reason` (`no_weights`, `undecided`, or `""`), and a stored
  value it could not read in `units_unread_config`; `stride config set units imperial`
  pins it. Every JSON payload stays SI (`distance_m` metres, `stats`' `km` kilometres)
  whatever it says, so a mention of miles is a display preference, not a change to the
  numbers you read.
- **Clearing config**: `stride config unset <key> --json` returns `{key, removed}`
  (`removed: false` = already absent). An empty value is refused (`bad_value`).

## Steering the window (the bus)

The desktop window reads the same database. You can put the session you are discussing
on screen, ghost a comparison, or park the cursor on a day by writing one row; the window
polls about once a second and every row reaches a status you can read back.

1. **Discover first.** `stride viz --json` serves what the window published at its last
   launch: `views: [{id, name}]`, `fields: [{name, kind, accepts}]`, `staleness_seconds`
   and `focus_staleness_seconds`. Read the vocabulary there, never from memory; after an
   upgrade it is whatever the last window to run published, so a fresh launch updates
   it. A view id is not the position of its tab in the window's nav: one tab holds
   several views (the weeks tab shows `zones` and `ramp`, the plan tab `plan`,
   `data-table` and `heat`), and the `view` field's `accepts` lists the tabs left to
   right with the ids each shows. Name a view to the athlete by its `name` in `views`
   (or the `view_name` beside every `view` this command serves), never by counting
   tabs. `no_viz_capabilities` means the window has never run against this database: ask
   the athlete to launch it once. The reply names that database in `database_path` and
   the variable that placed it in `home_variable` (`USERPROFILE` or `HOME`), as
   `stride doctor --json` does. If the window is open but the reply still refuses, or
   its focus never moves, the window reads another database. On Windows both use
   `%USERPROFILE%\.stride`, so a `home_variable` of `HOME` there means USERPROFILE is
   unset in the shell that runs the command.
   `coach_panel` says whether the coach panel was on when the window last loaded (`on`,
   `off`, or `unpublished` from a window that predates it); the athlete turns it on with
   `stride config set coach_panel on`.
   `coach_panel_error_known` says the window failed to keep its layout (the panel's open
   state and split), with `coach_panel_error` and `coach_panel_error_at` saying why and
   when; it clears once a save lands.
2. **Steer with one INSERT** into the database `database_path` names (from `stride viz
   --json` or `stride doctor --json`), never a path you assume: `sqlite3 "<database_path>"
   "INSERT INTO viz_directives (view, trace_id) VALUES (2, 20355183143);"`. On Windows
   the path holds backslashes; in PowerShell put it in single quotes, which keep them
   as they are (`sqlite3 'C:\Users\you\.stride\db.sqlite' "INSERT ..."`), and in cmd
   in double quotes. On a database the window never opened
   the INSERT fails with "no such table". Every column is optional and NULL means leave
   it alone. Name a session exactly by activity id (`trace_id`, `ghost_id`) or by day
   (`trace_day`, `ghost_day`, which pick that day's newest session; never use a day when
   it holds two sessions). The id wins when both are given. `ghost_day = 'none'`
   dismisses the ghost. `cursor_day` parks the cursor on a measured day, or on the form
   board (view 0) on a projected day it draws; a refusal says why. `capture = 'png'` writes the landed view to
   `captures/<view>.png` under the window's launch directory; `'webm_start'` and
   `'webm_stop'` record. One capture runs at a time. `family` picks the power view's
   curve: a family head (`'Rowing'`, `'Run'`) for its power curve, record book and CP
   fit, or `'pace:<sport_type>'` (`'pace:Run'`, `'pace:Swim'`) for that sport's pace
   curve and critical-speed fit; a curve the athlete has no data for is refused by name.
   The power view shows no duration under 5 minutes, so a `short` value is refused by
   name. `layers` sets the trace's layers exactly: `'blocks'`, `'heart_rate'`,
   `'blocks,heart_rate'` or `'none'`; the window keeps them for its next launch.
3. **Verify by id.** `stride viz --json` lists the last ten directives newest first in
   `history` and capture rows in `captures`, each
   `{id, created_at, status, error, applied_at, view, view_name, range, cursor_day, trace_day, trace_id, ghost_day, ghost_id, capture, result}`
   (`result` = the absolute path of a file the capture wrote, empty until one exists;
   a `webm_start` closes with none and its `webm_stop` names the file); `SELECT status, error FROM viz_directives
   WHERE id = <id>` reads one row directly. `applied` = every field honoured;
   `applied_partial` = `error` names each refused field and why; `superseded` = a newer
   row won; `stale` = nothing read it within the freshness window. A refused field is a
   fact about the data or the picker, not a reason to retry.
4. **Observe with freshness.** `stride viz --json` serves `focus`
   `{present, live, age_seconds, updated_at, view, view_name, range, cursor_day, trace_day, trace_id, ghost_day, ghost_id, detail_day, sport, family, curve_family, curve_short, map_id, weather, layers, sync, write_error_known, write_error, write_error_at}`
   (`view_name` is the name `views` gives `view`, empty when it names none, and is
   what tells you which screen the athlete has open; `family` is the career view's family, `curve_family` the power view's,
   `curve_short` always -1, since the power view folds nothing, `map_id` the
   activity id of the session whose route card is up on the map, named while a map
   mode shows it, -1 otherwise, and `weather` what the plan view's weather column
   says for today as the athlete sees it, named while the plan view shows it, and
   `layers` the trace layers the athlete has on, in the words a directive takes).
   `sync` is `{state, new, last_sync}`: the window's own update (U, or opening over an hour after the last sync), `state` one of `none`, `idle`, `running`, `synced` (`new` = new activities), `limited`, `daily_limited`, `not_authenticated`, `already_running`, `failed`, and `none` when no window reported one or the focus row is not `live` (a window killed mid-run leaves `running` behind, so the state is served only from a live row). While it is `running` with `live: true`, wait for it rather than running `stride sync` yourself; a sync started meanwhile answers `sync_running`.
   Read `live`, never the timestamp: a window closed by the OS leaves a row that is
   present but not live; `present: false` is a clean quit (ESC) or a window that never ran.
   When `live` or `present` is false, read `write_error_known` before trusting `view`
   or concluding the window is closed: true means the window's last focus write failed
   (`write_error` says why, often `database is locked` while another program holds the
   database; `write_error_at` says when), so the row names the last screen a write landed
   for, which the athlete may have left. Ask what they see rather than naming the view.
   A failure that could not be recorded either shows only in the window's header chip.
5. **Focus is context, not evidence.** It tells you what the athlete is asking about,
   never anything about their training. Steer when seeing the thing helps; answer without
   steering when the numbers settle the question. The athlete's own clicks win.

`stride viz tick` runs one headless poll-and-mark cycle for tests (expire stale
requests, set aside all but the newest, mark it applied). It consumes
directives, so never run it while a window is open. The full contract is docs/viz.md.

The window also shows a game layer that no `--json` payload carries: athlete level from
career hours across all sports (level L needs 5·L·(L+1) cumulative hours; the window shows
the level beside the hours trained), a streak of consecutive Mon-Sun weeks
with any load (the current week cannot break it), and gold celebrations for a ride power
record in the last seven days or a family's threshold peaking this month. Derive level
from `stats` hours if asked.

## Setup & credentials

Day to day there is nothing to do: setup stored the Strava client id, secret and tokens
in the database, and sync refreshes them (`STRAVA_CLIENT_ID`/`STRAVA_CLIENT_SECRET` in
the environment override the stored values). A locked or corrupt database surfaces as
its own error, not as `not_authenticated`. `no_database` and `missing_config` (no heart-rate
zones) mean the first run is unfinished: resume it with `stride setup --json`, which picks up
at the first step not done. `not_authenticated` means no Strava connection yet or a
credential Strava rejected; `stride setup --json` tells them apart: with no connection yet
its `next_step` is `strava_app` or `authorize`, and past those steps the credential was
rejected, and the error's message carries Strava's answer to relay.
`refused_api_base` (from `auth`, `setup` or `sync`) means `STRIDE_API_BASE`, a test seam
that points those commands at a mock, names a host other than Strava or loopback over
http (`localhost`, `127.0.0.1`, `[::1]`): nothing was sent. Ask the athlete to unset it;
nobody sets it day to day.

New machine: walk the athlete through `stride setup --json`. Each call returns
`{complete, next_step, interactive, needs, instruction, authorize_url, timezone_detected, max_hr_proposed, zone_bounds_proposed, owed, resume_at, ran, steps}`
and never reads stdin or waits; supply one value per call with `stride setup <key>=<value> --json`,
and call it with no value to run a step whose `needs` is empty. The steps run in order
and a rerun resumes at the first one not done (`steps` rows are `{step, done}`):

- `strava_app` (`interactive: true`): the athlete creates an API app at
  strava.com/settings/api with callback domain `localhost`; relay `instruction`, then
  pass `client_id=` and `client_secret=`.
- `authorize` (`interactive: true`): the athlete opens `authorize_url` and clicks
  Authorize; the browser lands on a localhost address that fails to load. Pass that whole
  address as `code=` (quote it for the shell); setup extracts the code and stores the
  tokens.
- `timezone`: confirm `timezone_detected` with the athlete, then pass `timezone=<Area/City>`. Bare
  `stride setup` then offers the weather place; under `--json` set it with
  `stride weather place <name> --json` once the athlete names their town.
- `activities`: call `stride setup --json` with no value; it fetches the activity list,
  a few reads, so the zones can be proposed from it.
- `zones`: `max_hr_proposed` is the maximum heart rate the list supports, the second-highest
  of the sessions' maxima so a strap spike in one session is set aside (`instruction` names it), and
  `zone_bounds_proposed` the four bounds it gives; show them to the athlete and accept with
  `max_hr=<max_hr_proposed>`. Otherwise, or when it is 0 (no heart-rate data), pass
  `threshold_hr=<bpm>` (the average of an all-out 30 to 60 minute effort), or `max_hr=<bpm>`
  when that is unknown. Setup derives `hr_z1_max`..`hr_z4_max` (85, 89, 94, 99 % of
  threshold; a max HR becomes an estimated threshold of 90 % of max first); tune them or add
  per-sport overrides like `hr_z2_max_ride` with `stride config set`.
- `sync`: call `stride setup --json` with no value. Each call fetches what Strava's read
  window allows and analyzes it; `owed` is the fetches still owed, and `resume_at` the
  time the next call can continue: do not call again before it, since a call sooner finds
  the window spent and makes no progress. When `owed` reaches 0 the answer is `complete: true`.

Refusals are envelopes: `bad_value` (an empty or implausible value, a zone the system does
not know, an address with no code), `unknown_key`, `missing_client_creds` (a `code=` before
the app's credentials). Bare `stride setup` without `--json` is the same walk for a person at
a terminal: it prompts, receives the code on a local port, proposes the zones, and runs the
first sync to its end, waiting for each read window.
`summary` and `doctor` carry `timezone_known`; false means "today" is not the athlete's
local day, so fix it with `stride setup timezone=...` or `stride config set timezone`. The
database migrates itself on any command, so upgrading the binary is safe.

## Development

`just test` runs the pure expects, a fresh build, then `just e2e` against a sandbox HOME.
CI (`.github/workflows/build.yml`) runs more: `just e2e-sync` and the gate scripts under
`tools/`, among them `skill-shapes.sh` and `command-claims.sh`, which read this file. A
change to SKILL.md must pass `just skill-shapes` and `just command-claims`. The engine
builds with Roc's new compiler on basic-cli 0.28; contributor rules live in AGENTS.md and
compiler notes in `docs/roc-new-compiler-notes.md`.
