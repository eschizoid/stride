import core.Load
import core.Races
import core.Sports
import Scoring

Schema :: [].{

	# ── database schema (DDL only — pure strings, no decoders to drift from) ──
	#
	# These are the ORIGINAL CREATE statements, plus the computed
	# `activities.sport_family` below. Every other column added after them is
	# an additive ALTER in Db.roc `run_migrations!`, so a column missing here is
	# there. Read sites CAST `relative_effort` AS REAL because a database
	# created before schema v2 stores it as INTEGER.

	activities =
		\\CREATE TABLE IF NOT EXISTS activities (
		\\  id              INTEGER PRIMARY KEY,
		\\  name            TEXT,
		\\  sport_type      TEXT,
		\\  start_local     TEXT,
		\\  moving_time     INTEGER,
		\\  distance        REAL,
		\\  elevation       REAL,
		\\  relative_effort REAL,
		\\  avg_watts       REAL,
		\\  avg_hr          REAL,
		\\  ${activities_family}
		\\)

	# An activity's sport family, the population every FTP and threshold
	# groups on, is a VIRTUAL generated column: SQLite computes it from
	# `sport_type` on every read, so no writer sets it, an INSERT or UPDATE
	# naming it is refused, and no row can hold a stale or missing family.
	# SQLite stores the expression in the table's schema, so a change to
	# Sports.families reaches a database only when the column is dropped and
	# added again: Db.roc's migration does that whenever the stored definition
	# differs from this text, so a families edit needs only a schema_version
	# bump. Queries compare the column, which `idx_activities_family_start`
	# indexes, never the CASE.
	activities_family = "sport_family TEXT GENERATED ALWAYS AS (${Sports.sql_canonical_case("sport_type")}) VIRTUAL"

	metrics =
		\\CREATE TABLE IF NOT EXISTS activity_metrics (
		\\  activity_id      INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  tss              REAL,
		\\  normalized_power REAL,
		\\  intensity_factor REAL,
		\\  z1_s INTEGER, z2_s INTEGER, z3_s INTEGER, z4_s INTEGER, z5_s INTEGER,
		\\  computed_at      TEXT  -- provenance only; written, never read back
		\\)

	# computed tier (ADR 0008): detected interval structure, rebuilt by analyze,
	# deletable at will — exactly like activity_metrics. HR columns are NULL when
	# the session carried no HR (honest absence, never zeros).
	segments =
		\\CREATE TABLE IF NOT EXISTS activity_segments (
		\\  activity_id  INTEGER REFERENCES activities(id),
		\\  ordinal      INTEGER,
		\\  kind         TEXT,     -- work | recovery | warmup | cooldown
		\\  start_s      INTEGER,
		\\  dur_s        INTEGER,
		\\  avg_signal   REAL,
		\\  signal       TEXT,     -- power | pace
		\\  peak_hr      REAL,
		\\  avg_hr       REAL,
		\\  rec_drop_60s REAL,
		\\  PRIMARY KEY (activity_id, ordinal)
		\\)

	daily_load =
		\\CREATE TABLE IF NOT EXISTS daily_load (
		\\  day  TEXT PRIMARY KEY,
		\\  tss  REAL,
		\\  ctl  REAL,
		\\  atl  REAL,
		\\  tsb  REAL
		\\)

	# Where daily_load's fitness and fatigue start (Fitness.fitness_start,
	# ADR 0029): the history's first day, where the walk starts; the first
	# day of its opening, the first that carries load; the start's code; the
	# load both start from (zero unless seeded); and the opening's two
	# fortnights of load the start was judged on. One row, rewritten in
	# daily_load's transaction, and none while daily_load is empty.
	load_start =
		\\CREATE TABLE IF NOT EXISTS load_start (
		\\  first_day   TEXT NOT NULL,
		\\  opening_day TEXT NOT NULL,
		\\  start       TEXT NOT NULL,
		\\  seed        REAL NOT NULL,
		\\  early_load  REAL NOT NULL,
		\\  late_load   REAL NOT NULL
		\\)

	planned_sessions =
		\\CREATE TABLE IF NOT EXISTS planned_sessions (
		\\  id                    INTEGER PRIMARY KEY,
		\\  created_at            TEXT,
		\\  target_date           TEXT,
		\\  session_type          TEXT,
		\\  detail                TEXT,
		\\  rationale             TEXT,
		\\  completed_activity_id INTEGER
		\\)

	# event targets (judgment tier): a date the athlete is training toward.
	# REMOVABLE, unlike planned_sessions — an event is a target, not a record of
	# training done, so deleting one destroys no adherence history.
	events =
		\\CREATE TABLE IF NOT EXISTS events (
		\\  id         INTEGER PRIMARY KEY,
		\\  created_at TEXT,
		\\  event_date TEXT,
		\\  name       TEXT
		\\)

	streams =
		\\CREATE TABLE IF NOT EXISTS streams (
		\\  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  raw_json    TEXT
		\\)

	# sync bookkeeping beside the streams mirror: one row per activity whose
	# stream sync must fetch again, with the number of fetches that returned a
	# body stride could not decode. A row with no `streams` row is a fetch that
	# keeps failing; a row beside a stored stream is a stored body analyze could
	# not decode, flagged at attempts 0. The streams queue retries an id while
	# attempts < Strava.stream_attempt_cap and orders by attempts, so failing
	# ids sit behind every other id; `sync --all` retries past the cap. A good
	# fetch deletes the row. Deletable at will: deleting resets the counts,
	# which costs at most the cap in reads per id.
	stream_retries =
		\\CREATE TABLE IF NOT EXISTS stream_retries (
		\\  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  attempts    INTEGER NOT NULL
		\\)

	# queue every stored body that is not JSON at all, which a database from
	# before v39 can hold; one that is JSON but not stream JSON is caught when
	# analyze next rescores its activity
	seed_stream_retries =
		\\INSERT OR IGNORE INTO stream_retries (activity_id, attempts)
		\\SELECT s.activity_id, 0 FROM streams s
		\\JOIN activities a ON a.id = s.activity_id
		\\WHERE json_valid(s.raw_json) = 0

	# key-value store: strava tokens + client creds, sync watermark, ftp, zone bounds
	config =
		\\CREATE TABLE IF NOT EXISTS config (
		\\  key   TEXT PRIMARY KEY,
		\\  value TEXT
		\\)

	# coordination, disposable: the one sync running on this database. A sync
	# claims the row before its first request and deletes it when it ends.
	# The holder moves beat_at on its own claim before every request and every
	# half minute of a wait (Strava.keep_claim!), so a sync that was killed
	# stops moving it, and the row is claimed again once beat_at is older than
	# Strava.sync_lock_stale_secs. holder is a random token, so a sync knows
	# its own claim from another's.
	sync_lock =
		\\CREATE TABLE IF NOT EXISTS sync_lock (
		\\  id         INTEGER PRIMARY KEY CHECK (id = 1),
		\\  holder     TEXT NOT NULL,
		\\  started_at INTEGER NOT NULL,
		\\  beat_at    INTEGER NOT NULL
		\\)

	# mirror tier, the streams pattern: one row per activity whose route sync
	# has asked Strava for. raw_json is the streams answer for `latlng` and
	# `time` as Strava sent it, or '{}' when the activity has no GPS (an
	# indoor session, a 404); either retires the id from the routes queue for
	# good. A NULL raw_json is a fetch whose body would not decode, and
	# `attempts` counts those, so the queue can stop asking after the stream
	# attempt cap the way it does for streams. Absent means not yet asked.
	# Kept apart from `streams` so a route arriving never touches the scored
	# analysis streams.
	routes =
		\\CREATE TABLE IF NOT EXISTS routes (
		\\  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  raw_json    TEXT,
		\\  attempts    INTEGER NOT NULL DEFAULT 0
		\\)

	# mirror tier: one row per activity whose detail sync has read, holding
	# the rating the athlete gave in Strava, `perceived_exertion`, the 1 to
	# 10 slider of the app's save screen ("How did that activity feel?"),
	# and `prefer_perceived_exertion`, 1 when the athlete asked Strava to
	# score the activity from the rating rather than heart rate, 0 when not;
	# each NULL while Strava sends null, until the athlete sets the slider.
	# Absent means not yet read. Kept apart from `activities`, which a sync
	# replaces row by row from the activity list, and from `ratings`, the
	# judgment tier `stride rate` writes, which a Strava rating never
	# overwrites.
	activity_details =
		\\CREATE TABLE IF NOT EXISTS activity_details (
		\\  activity_id               INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  perceived_exertion        REAL,
		\\  prefer_perceived_exertion INTEGER,
		\\  fetched_at                INTEGER NOT NULL
		\\)

	# mirror tier, the routes pattern: one row per swim whose laps sync has
	# asked Strava for. raw_json is the laps answer (an array of Lap objects)
	# as Strava sent it, or '[]' when Strava had none (a 404); either retires
	# the id from the laps queue for good. A NULL raw_json is a fetch whose
	# body would not decode, counted in `attempts` against the stream attempt
	# cap. Absent means not yet asked. Analyze reads it through lap_rows.
	laps =
		\\CREATE TABLE IF NOT EXISTS laps (
		\\  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  raw_json    TEXT,
		\\  attempts    INTEGER NOT NULL DEFAULT 0
		\\)

	# mirror tier (ADR 0023): the daily forecast Open-Meteo last returned, one
	# row per local date from today on. Every value is nullable: a value the
	# answer did not carry is NULL, never 0. Deleting the rows costs one fetch.
	weather_days =
		\\CREATE TABLE IF NOT EXISTS weather_days (
		\\  date            TEXT PRIMARY KEY,
		\\  temp_max_c      REAL,
		\\  temp_min_c      REAL,
		\\  feels_max_c     REAL,
		\\  feels_min_c     REAL,
		\\  precip_mm       REAL,
		\\  rain_chance_pct REAL,
		\\  wind_max_ms     REAL,
		\\  gust_max_ms     REAL,
		\\  weather_code    INTEGER
		\\)

	# mirror tier: the one row describing the stored forecast and the last
	# attempt. `fetched_at` is the UTC epoch of the last successful fetch (NULL
	# when none succeeded); `req_lat`, `req_lon` and `config_tz` are the config
	# text the fetch was made for, which `weather_forecast` compares against
	# the config now; `req_timezone` is the zone the request named (a name, or
	# `auto`) and `timezone` the one the answer used; `grid_*` and `elevation_m`
	# are the grid cell the answer came from; `last_error` is "" after a success;
	# `days_fetched` is how many days that fetch stored, so a forecast whose rows
	# were deleted since reads as owed a fetch.
	weather_fetch =
		\\CREATE TABLE IF NOT EXISTS weather_fetch (
		\\  id                 INTEGER PRIMARY KEY CHECK (id = 1),
		\\  fetched_at         INTEGER,
		\\  req_lat            TEXT,
		\\  req_lon            TEXT,
		\\  req_timezone       TEXT,
		\\  config_tz          TEXT,
		\\  timezone           TEXT,
		\\  tz_source          TEXT,
		\\  utc_offset_seconds INTEGER,
		\\  grid_lat           REAL,
		\\  grid_lon           REAL,
		\\  elevation_m        REAL,
		\\  place              TEXT,
		\\  attempted_at       INTEGER,
		\\  last_error         TEXT,
		\\  days_fetched       INTEGER
		\\)

	# mirror tier, the streams pattern: one row per strength-family activity
	# whose DESCRIPTION sync has fetched. Row presence retires the id from the
	# notes drain queue, so an activity with no description stores '' the way
	# a 404'd stream stores an empty marker — fetched and empty are the same
	# durable fact, absent means not yet asked. The description is where a
	# strength app's share summary lives (Strava's public API carries no
	# per-exercise sets), and it is re-pullable, so replace-on-sync is safe.
	strength_notes =
		\\CREATE TABLE IF NOT EXISTS strength_notes (
		\\  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  description TEXT
		\\)

	# mirror tier: one structured strength log per activity, as Strava's MCP
	# connector returns it. Strava's public API does not carry these, so the
	# only writer is `stride strength import`, which a coach runs with the
	# connector's JSON; `payload` is ONE workout object, the exact text the
	# connector wrote for it, activity_id included. Upstream data,
	# re-importable, so an import replaces the row for its activity, and
	# prune deletes it with the activity it references.
	strength_logs =
		\\CREATE TABLE IF NOT EXISTS strength_logs (
		\\  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
		\\  payload     TEXT NOT NULL,
		\\  imported_at TEXT NOT NULL
		\\)

	# computed tier: the parsed set rows behind the tonnage spine, rebuilt on
	# every analyze (like activity_segments, deletable at will) from each
	# activity's strength_logs payload when it has one, else its strength_notes
	# description. `weight_kg` is the mass one rep MOVES — the /side variants
	# are resolved at parse time — so tonnage is sets * reps * weight_kg. A hold
	# (an isometric set) is a row with 0 reps and its held seconds in `hold_s`,
	# a v41 ALTER in Db.roc, so it adds no tonnage; `hold_s` is 0 on a rep row.
	# `per_side`, a v64 ALTER in Db.roc, is 1 when the source wrote the set for
	# each side in turn, so `reps` (a hold's `sets`) counts both sides and one
	# side did half, 0 when it wrote a plain count, and NULL on a row stored
	# before the column existed, until the next rebuild reads its text again.
	# `source` records provenance per row: the name of the ADAPTER that read the
	# text ('strava' for a structured log, 'peloton' for a share summary) — the
	# load_coverage discipline applied to sets, so a career of mixed apps and
	# unequal sources stays distinguishable, never flattened.
	strength_sets =
		\\CREATE TABLE IF NOT EXISTS strength_sets (
		\\  activity_id INTEGER REFERENCES activities(id),
		\\  ordinal     INTEGER,
		\\  exercise    TEXT,
		\\  sets        INTEGER,
		\\  reps        INTEGER,
		\\  weight_kg   REAL,
		\\  source      TEXT,
		\\  PRIMARY KEY (activity_id, ordinal)
		\\)

	# the judgment tier: user-entered effort ratings (Borg CR10 session-RPE).
	# NEVER a column on activities — that table is a replace-on-sync mirror,
	# and a re-sync would silently wipe anything a human typed into it.
	ratings =
		\\CREATE TABLE IF NOT EXISTS ratings (
		\\  activity_id  INTEGER PRIMARY KEY,
		\\  rpe          REAL NOT NULL,
		\\  rated_at     TEXT
		\\)

	# the judgment tier: sessions the athlete would rather not rate
	# (`stride rate <id> none`), so nothing asks about them again. Apart from
	# `ratings`, where a row is an effort: a session here has none.
	rating_declined =
		\\CREATE TABLE IF NOT EXISTS rating_declined (
		\\  activity_id  INTEGER PRIMARY KEY,
		\\  declined_at  TEXT
		\\)

	# the judgment tier: sessions the athlete declared threshold tests. `value` is
	# the threshold the test yields, in its signal's unit (power W, pace m/s, hr
	# bpm), computed once when the test is marked so a later stream re-pull cannot
	# move a number the athlete accepted. Never a column on activities, for the
	# reason ratings is not one.
	threshold_tests =
		\\CREATE TABLE IF NOT EXISTS threshold_tests (
		\\  activity_id  INTEGER PRIMARY KEY,
		\\  kind         TEXT NOT NULL,
		\\  signal       TEXT NOT NULL,
		\\  value        REAL NOT NULL,
		\\  marked_at    TEXT
		\\)

	# the judgment tier: one recent best effort per sport, in the athlete's
	# own words (ADR 0032), or a row saying they declined to give one. The
	# threshold is not stored: Told.value computes it whenever it is read,
	# so an erg piece follows the erg scale in force and a change to a
	# relation moves exactly the rows it scored. Kept apart from
	# threshold_tests, every read of which joins an activity, since a told
	# effort has none. Column meanings: Told.Words.
	told_efforts =
		\\CREATE TABLE IF NOT EXISTS told_efforts (
		\\  sport        TEXT PRIMARY KEY,
		\\  relation     TEXT NOT NULL,
		\\  setting      TEXT NOT NULL DEFAULT '',
		\\  metres       REAL,
		\\  seconds      REAL,
		\\  watts        REAL,
		\\  metres2      REAL,
		\\  seconds2     REAL,
		\\  effort_date  TEXT,
		\\  told_on      TEXT NOT NULL
		\\)

	# ── shared semantics as SQL views: the CLI and the viz window must read the
	# plan through the SAME rule, and the only channel they share is the
	# database — so the rule lives here, as views. The engine re-creates them on
	# every migration run (DROP + CREATE, so an edited definition always wins);
	# readers just SELECT.

	# exactly ONE row per planned date: the newest non-skipped row wins, and
	# a skipped tombstone speaks only when nothing replaced it
	plan_current_drop =
		\\DROP VIEW IF EXISTS plan_current
	plan_current =
		\\CREATE VIEW plan_current AS
		\\SELECT * FROM planned_sessions
		\\WHERE id = (SELECT p2.id FROM planned_sessions p2
		\\            WHERE p2.target_date = planned_sessions.target_date
		\\            ORDER BY (COALESCE(p2.status, 'open') <> 'skipped') DESC, p2.id DESC
		\\            LIMIT 1)

	# Every activity no planned session claims, as completion or as a live
	# substitute: a substitute on a skipped session stops claiming once a later
	# row or a non-skipped row holds that date. A week lists these beside its
	# sessions as unlinked, in `week`, `week all`, `review` and the window's
	# week tab alike. Claims are not week-relative, so the view carries no date
	# window: with one, a substitute linked from another week would read as
	# unclaimed and still be refused by the claim commands.
	unclaimed_activities_drop =
		\\DROP VIEW IF EXISTS unclaimed_activities
	unclaimed_activities =
		\\CREATE VIEW unclaimed_activities AS
		\\SELECT a.id AS id FROM activities a
		\\WHERE NOT EXISTS (SELECT 1 FROM planned_sessions ps
		\\       WHERE ps.completed_activity_id = a.id
		\\          OR (ps.substitute_activity_id = a.id
		\\              AND (COALESCE(ps.status,'open') <> 'skipped'
		\\                   OR NOT EXISTS (SELECT 1 FROM planned_sessions p3
		\\                                  WHERE p3.target_date = ps.target_date
		\\                                    AND (COALESCE(p3.status,'open') <> 'skipped' OR p3.id > ps.id)))))

	# The stored forecast as every surface reads it (ADR 0023): one row per
	# stored day beside the fetch that stored it, or one row with a NULL date
	# when the fetch row exists and no day is stored (only failed attempts, or
	# every stored day deleted). No fetch row, no rows. `matches_config` is 1
	# when a forecast is stored and was fetched for the coordinates and the
	# timezone the config names now, so the CLI and the window agree on which
	# stored forecast counts. Each reader filters the days to its own today.
	weather_forecast_drop =
		\\DROP VIEW IF EXISTS weather_forecast
	weather_forecast =
		\\CREATE VIEW weather_forecast AS
		\\SELECT d.date AS date, d.temp_max_c AS temp_max_c, d.temp_min_c AS temp_min_c,
		\\       d.feels_max_c AS feels_max_c, d.feels_min_c AS feels_min_c, d.precip_mm AS precip_mm,
		\\       d.rain_chance_pct AS rain_chance_pct, d.wind_max_ms AS wind_max_ms, d.gust_max_ms AS gust_max_ms,
		\\       d.weather_code AS weather_code,
		\\       f.fetched_at AS fetched_at, f.attempted_at AS attempted_at, f.place AS place,
		\\       f.timezone AS timezone, f.tz_source AS tz_source, f.last_error AS last_error, f.days_fetched AS days_fetched,
		\\       CASE WHEN f.fetched_at IS NOT NULL
		\\             AND COALESCE(CAST(f.req_lat AS TEXT), '') = COALESCE((SELECT CAST(c.value AS TEXT) FROM config c WHERE c.key = 'weather_lat'), '')
		\\             AND COALESCE(CAST(f.req_lon AS TEXT), '') = COALESCE((SELECT CAST(c.value AS TEXT) FROM config c WHERE c.key = 'weather_lon'), '')
		\\             AND COALESCE(CAST(f.config_tz AS TEXT), '') = COALESCE((SELECT CAST(c.value AS TEXT) FROM config c WHERE c.key = 'timezone'), '')
		\\            THEN 1 ELSE 0 END AS matches_config
		\\FROM weather_fetch f LEFT JOIN weather_days d ON 1 = 1

	# the series' own clock: `today` is the last analyzed day, so every
	# surface that says "as of" or counts days back agrees with the plot,
	# and the wall clock answers only while daily_load is empty (stride's
	# time-mode config can shift its day away from localtime, and
	# daily_load is built against stride's day). `stale_days` is how far
	# the wall clock is past the series, 0 when analyze ran today.
	series_clock_drop =
		\\DROP VIEW IF EXISTS series_clock
	series_clock =
		\\CREATE VIEW series_clock AS
		\\SELECT COALESCE(MAX(day), date('now', 'localtime')) AS today,
		\\       CAST(MAX(0, CAST(julianday(date('now', 'localtime')) - julianday(COALESCE(MAX(day), date('now', 'localtime'))) AS INTEGER)) AS INTEGER) AS stale_days
		\\FROM daily_load

	# the Monday of the series' current week — the week alignment every
	# weekly number must share (matches Fitness.weekly_rollup) — derived
	# from the clock so the plot and the week agree on today
	week_bounds_drop =
		\\DROP VIEW IF EXISTS week_bounds
	week_bounds =
		\\CREATE VIEW week_bounds AS
		\\SELECT date(today, '-6 days', 'weekday 1') AS mon
		\\FROM series_clock

	# the heart-rate zones as configured, one row: `zones_set` is 1 when all
	# four global ceilings hr_z1_max..hr_z4_max hold a positive number, the
	# set analyze requires before it scores anything; z1_max..z4_max are the
	# global ceilings, 0 where absent; `override_sports` lists, comma
	# separated and sorted, the sports a per-sport key (hr_z<n>_max_<sport>)
	# names, lowercase keys only, since analyze reads a sport's zones through
	# Intensity.hr_zone_key, which lowercases the sport; `age` is the
	# configured age when it is a whole number, 0 when it is unset or not
	# one, which core ZoneSource reads the age formula's zones by. The
	# intensity split below reads `zones_set`, and the window's legend reads
	# the whole row, so the two agree on whether zones exist.
	hr_zone_config_drop =
		\\DROP VIEW IF EXISTS hr_zone_config
	hr_zone_config =
		\\CREATE VIEW hr_zone_config AS
		\\SELECT CASE WHEN (SELECT COUNT(*) FROM config c WHERE c.key IN ('hr_z1_max', 'hr_z2_max', 'hr_z3_max', 'hr_z4_max') AND CAST(c.value AS REAL) > 0) = 4 THEN 1 ELSE 0 END AS zones_set,
		\\       COALESCE((SELECT CAST(c.value AS REAL) FROM config c WHERE c.key = 'hr_z1_max'), 0.0) AS z1_max,
		\\       COALESCE((SELECT CAST(c.value AS REAL) FROM config c WHERE c.key = 'hr_z2_max'), 0.0) AS z2_max,
		\\       COALESCE((SELECT CAST(c.value AS REAL) FROM config c WHERE c.key = 'hr_z3_max'), 0.0) AS z3_max,
		\\       COALESCE((SELECT CAST(c.value AS REAL) FROM config c WHERE c.key = 'hr_z4_max'), 0.0) AS z4_max,
		\\       COALESCE((SELECT group_concat(s, ',') FROM (SELECT DISTINCT substr(CAST(c.key AS TEXT), 11) AS s FROM config c WHERE c.key GLOB 'hr_z[1-4]_max_?*' AND CAST(c.key AS TEXT) = lower(CAST(c.key AS TEXT)) ORDER BY s)), '') AS override_sports,
		\\       COALESCE((SELECT CASE WHEN x.t GLOB '[0-9]*' AND x.t NOT GLOB '*[^0-9]*' THEN CAST(x.t AS INTEGER)
		\\                             WHEN x.t GLOB '-[0-9]*' AND substr(x.t, 2) NOT GLOB '*[^0-9]*' THEN CAST(x.t AS INTEGER)
		\\                             ELSE 0 END
		\\                 FROM (SELECT trim(CAST(c.value AS TEXT)) AS t FROM config c WHERE c.key = 'age') x), 0) AS age

	# one row per per-sport zone key analyze reads (hr_z<n>_max_<sport>):
	# `zone` is the zone it caps, 1 to 4, `sport` the lowercased sport type
	# it names and `ceiling` its value to the beat. Only lowercase keys with
	# a positive value count, the keys Intensity.hr_zone_key builds and
	# analyze takes over the global ceiling. Core ZoneSource.bounds_for reads
	# a sport's zones from these rows and hr_zone_config's global ceilings.
	hr_zone_overrides_drop =
		\\DROP VIEW IF EXISTS hr_zone_overrides
	hr_zone_overrides =
		\\CREATE VIEW hr_zone_overrides AS
		\\SELECT CAST(substr(CAST(c.key AS TEXT), 5, 1) AS INTEGER) AS zone,
		\\       CAST(substr(CAST(c.key AS TEXT), 11) AS TEXT) AS sport,
		\\       CAST(ROUND(CAST(c.value AS REAL)) AS INTEGER) AS ceiling
		\\FROM config c
		\\WHERE c.key GLOB 'hr_z[1-4]_max_?*' AND CAST(c.key AS TEXT) = lower(CAST(c.key AS TEXT)) AND CAST(c.value AS REAL) > 0

	# one row per marked 30-minute test (kind tt30): the threshold heart rate
	# it measured, to the beat. Zones whose ceilings are the ones such a
	# threshold gives rest on a test, not on an estimate (core ZoneSource.of).
	hr_zone_tests_drop =
		\\DROP VIEW IF EXISTS hr_zone_tests
	hr_zone_tests =
		\\CREATE VIEW hr_zone_tests AS
		\\SELECT tt.activity_id AS activity_id, CAST(ROUND(CAST(tt.value AS REAL)) AS INTEGER) AS threshold_hr
		\\FROM threshold_tests tt
		\\WHERE tt.kind = 'tt30'

	# one row per activity: its day, seconds by HR zone, and seconds by
	# intensity class. The classes come from heart-rate zones first (easy
	# z1+z2, moderate z3, hard z4+z5, under the sport's own zones), because
	# the 80/20 split is a heart-rate measure: second-by-second power and
	# pace class every short surge as harder, and heart rate does not rise
	# for one. `split_by` names the source:
	#   hr          zones are set and the session's HR stream is
	#               representative (avg_hr_stream is not NULL: its in-band
	#               samples span at least half the session)
	#   unjudged    otherwise, a stored pi_* split read against a threshold
	#               whose source is `unjudged` (split_source_used): heart
	#               rate judged none of the bests it stands on and no marked
	#               test or told effort sets it (Thresholds.unjudged_sql).
	#               Such a threshold may be the athlete's easy output, an FTP
	#               or a threshold pace alike, so the split read against it
	#               is not known; the three classes are 0 and the session is
	#               no hard session (ADR 0025's update of 2026-12-26)
	#   power_pace  otherwise, the stored pi_* split when it holds any
	#               seconds: power-derived with watts, pace-derived for a
	#               distance sport without
	#   hr          otherwise, whatever zone seconds a partial HR stream
	#               holds, when zones are set
	#   none        no split; the three classes are 0
	# With no zones set (hr_zone_config.zones_set = 0) the stored zone
	# seconds were classified by zones no longer configured, so only the
	# power/pace split counts.
	#
	# split_source_used is the source of the threshold analyze read the split
	# against: the FTP's for watts and an erg, the threshold speed's
	# otherwise, the other setting's for a session scored across settings.
	# A row scored before that column existed holds it NULL until analyze
	# rescores it, and is read by split_source_sql from the sources it did
	# store: the FTP's where it kept watts or is an erg off the water, the
	# threshold speed's otherwise. Such a row names no source for the other
	# setting's threshold, so one scored across settings is read as judged
	# until analyze rescores it.
	#
	# `hard_session` is 1 when the session holds 5 minutes or more of hard
	# time: the one rule a hard day, the last hard session and an easy
	# session count are all read by.
	#
	# `polarized` is 1 when the activity counts toward an easy/moderate/hard
	# SHARE. An 80/20 verdict is about endurance work, and wrist HR during
	# lifting reads as easy time that would inflate it, so a type in
	# Sports.never_polarized is always out, a Workout is out when the
	# athlete has declared their Workouts lifting (workout_lifting_sql), and
	# any other strength-like type (Sports.class) is out when it has
	# recorded sets: with none, a workout is most often a class worked by
	# heart rate. Only the WeightTraining family (weight training and
	# workout) can have sets today. Hard-session predicates read every
	# activity, polarized or not, so a hard lifting session still counts as
	# a hard day.
	strength_like_sql : Str
	strength_like_sql = sql_list(Sports.strength_like)

	never_polarized_sql : Str
	never_polarized_sql = sql_list(Sports.never_polarized)

	# true for a Workout while the config row Sports.workout_lifting_key
	# reads Sports.workout_lifting_on, read from the config table as
	# hr_zone_config reads the zones, so a change to the row reaches every
	# session at the next read; an absent row is false
	workout_lifting_sql : Str
	workout_lifting_sql = "a.sport_type = 'Workout' AND COALESCE((SELECT CAST(c.value AS TEXT) FROM config c WHERE c.key = '${Sports.workout_lifting_key}'), '') = '${Sports.workout_lifting_on}'"

	# sport type names as a quoted SQL list; the names are stride's own
	# constants, so no value from outside reaches the SQL
	sql_list : List(Str) -> Str
	sql_list = |types| Str.join_with(List.map(types, |t| "'${t}'"), ", ")

	# the source of the threshold a row's stored split was read against, by
	# the rule the view's comment states
	split_source_sql : Str
	split_source_sql = "COALESCE(m.split_source_used, CASE WHEN COALESCE(m.watts_samples_total, 0) > COALESCE(m.watts_samples_dropped, 0) OR (${Sports.erg_paced_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")}) THEN m.ftp_source_used ELSE m.pace_source_used END)"

	activity_intensity_drop =
		\\DROP VIEW IF EXISTS activity_intensity
	activity_intensity =
		\\CREATE VIEW activity_intensity AS
		\\SELECT k.activity_id, k.day, k.z1_s, k.z2_s, k.z3_s, k.z4_s, k.z5_s,
		\\       k.easy_s, k.moderate_s, k.hard_s, k.split_by,
		\\       CASE WHEN k.hard_s >= 300 THEN 1 ELSE 0 END AS hard_session,
		\\       k.polarized
		\\FROM (
		\\  SELECT s.activity_id, s.day, s.z1_s, s.z2_s, s.z3_s, s.z4_s, s.z5_s, s.split_by, s.polarized,
		\\         CASE s.split_by WHEN 'hr' THEN s.z1_s + s.z2_s WHEN 'power_pace' THEN s.pi_easy ELSE 0 END AS easy_s,
		\\         CASE s.split_by WHEN 'hr' THEN s.z3_s WHEN 'power_pace' THEN s.pi_moderate ELSE 0 END AS moderate_s,
		\\         CASE s.split_by WHEN 'hr' THEN s.z4_s + s.z5_s WHEN 'power_pace' THEN s.pi_hard ELSE 0 END AS hard_s
		\\  FROM (
		\\    SELECT a.id AS activity_id,
		\\           substr(a.start_local, 1, 10) AS day,
		\\           COALESCE(m.z1_s, 0) AS z1_s, COALESCE(m.z2_s, 0) AS z2_s,
		\\           COALESCE(m.z3_s, 0) AS z3_s, COALESCE(m.z4_s, 0) AS z4_s,
		\\           COALESCE(m.z5_s, 0) AS z5_s,
		\\           COALESCE(m.pi_easy_s, 0) AS pi_easy, COALESCE(m.pi_moderate_s, 0) AS pi_moderate,
		\\           COALESCE(m.pi_hard_s, 0) AS pi_hard,
		\\           CASE WHEN hz.zones_set = 1 AND m.avg_hr_stream IS NOT NULL
		\\                     AND COALESCE(m.z1_s, 0) + COALESCE(m.z2_s, 0) + COALESCE(m.z3_s, 0) + COALESCE(m.z4_s, 0) + COALESCE(m.z5_s, 0) > 0 THEN 'hr'
		\\                WHEN COALESCE(m.pi_easy_s, 0) + COALESCE(m.pi_moderate_s, 0) + COALESCE(m.pi_hard_s, 0) > 0
		\\                     AND COALESCE(${split_source_sql}, '') = '${Scoring.unjudged_source}' THEN '${Scoring.unjudged_source}'
		\\                WHEN COALESCE(m.pi_easy_s, 0) + COALESCE(m.pi_moderate_s, 0) + COALESCE(m.pi_hard_s, 0) > 0 THEN 'power_pace'
		\\                WHEN hz.zones_set = 1
		\\                     AND COALESCE(m.z1_s, 0) + COALESCE(m.z2_s, 0) + COALESCE(m.z3_s, 0) + COALESCE(m.z4_s, 0) + COALESCE(m.z5_s, 0) > 0 THEN 'hr'
		\\                ELSE 'none' END AS split_by,
		\\           CASE WHEN a.sport_type IN (${never_polarized_sql}) THEN 0
		\\                WHEN ${workout_lifting_sql} THEN 0
		\\                WHEN a.sport_type IN (${strength_like_sql}) AND EXISTS (SELECT 1 FROM strength_sets ss WHERE ss.activity_id = a.id) THEN 0
		\\                ELSE 1 END AS polarized
		\\    FROM activities a
		\\    LEFT JOIN activity_metrics m ON m.activity_id = a.id
		\\    CROSS JOIN hr_zone_config hz
		\\  ) s
		\\) k

	# one row per polarized session activity_intensity split by heart rate,
	# with its day and sport type: the sessions whose zones decide whether a
	# span's easy/moderate boundary is an estimate (core ZoneSource.estimate,
	# sport by sport). A session with no sport type names none. Each reader
	# takes the distinct sport types of its own span by `day`.
	hr_split_sessions_drop =
		\\DROP VIEW IF EXISTS hr_split_sessions
	hr_split_sessions =
		\\CREATE VIEW hr_split_sessions AS
		\\SELECT ai.activity_id AS activity_id, ai.day AS day, CAST(a.sport_type AS TEXT) AS sport_type
		\\FROM activity_intensity ai
		\\JOIN activities a ON a.id = ai.activity_id
		\\WHERE ai.split_by = 'hr' AND ai.polarized = 1 AND COALESCE(a.sport_type, '') <> ''

	# a session's average heart rate as every surface scores and shows it:
	# the in-band mean of its HR stream when analyze could take one
	# (activity_metrics.avg_hr_stream), else the average Strava recorded,
	# NULL when neither exists. The recorded average stays on activities.
	activity_hr_drop =
		\\DROP VIEW IF EXISTS activity_hr
	activity_hr =
		\\CREATE VIEW activity_hr AS
		\\SELECT a.id AS activity_id,
		\\       COALESCE(m.avg_hr_stream, a.avg_hr) AS avg_hr_scored
		\\FROM activities a
		\\LEFT JOIN activity_metrics m ON m.activity_id = a.id

	# one row per activity per recorded ladder rung: WHICH columns are the
	# power ladder and which population each row belongs to live here and
	# nowhere else. `sport_family` is the power population
	# (Sports.power_population_sql): the family, or the rows on the water under
	# a key of their own, so oarlock and erg watts never meet in one curve.
	# `setting` is the session's setting (Sports.session_setting_sql), which a
	# curve of one setting reads. 0 and NULL in a raw best_* column both mean
	# unrecorded, and the view emits no row for either. Windowed bests, all-time PRs and health reports aggregate
	# this differently, but they unpivot identically.
	# the ladder's rungs as a LIST, one row each whether or not any session
	# has recorded one: the unpivot below emits a row only where a session
	# has a value, so an athlete whose longest effort is five minutes has no
	# 10-, 20- or 60-minute row there, and a reader that took its rung list
	# from the unpivot would draw a ladder that shrank with the history. A
	# rung joins here, and a rung added to the unpivot is added here in the
	# same edit; the two lists are pinned equal by the e2e suite.
	#
	# `scored` says whether analyze has scored any row for the rung. Analyze
	# writes every rung but the 20-minute one as 0 beside no best, so a
	# column NULL on every metrics row is one added after those rows were
	# scored, which the next analyze fills: a reader says nothing about a
	# rung that is not scored, since its absence says nothing about the
	# athlete. A home with no metrics row at all reads every rung scored, as
	# it has nothing to fill. The 20-minute best is NULL beside no best, so
	# its NULL cannot tell the two apart, and it reads scored.
	power_ladder_rungs_drop =
		\\DROP VIEW IF EXISTS power_ladder_rungs
	power_ladder_rungs =
		\\CREATE VIEW power_ladder_rungs AS
		\\SELECT '5s' AS rung, 5 AS secs, ${rung_scored("best_5s_w")} AS scored UNION ALL SELECT '15s', 15, ${rung_scored("best_15s_w")} UNION ALL SELECT '30s', 30, ${rung_scored("best_30s_w")} UNION ALL SELECT '1min', 60, ${rung_scored("best_60s_w")}
		\\UNION ALL SELECT '5min', 300, ${rung_scored("best_300s_w")} UNION ALL SELECT '10min', 600, ${rung_scored("best_600s_w")} UNION ALL SELECT '15min', 900, ${rung_scored("best_900s_w")} UNION ALL SELECT '20min', 1200, 1 UNION ALL SELECT '60min', 3600, ${rung_scored("best_3600s_w")}

	# whether analyze has scored any metrics row for a ladder column, or no
	# row is on record (power_ladder_rungs' `scored`)
	rung_scored : Str -> Str
	rung_scored = |col| "(CASE WHEN NOT EXISTS (SELECT 1 FROM activity_metrics) OR EXISTS (SELECT 1 FROM activity_metrics WHERE ${col} IS NOT NULL) THEN 1 ELSE 0 END)"

	activity_power_ladder_drop =
		\\DROP VIEW IF EXISTS activity_power_ladder
	activity_power_ladder =
		\\CREATE VIEW activity_power_ladder AS
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '5s' AS rung, 5 AS secs, m.best_5s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_5s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '15s' AS rung, 15 AS secs, m.best_15s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_15s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '30s' AS rung, 30 AS secs, m.best_30s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_30s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '1min' AS rung, 60 AS secs, m.best_60s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_60s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '5min' AS rung, 300 AS secs, m.best_300s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_300s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '10min' AS rung, 600 AS secs, m.best_600s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_600s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '15min' AS rung, 900 AS secs, m.best_900s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_900s_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '20min' AS rung, 1200 AS secs, m.best_20min_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_20min_w, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, ${Sports.power_population_sql("a")} AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '60min' AS rung, 3600 AS secs, m.best_3600s_w AS watts
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_3600s_w, 0) > 0

	# the speed twin of the power ladder: one row per activity per recorded
	# speed rung, in m/s, keyed by the exact sport_type as well as the family,
	# since critical speed is fitted per sport, and by the session's setting
	# (Sports.session_setting_sql), so a belt's speed and the road's, or a
	# pool's and open water's, never meet in one curve. `span_s` is the
	# moving seconds the best covers: the rung's seconds on a 1 Hz recording,
	# more for a best read between a sparse recording's samples
	# (Curves.sample_best) or inside a swim's lap longer than the rung
	# (Laps.covered_s). The rung list stands beside it for the same reason
	# power_ladder_rungs does, and the two are pinned equal by the e2e suite.
	# Every speed rung reads `scored`: a speed best is NULL beside no best, so
	# a NULL cannot say whether analyze scored the row.
	pace_ladder_rungs_drop =
		\\DROP VIEW IF EXISTS pace_ladder_rungs
	pace_ladder_rungs =
		\\CREATE VIEW pace_ladder_rungs AS
		\\SELECT '5min' AS rung, 300 AS secs, 1 AS scored UNION ALL SELECT '10min', 600, 1 UNION ALL SELECT '20min', 1200, 1

	activity_pace_ladder_drop =
		\\DROP VIEW IF EXISTS activity_pace_ladder
	activity_pace_ladder =
		\\CREATE VIEW activity_pace_ladder AS
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, a.sport_family AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '5min' AS rung, 300 AS secs, m.best_300s_speed AS speed, COALESCE(m.best_300s_span_s, 300) AS span_s
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_300s_speed, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, a.sport_family AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '10min' AS rung, 600 AS secs, m.best_600s_speed AS speed, COALESCE(m.best_600s_span_s, 600) AS span_s
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_600s_speed, 0) > 0
		\\UNION ALL
		\\SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, a.sport_family AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '20min' AS rung, 1200 AS secs, m.best_20min_speed AS speed, COALESCE(m.best_20min_span_s, 1200) AS span_s
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_20min_speed, 0) > 0

	# A run's race distances: one row per run of the run family per distance
	# (core Races.distances) it holds a best over or recorded at least
	# core Races.short_share of, keyed as the pace ladder is by sport type,
	# family and setting, with the whole run's distance beside it, so a
	# reader names the run every best lies in. `status` says what the row
	# is: `timed`, a best of `secs` (Curves.race_best) with `z4_s`, its
	# seconds of heart rate above the zone 3 ceiling, NULL unjudged;
	# `not_scored`, a run analyze has not read for its race distances yet
	# (race_read NULL); `no_stream`, a run read without a distance stream
	# (race_read 0), a manual entry or one whose stream has not arrived;
	# `not_timed`, a run that recorded the distance and
	# holds no stretch of it unbroken by a jump; `short`, a run that recorded
	# a little less than the distance.
	activity_race_bests_drop =
		\\DROP VIEW IF EXISTS activity_race_bests
	activity_race_bests = {
		arm = |d| {
			m = d.metres.to_str()
			short = (d.metres * Races.short_share).to_str()
			status = "CASE WHEN COALESCE(m.${d.column}, 0) > 0 THEN 'timed' WHEN m.race_read IS NULL THEN 'not_scored' WHEN m.race_read = 0 THEN 'no_stream' WHEN COALESCE(a.distance, 0) >= ${m} THEN 'not_timed' ELSE 'short' END"
			"SELECT a.id AS activity_id, substr(a.start_local, 1, 10) AS day, a.start_local AS start_local, a.sport_type AS sport_type, a.sport_family AS sport_family, ${Sports.session_setting_sql("a")} AS setting, '${d.key}' AS distance, ${m} AS metres, m.${d.column} AS secs, m.${d.z4_column} AS z4_s, COALESCE(a.distance, 0) AS run_m, ${status} AS status FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_family = '${Sports.canonical("Run")}' AND (COALESCE(m.${d.column}, 0) > 0 OR COALESCE(a.distance, 0) >= ${short})"
		}
		"CREATE VIEW activity_race_bests AS\n${Str.join_with(List.map(Races.distances, arm), "\nUNION ALL\n")}"
	}

	# twelve Monday weeks of load and CTL slope: the week's TSS, its
	# end-of-week CTL, the ramp (CTL change vs the prior week's end), and
	# ramp_4wk, the CTL gained a week averaged over the four weeks that end
	# on the week's last day: that day's CTL less the CTL 28 days before,
	# over four, the figure `stride summary` prints as ramp_28d_avg and
	# core Load.fast_build reads (ADR 0031). ramp_4wk is NULL, unjudged,
	# when daily_load holds no day 28 days before, so no week is judged
	# whose four weeks begin before the history (ADR 0029).
	# Anchored on week_bounds; empty weeks materialize as zero rows.
	weekly_ramp_drop =
		\\DROP VIEW IF EXISTS weekly_ramp
	weekly_ramp =
		\\CREATE VIEW weekly_ramp AS
		\\WITH mondays(wk) AS (SELECT date(mon, '-77 days') FROM week_bounds UNION ALL SELECT date(wk, '+7 days') FROM mondays WHERE wk < (SELECT mon FROM week_bounds)),
		\\wtss AS (SELECT date(day, '-6 days', 'weekday 1') AS awk, SUM(COALESCE(tss, 0)) AS tss FROM daily_load WHERE day >= (SELECT date(mon, '-77 days') FROM week_bounds) GROUP BY awk),
		\\wctl AS (SELECT date(day, '-6 days', 'weekday 1') AS awk, MAX(day) AS last_day FROM daily_load WHERE day >= (SELECT date(mon, '-84 days') FROM week_bounds) GROUP BY awk)
		\\SELECT m.wk AS wk, COALESCE(t.tss, 0) AS tss, COALESCE(dl.ctl, 0) AS ctl_end,
		\\       COALESCE(dl.ctl, 0) - COALESCE(prev.ctl, COALESCE(dl.ctl, 0)) AS ramp,
		\\       (dl.ctl - p4.ctl) / 4.0 AS ramp_4wk
		\\FROM mondays m
		\\LEFT JOIN wtss t ON t.awk = m.wk
		\\LEFT JOIN wctl wc ON wc.awk = m.wk
		\\LEFT JOIN daily_load dl ON dl.day = wc.last_day
		\\LEFT JOIN wctl pwc ON pwc.awk = date(m.wk, '-7 days')
		\\LEFT JOIN daily_load prev ON prev.day = pwc.last_day
		\\LEFT JOIN daily_load p4 ON p4.day = date(wc.last_day, '-28 days')

	# the career, per sport: every session ever, its moving seconds and its
	# meters. The one definition `stats`' all-time table and the window's
	# career view both read; `stats`' year-to-date arm keeps its own cutoff
	# query because a view cannot take a parameter.
	career_totals_drop =
		\\DROP VIEW IF EXISTS career_totals
	career_totals =
		\\CREATE VIEW career_totals AS
		\\SELECT COALESCE(CAST(sport_type AS TEXT), '') AS sport, COUNT(*) AS sessions,
		\\       COALESCE(SUM(moving_time), 0) AS secs,
		\\       COALESCE(SUM(distance), 0) AS meters
		\\FROM activities GROUP BY sport_type

	# calendar-month load off daily_load - the month spine `season` sums and
	# the career view draws. Empty months produce no row; a reader that wants
	# a gapless month axis builds its own spine and joins.
	monthly_load_drop =
		\\DROP VIEW IF EXISTS monthly_load
	monthly_load =
		\\CREATE VIEW monthly_load AS
		\\SELECT substr(CAST(day AS TEXT), 1, 7) AS month, CAST(COALESCE(SUM(tss), 0) AS REAL) AS load
		\\FROM daily_load GROUP BY month ORDER BY month

	# every family's month-close threshold: the value the engine scored that
	# month's LAST scored activity of that family with. `kind` says which
	# quantity it is - 'power' (watts: cycling FTP, rowing erg threshold) or
	# 'pace' (metres per second) - because a reader must format and label them
	# differently and must never plot two kinds on one axis. Stored as SPEED
	# rather than seconds-per-distance: higher is better for both kinds, so an
	# improving athlete's line rises whatever the sport.
	# how much of a month's strength work the parsed sets actually cover:
	# tracked sessions carry a pasted breakdown or an imported log,
	# instructor-led classes never do, so a month's tonnage is a SAMPLE of
	# its training, and a biased sample reads as a trend. One row per
	# strength month: how many of its sessions contributed sets, out of how
	# many the family trained. Shared as a view so every surface states the
	# same denominator.
	# COUPLED to the family gates upstream of strength_sets: this WHERE and
	# the tonnage arm's inner join both assume strength_sets rows only ever
	# belong to the WeightTraining family. That holds because the notes drain
	# fetches descriptions for that family only, `strength import` refuses a
	# log for any other, and the strength_sets rebuild reads only activities
	# of that family — widening one without the others makes a new family's
	# tonnage vanish silently at the join.
	strength_coverage_drop =
		\\DROP VIEW IF EXISTS strength_coverage
	strength_coverage =
		\\CREATE VIEW strength_coverage AS
		\\SELECT fm.month AS month,
		\\       fm.fam AS fam,
		\\       SUM(CASE WHEN EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id) THEN 1 ELSE 0 END) AS covered,
		\\       COUNT(*) AS total
		\\FROM activities a JOIN activity_family_month fm ON fm.activity_id = a.id
		\\WHERE fm.fam = 'WeightTraining'
		\\GROUP BY fm.fam, fm.month

	# one row per activity with the two keys every per-family month series
	# groups on: the family (the generated `sport_family`, which is NULL only
	# when `sport_type` is, falling back to `sport_type`) and the calendar
	# month of its local start. strength_coverage, monthly_threshold and
	# monthly_family_load group on both keys through it, and monthly_ride_ftp
	# takes its month from it, so a rule changed here changes every view that
	# joins it at once.
	activity_family_month_drop =
		\\DROP VIEW IF EXISTS activity_family_month
	activity_family_month =
		\\CREATE VIEW activity_family_month AS
		\\SELECT id AS activity_id,
		\\       CAST(COALESCE(sport_family, sport_type) AS TEXT) AS fam,
		\\       substr(CAST(start_local AS TEXT), 1, 7) AS month
		\\FROM activities

	# a family's load, session count and moving seconds per month, the
	# window's career ground per family; `monthly_load` pools every sport for
	# the same months
	monthly_family_load_drop =
		\\DROP VIEW IF EXISTS monthly_family_load
	monthly_family_load =
		\\CREATE VIEW monthly_family_load AS
		\\SELECT fm.fam AS fam, fm.month AS month,
		\\       CAST(ROUND(COALESCE(SUM(m.tss), 0)) AS INTEGER) AS load,
		\\       COUNT(*) AS sessions,
		\\       CAST(COALESCE(SUM(a.moving_time), 0) AS INTEGER) AS secs
		\\FROM activity_family_month fm JOIN activity_metrics m ON m.activity_id = fm.activity_id
		\\JOIN activities a ON a.id = fm.activity_id
		\\GROUP BY fm.fam, fm.month

	monthly_threshold_drop =
		\\DROP VIEW IF EXISTS monthly_threshold
	# the families a pace threshold is a spine for: the pace sports, never a
	# cycling family whose speed follows the terrain
	pace_spine_sql : Str
	pace_spine_sql = sql_list(Sports.pace_target_families)

	# the families whose pace threshold splits by setting (Sports.pace_splits)
	pace_split_sql : Str
	pace_split_sql = sql_list(List.keep_if(Sports.pace_target_families, Sports.pace_splits))

	monthly_threshold =
		\\CREATE VIEW monthly_threshold AS
		\\-- one row per family, month and threshold KIND: a family can hold both a
		\\-- power and a pace threshold (a run with a power meter), and each kind's
		\\-- month-close value is the one its own last scored session carried. The
		\\-- last session per family and month is found by one grouped pass over a
		\\-- sortable key (start time, then zero-padded id) and joined back, so the
		\\-- view reads each activity a bounded number of times however long the
		\\-- history; a correlated subquery per row would rescan every activity.
		\\WITH pw AS (
		\\  SELECT fm.fam AS fam, fm.month AS month, a.start_local || ':' || printf('%020d', a.id) AS k, m.ftp_used AS v
		\\  FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
		\\  JOIN activity_family_month fm ON fm.activity_id = a.id
		\\  -- a family's power spine is its own population's FTP: rows on the
		\\  -- water score against a population of their own (Sports.on_water)
		\\  WHERE COALESCE(m.ftp_used, 0) > 0 AND NOT ${Sports.on_water_sql("a")}),
		\\pw_last AS (SELECT fam, month, MAX(k) AS k FROM pw GROUP BY fam, month),
		\\pc AS (
		\\  SELECT fm.fam AS fam, fm.month AS month, a.start_local || ':' || printf('%020d', a.id) AS k, m.threshold_pace_used AS v,
		\\         CASE WHEN fm.fam IN (${pace_split_sql}) THEN ${Sports.session_setting_sql("a")} ELSE '' END AS setting
		\\  FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
		\\  JOIN activity_family_month fm ON fm.activity_id = a.id
		\\  -- a pace spine is one setting's threshold where a family's pace splits
		\\  -- by setting (Sports.pace_splits); threshold_pace_used is always the
		\\  -- session's own setting's, never the other one it may be scored from
		\\  WHERE COALESCE(m.threshold_pace_used, 0) > 0 AND fm.fam IN (${pace_spine_sql})),
		\\pc_last AS (SELECT fam, month, setting, MAX(k) AS k FROM pc GROUP BY fam, month, setting)
		\\SELECT pw.month AS month, pw.fam AS fam, 'power' AS kind, CAST(pw.v AS REAL) AS value, '' AS setting
		\\FROM pw JOIN pw_last l ON l.fam = pw.fam AND l.month = pw.month AND l.k = pw.k
		\\UNION ALL
		\\SELECT pc.month AS month, pc.fam AS fam, 'pace' AS kind, CAST(pc.v AS REAL) AS value, pc.setting AS setting
		\\FROM pc JOIN pc_last l ON l.fam = pc.fam AND l.month = pc.month AND l.setting = pc.setting AND l.k = pc.k
		\\-- tonnage is not a threshold: this view is the monthly SPINE series, keyed
		\\-- by kind, and the strength arm sums a month's lifted mass (kg) per family.
		\\-- The view keeps its threshold-era name because the window's spine discovery
		\\-- query reads it by name from a second binary and platform, so a rename
		\\-- changes both at once.
		\\--
		\\-- A month under a THIRD coverage is refused rather than drawn: tracked
		\\-- sessions carry sets, instructor-led classes never can, so a thin month's
		\\-- total is a biased sample that reads as a decline the athlete did not have
		\\-- — a missing point is honest where a misleading one is not. A THIRD and not
		\\-- half, because an athlete alternating tracked sessions with classes lives
		\\-- AT one-half, and a bar there makes months flicker in and out of the chart
		\\-- with which class they happened to book; one-third sits clear of that band
		\\-- while still refusing the mostly-absent months. The rule lives in the view
		\\-- so the CLI and the window cannot disagree about which months exist, and a
		\\-- refused month renders exactly as an unmeasured one: no row, which the
		\\-- career spine bridges with dashes rather than a value.
		\\UNION ALL
		\\SELECT fm.month AS month,
		\\       fm.fam AS fam,
		\\       'tonnage' AS kind,
		\\       CAST(SUM(s.sets * s.reps * s.weight_kg) AS REAL) AS value, '' AS setting
		\\FROM activities a JOIN strength_sets s ON s.activity_id = a.id
		\\JOIN activity_family_month fm ON fm.activity_id = a.id
		\\JOIN strength_coverage c ON c.month = fm.month AND c.fam = fm.fam
		\\WHERE c.covered * 3 >= c.total
		\\GROUP BY fm.fam, fm.month

	# A family's fitness and fatigue at the close of each month: the
	# engine's CTL and ATL steps (core.Load, the same factors daily_load is
	# walked with) run over that family's sessions alone, whatever scored
	# them. A family's walk starts from zero on its first session day, or,
	# when daily_load starts seeded (load_start), on the history's first day
	# from the family's share of the seed for both: the seed times the
	# family's part of the opening's load, the opening beginning on
	# load_start's opening_day, as Fitness.family_seed takes it. It steps
	# every calendar day through the series' today (series_clock), a day
	# without a session stepping with zero load, exactly as
	# rebuild_daily_load! walks every session. A month's values are its last
	# day's, and the open month's are today's. The recurrence is linear in
	# load and in its start, and the shares sum to the seed, so the families'
	# values on one day sum to daily_load's ctl and atl on that day. Form is
	# not here: a family's form is no reading of its own (core
	# Load.split_parts).
	monthly_family_fitness_drop =
		\\DROP VIEW IF EXISTS monthly_family_fitness
	monthly_family_fitness =
		\\CREATE VIEW monthly_family_fitness AS
		\\WITH RECURSIVE fd AS (
		\\  SELECT fm.fam AS fam, substr(CAST(a.start_local AS TEXT), 1, 10) AS day, SUM(COALESCE(m.tss, 0)) AS tss
		\\  FROM activity_metrics m JOIN activities a ON a.id = m.activity_id
		\\  JOIN activity_family_month fm ON fm.activity_id = a.id
		\\  GROUP BY fm.fam, day),
		\\fs AS (
		\\  SELECT f.fam AS fam, s.first_day AS day, SUM(f.tss) * s.seed / (s.early_load + s.late_load) AS seed
		\\  FROM fd f JOIN load_start s ON s.start = 'seeded'
		\\  WHERE f.day >= s.opening_day AND f.day < date(s.opening_day, '+${Load.opening_days.to_str()} days')
		\\  GROUP BY f.fam HAVING SUM(f.tss) > 0),
		\\walk(fam, day, ctl, atl) AS (
		\\  SELECT f.fam, f.day, f.tss * ${Load.ctl_alpha.to_str()}, f.tss * ${Load.atl_alpha.to_str()} FROM fd f
		\\  WHERE f.day = (SELECT MIN(x.day) FROM fd x WHERE x.fam = f.fam)
		\\    AND f.fam NOT IN (SELECT fam FROM fs)
		\\  UNION ALL
		\\  SELECT s.fam, s.day, s.seed + (COALESCE(n.tss, 0) - s.seed) * ${Load.ctl_alpha.to_str()}, s.seed + (COALESCE(n.tss, 0) - s.seed) * ${Load.atl_alpha.to_str()}
		\\  FROM fs s LEFT JOIN fd n ON n.fam = s.fam AND n.day = s.day
		\\  UNION ALL
		\\  SELECT w.fam, date(w.day, '+1 day'), w.ctl + (COALESCE(n.tss, 0) - w.ctl) * ${Load.ctl_alpha.to_str()}, w.atl + (COALESCE(n.tss, 0) - w.atl) * ${Load.atl_alpha.to_str()}
		\\  FROM walk w LEFT JOIN fd n ON n.fam = w.fam AND n.day = date(w.day, '+1 day')
		\\  WHERE w.day < (SELECT today FROM series_clock))
		\\SELECT fam, substr(day, 1, 7) AS month, ctl AS fitness, atl AS fatigue FROM walk
		\\WHERE substr(date(day, '+1 day'), 1, 7) <> substr(day, 1, 7) OR day = (SELECT today FROM series_clock)

	# the FTP the engine scored each month's LAST power-scored Ride-family
	# activity with: the threshold in force when the month closed. Not season's
	# ftp_end, which is a chronological per-day fold with family weighting whose
	# one body is in ReportSeason. A correlated subquery with an id tie-break
	# rather than a window function: the window's bundled SQLite must be able to
	# read every shared view, and window functions are the one modern feature
	# this repo does not assume. One database names one row either way.
	monthly_ride_ftp_drop =
		\\DROP VIEW IF EXISTS monthly_ride_ftp
	monthly_ride_ftp =
		\\CREATE VIEW monthly_ride_ftp AS
		\\SELECT fm.month AS month,
		\\       CAST(m.ftp_used AS REAL) AS ftp
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
		\\JOIN activity_family_month fm ON fm.activity_id = a.id
		\\WHERE COALESCE(m.ftp_used, 0) > 0 AND a.sport_family = 'Ride'
		\\  AND a.id = (SELECT a2.id FROM activities a2
		\\              JOIN activity_metrics m2 ON m2.activity_id = a2.id
		\\              JOIN activity_family_month fm2 ON fm2.activity_id = a2.id
		\\              WHERE COALESCE(m2.ftp_used, 0) > 0 AND a2.sport_family = 'Ride'
		\\                AND fm2.month = fm.month
		\\              ORDER BY a2.start_local DESC, a2.id DESC LIMIT 1)

	# What the unit system is resolved from (core Units.resolve), as both
	# binaries read it: the raw `units` config row, NULL when absent, beside
	# each stored lifting weight above zero, in kilograms. There is always at
	# least one row, `w` NULL when no set carries a weight, so the config value
	# arrives whether or not anything has been lifted.
	units_evidence_drop =
		\\DROP VIEW IF EXISTS units_evidence
	units_evidence =
		\\CREATE VIEW units_evidence AS
		\\SELECT (SELECT CAST(c.value AS TEXT) FROM config c WHERE c.key = 'units') AS config,
		\\       s.w AS w
		\\FROM (SELECT 1) AS one
		\\LEFT JOIN (SELECT CAST(weight_kg AS REAL) AS w FROM strength_sets WHERE weight_kg > 0) AS s ON 1 = 1

	# Every activity a GPS route can be asked for, with where its route
	# stands: the activities that covered ground outside a virtual world (a
	# Virtual* sport's coordinates belong to a game map, not a street), each
	# LEFT JOINed to its `routes` row. `asked` is 1 once sync has stored an
	# answer row; `unread` is 1 for an answer whose body would not decode,
	# with `attempts` its failed fetches. An indoor session with a distance
	# (a rowing machine, a trainer ride) is a candidate too: it is asked
	# once and stores the no-GPS marker. Sync's routes queue selects from
	# it, and the window's empty map reads it to say why it has no route.
	route_state_drop =
		\\DROP VIEW IF EXISTS route_state
	route_state =
		\\CREATE VIEW route_state AS
		\\SELECT a.id AS activity_id,
		\\       a.start_local AS start_local,
		\\       CASE WHEN g.activity_id IS NULL THEN 0 ELSE 1 END AS asked,
		\\       CASE WHEN g.activity_id IS NOT NULL AND g.raw_json IS NULL THEN 1 ELSE 0 END AS unread,
		\\       COALESCE(g.attempts, 0) AS attempts
		\\FROM activities a
		\\LEFT JOIN routes g ON g.activity_id = a.id
		\\WHERE a.moving_time > 0 AND a.distance > 0
		\\  AND COALESCE(a.sport_type, '') NOT LIKE 'Virtual%'

	# Every swim whose laps can be asked for, with where its laps stand, the
	# route_state shape: a swim that covered distance, LEFT JOINed to its
	# `laps` row. Sync's laps queue selects from it.
	lap_state_drop =
		\\DROP VIEW IF EXISTS lap_state
	lap_state =
		\\CREATE VIEW lap_state AS
		\\SELECT a.id AS activity_id,
		\\       a.start_local AS start_local,
		\\       CASE WHEN l.activity_id IS NULL THEN 0 ELSE 1 END AS asked,
		\\       CASE WHEN l.activity_id IS NOT NULL AND l.raw_json IS NULL THEN 1 ELSE 0 END AS unread,
		\\       COALESCE(l.attempts, 0) AS attempts
		\\FROM activities a
		\\LEFT JOIN laps l ON l.activity_id = a.id
		\\WHERE a.moving_time > 0 AND a.distance > 0
		\\  AND ${Sports.sql_canonical_case("a.sport_type")} = 'Swim'

	# One row per stored lap of a swim, in the order Strava lists them, as
	# both binaries read a swim's laps (core Laps.Lap): its start in seconds
	# from the activity's start, both read from their local start dates, its
	# elapsed seconds and distance, and the stream indices it spans. A lap
	# missing a field reads -1 there, which Laps.placed refuses. Only a
	# session of the Swim family has rows, so a swim retyped as another sport
	# keeps its stored laps and no reader of either binary reads them.
	lap_rows_drop =
		\\DROP VIEW IF EXISTS lap_rows
	lap_rows =
		\\CREATE VIEW lap_rows AS
		\\SELECT l.activity_id AS activity_id,
		\\       CAST(j.key AS INTEGER) AS ord,
		\\       COALESCE(CAST(strftime('%s', json_extract(j.value, '$.start_date_local')) AS INTEGER) - CAST(strftime('%s', a.start_local) AS INTEGER), -1) AS start_s,
		\\       COALESCE(CAST(json_extract(j.value, '$.elapsed_time') AS INTEGER), -1) AS elapsed_s,
		\\       COALESCE(CAST(json_extract(j.value, '$.distance') AS REAL), -1.0) AS distance_m,
		\\       COALESCE(CAST(json_extract(j.value, '$.start_index') AS INTEGER), -1) AS start_index,
		\\       COALESCE(CAST(json_extract(j.value, '$.end_index') AS INTEGER), -1) AS end_index
		\\FROM laps l
		\\JOIN activities a ON a.id = l.activity_id,
		\\     json_each(CASE WHEN json_valid(l.raw_json) AND json_type(l.raw_json) = 'array' THEN l.raw_json ELSE '[]' END) j
		\\WHERE ${Sports.sql_canonical_case("a.sport_type")} = 'Swim'

	# The rating each rated session carries: the one `stride rate` stored
	# (`ratings`, judgment tier), else the one the athlete gave in Strava
	# (`activity_details`, mirror tier), with `source` naming which. A
	# session with neither has no row. Every reader of "is this session
	# rated, and how hard" reads it here; scoring reads both sources apart,
	# since the ladder names the rung each one scores from.
	session_ratings_drop =
		\\DROP VIEW IF EXISTS session_ratings
	session_ratings =
		\\CREATE VIEW session_ratings AS
		\\SELECT a.id AS activity_id,
		\\       CAST(COALESCE(r.rpe, d.perceived_exertion) AS REAL) AS rpe,
		\\       CASE WHEN r.activity_id IS NOT NULL THEN 'stride' ELSE 'strava' END AS source
		\\FROM activities a
		\\LEFT JOIN ratings r ON r.activity_id = a.id
		\\LEFT JOIN activity_details d ON d.activity_id = a.id
		\\WHERE r.rpe IS NOT NULL OR d.perceived_exertion IS NOT NULL
}
