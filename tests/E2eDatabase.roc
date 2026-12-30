# Offline checks of concurrent writers and of migrating a legacy database.

import E2eKit exposing [Ctx, check!, need, sh!, sql!, sqlfail_log, str_to_i64, stride!, stride_status!, strjq!, validate_schema!]
import E2ePlan exposing [ten_days_out!]

E2eDatabase :: [].{
	b_concurrency! : Ctx => Try({}, _)
	b_concurrency! = |ctx| {
		# A lock held DETERMINISTICALLY, not a race against a real analyze: the
		# sandbox db computes in well under a second, so a racing reader never
		# overlaps the transaction. A background sqlite3 keeps a transaction open,
		# since its connection lives as long as its stdin does.
		check!("journal mode is WAL", Str.trim(sql!(ctx.db, "PRAGMA journal_mode;")) == "wal")?
		# Clear what analyze must rebuild. Without this the "it wrote" check below passed on
		# rows left by earlier scenarios, so it proved nothing about the run under contention.
		_ = sql!(ctx.db, "DELETE FROM activity_metrics;")
		_ = sql!(ctx.db, "DELETE FROM daily_load;")
		# WAITS FOR THE LOCK, not the clock. This was `sleep 1`, and on a loaded
		# runner sqlite3 may not have applied its BEGIN within that second — then all
		# three assertions below pass against no contention at all. The holder now
		# ANNOUNCES itself from inside the transaction (`SELECT 987654321` after
		# BEGIN, stdout captured); a bare number because 'HOLDER-READY' would need
		# three levels of quote nesting. BOUNDED and LOUD: 100 polls at 0.1s, then
		# HOLDSTATE=timeout and a failing check — a fractional-sleep platform spins
		# its 100 iterations and goes RED, loudly wrong.
		#
		# PROOF THE SIGNAL MEANS WHAT IT CLAIMS: driven on a scratch db,
		# journal_mode=delete blocks a second-connection write (`database is locked`)
		# while WAL succeeds — so the lock is real, and the green this scenario
		# asserts is WAL's doing rather than an absence of contention.
		#
		# A FIFO, not a backgrounded pipeline: `$!` on a pipeline is the last command
		# in some shells and the subshell in others, so `kill $!` could leave sqlite3
		# alive holding the transaction. Fed from a fifo it is a single background
		# command; holding fd 3 open keeps the transaction exactly as long as needed.
		# No `set -e`: a failing analyze would exit before the fifo cleanup and hang
		# every later check — a stuck suite instead of a failed assertion.
		# STRIDE_FORMAT pinned because this bypasses stride! — this check once
		# depended on a variable exported in the developer's shell and not CI.
		held = Str.trim(sh!("f='${ctx.home}/hold.fifo'; o='${ctx.home}/hold.out'; rm -f \"$f\" \"$o\"; mkfifo \"$f\"; sqlite3 '${ctx.db}' < \"$f\" > \"$o\" 2>&1 & holder=$!; exec 3> \"$f\"; printf 'BEGIN;\\nSELECT COUNT(*) FROM activities;\\nSELECT 987654321;\\n' >&3; i=0; while [ $i -lt 100 ]; do grep -q 987654321 \"$o\" 2>/dev/null && break; i=$((i+1)); sleep 0.1; done; grep -q 987654321 \"$o\" 2>/dev/null && echo HOLDSTATE=ready || echo HOLDSTATE=timeout; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' analyze > '${ctx.home}/held.out' 2>&1; exec 3>&-; wait $holder 2>/dev/null; rm -f \"$f\" \"$o\"; cat '${ctx.home}/held.out'"))
		# NOT schema_version: the ERROR envelope carries that too, so matching it would accept
		# the very failure this scenario exists to catch. `converged` appears only in analyze's
		# success payload, and daily_load — emptied above, rebuilt by analyze alone — proves
		# THIS run wrote under contention rather than some earlier one.
		check!("the reader really held the lock before analyze ran", Str.contains(held, "HOLDSTATE=ready"))?
		check!("analyze finishes while a reader holds the db", Str.contains(held, "\"converged\":true"))?
		check!("no busy error under a held read lock", !(Str.contains(held, "Busy")) and !(Str.contains(held, "locked")) and !(Str.contains(held, "\"error\"")))?
		check!("and it rebuilt daily_load under contention", str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))) > 0)?
		# doctor must report the mode actually in force, not assume it engaged
		check!("doctor reports concurrent reads ok", strjq!(ctx, ["doctor"], ".data.concurrent_reads_ok") == "true")?
		check!("doctor reports the journal mode", strjq!(ctx, ["doctor"], ".data.journal_mode") == "wal")?
		Ok({})
	}

	# ── schema migration: a legacy db upgrades with data intact ──────────
	b_migration! : Ctx => Try({}, _)
	b_migration! = |ctx| {
		mighome = Str.trim(sh!("mktemp -d"))
		migdb = "${mighome}/.stride/db.sqlite"
		# the one fixture write that does not go through sql! — it reads a FILE rather than a
		# heredoc — so it gets the same timeout and logs to the same run-scoped file by hand
		# rather than being the single unguarded sqlite3 write left in the file it is hardening
		_ = sh!("mkdir -p '${mighome}/.stride' && sqlite3 -cmd '.timeout 5000' '${migdb}' 2>'${sqlfail_log}.err' < tests/fixtures/db/v1-legacy.sql || { echo \"sqlite3 failed seeding the v1 fixture into ${migdb}:\" >> '${sqlfail_log}'; cat '${sqlfail_log}.err' >> '${sqlfail_log}'; }")
		check!("fixture starts at user_version 1", Str.trim(sql!(migdb, "PRAGMA user_version;")) == "1")?
		# any command that OPENS the db runs migrations. Not `config get ftp_ride`:
		# a derived key is refused before open_db!, so it never touches the db and
		# would not exercise the migration path.
		_ = stride!(ctx.bin, mighome, ["config", "get", "timezone"])
		migv = str_to_i64(Str.trim(sql!(migdb, "PRAGMA user_version;")))
		check!("migration advances schema version", migv > 1)?
		check!("rename preserves planned session row", Str.trim(sql!(migdb, "SELECT session_type FROM planned_sessions WHERE id=1;")) == "vo2max")?
		# §9c's judgment-tier promise covers config too, and the fixture carries rows —
		# planned_sessions was the only judgment table the migration block re-asserted,
		# so a migration that wiped config passed this suite (audit finding)
		check!("migration preserves judgment-tier config rows", Str.trim(sql!(migdb, "SELECT value FROM config WHERE key='hr_z2_max';")) == "153")?
		check!("ratings table created", Str.contains(sql!(migdb, "SELECT 1 FROM ratings LIMIT 0; SELECT 'ok';"), "ok"))?
		check!("strength_logs table created, with its three columns", Str.trim(sql!(migdb, "SELECT group_concat(name, ',') FROM pragma_table_info('strength_logs');")) == "activity_id,payload,imported_at")?
		check!("metric provenance columns added", Str.contains(sql!(migdb, "SELECT load_model, metrics_rev, zones_used FROM activity_metrics LIMIT 0; SELECT 'ok';"), "ok"))?
		check!("weighted_avg_watts column added", Str.contains(sql!(migdb, "SELECT weighted_avg_watts FROM activities LIMIT 0; SELECT 'ok';"), "ok"))?
		check!("activities survive migration", Str.trim(sql!(migdb, "SELECT COUNT(*) FROM activities;")) == "2")?
		# the idempotency re-run must OPEN the db; ftp_ride no longer does (refused before
		# open_db!), so it would test nothing here — timezone still goes through the db
		_ = stride!(ctx.bin, mighome, ["analyze"])
		_ = stride!(ctx.bin, mighome, ["config", "get", "timezone"])
		check!("re-run idempotent (version stable)", str_to_i64(Str.trim(sql!(migdb, "PRAGMA user_version;"))) == migv)?
		check!("re-run keeps data", Str.trim(sql!(migdb, "SELECT COUNT(*) FROM activities;")) == "2")?
		# No guard of its own: migdb is a SECOND sandbox, and a per-db log needed a per-db
		# check here to be read at all before this `rm -rf` deleted it. The run-scoped log
		# made that check redundant — run_all!'s single one covers this sandbox too, and
		# covers it on the ABORT path as well, which a check placed here never could.
		_ = sh!("rm -rf '${mighome}'")
		# ── v38 to v39: a body stored before stride refused unreadable ones. v39 adds
		# only stream_retries, so a v38 database is a current one without that table.
		v38home = Str.trim(sh!("mktemp -d"))
		v38db = "${v38home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v38home, ["init"])
		_ = sql!(v38db, "DROP TABLE stream_retries; PRAGMA user_version = 38; INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (981,'stored before v39','Ride','${ctx.d1}T07:00:00Z',1800),(982,'readable','Ride','${ctx.d2}T07:00:00Z',1800); INSERT INTO streams (activity_id, raw_json) VALUES (981, 'not json at all'), (982, '{}');")
		_ = stride!(ctx.bin, v38home, ["config", "get", "timezone"])
		check!("migrating a v38 database queues its stored body that is not JSON, and only that one", Str.trim(sql!(v38db, "SELECT group_concat(activity_id || ':' || attempts) FROM stream_retries;")) == "981:0")?
		check!("...so the next plain sync owes it a fetch", strjq!({ ..ctx, home: v38home, db: v38db }, ["doctor"], ".data.pending_streams") == "1")?
		_ = sh!("rm -rf '${v38home}'")
		# ── v44 to v45: a v44 database has the threshold-test table but not the
		# plan's target_result column, which the window's plan view selects; a
		# version that did not move past it would leave every plan row unreadable.
		v44home = Str.trim(sh!("mktemp -d"))
		v44db = "${v44home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v44home, ["init"])
		_ = sql!(v44db, "ALTER TABLE planned_sessions DROP COLUMN target_result; PRAGMA user_version = 44;")
		_ = stride!(ctx.bin, v44home, ["config", "get", "timezone"])
		check!("migrating a v44 database adds the plan's target_result column", Str.trim(sql!(v44db, "SELECT count(*) FROM pragma_table_info('planned_sessions') WHERE name = 'target_result';")) == "1")?
		_ = sh!("rm -rf '${v44home}'")
		# ── v45 to v46: the monthly_threshold view is rebuilt. A v45 database keeps
		# whatever view it was built with until the version moves; the new one finds
		# each month's last session in one grouped pass (no correlated scan) and
		# keeps rides out of the pace spine.
		v45home = Str.trim(sh!("mktemp -d"))
		v45db = "${v45home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v45home, ["init"])
		_ = sql!(v45db, "DROP VIEW monthly_threshold; CREATE VIEW monthly_threshold AS SELECT '2000-01' AS month, 'Ride' AS fam, 'pace' AS kind, 1.0 AS value; PRAGMA user_version = 45;")
		_ = sql!(v45db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9831,'ride with speed','Ride','2026-05-02T08:00:00Z',3600,30000),(9832,'run','Run','2026-05-03T08:00:00Z',1800,6000); INSERT INTO activity_metrics (activity_id,ftp_used,threshold_pace_used,metrics_rev) VALUES (9831,240,8.0,1),(9832,0,3.6,1);")
		_ = stride!(ctx.bin, v45home, ["config", "get", "timezone"])
		check!("migrating a v45 database rebuilds the monthly_threshold view", Str.contains(Str.trim(sql!(v45db, "SELECT sql FROM sqlite_master WHERE name = 'monthly_threshold';")), "pc_last"))?
		# a correlated subquery that SCANS is a full pass per outer row (quadratic);
		# one that SEARCHES an index, as strength_coverage's EXISTS does, is a lookup
		check!("...whose plan scans nothing per row", Str.trim(sh!("sqlite3 '${v45db}' 'EXPLAIN QUERY PLAN SELECT * FROM monthly_threshold;' | awk '/CORRELATED/{c=1; next} c && /SCAN/{bad=1} {c=0} END{print (bad ? \"scan\" : \"ok\")}'")) == "ok")?
		check!("...and whose pace spine leaves rides out", Str.trim(sql!(v45db, "SELECT group_concat(fam || ':' || kind, ',') FROM (SELECT fam, kind FROM monthly_threshold WHERE month = '2026-05' AND kind <> 'tonnage' ORDER BY fam, kind);")) == "Ride:power,Run:pace")?
		_ = sh!("rm -rf '${v45home}'")
		# v47 adds the routes mirror. A v46 database has no routes table, so the
		# migration creates it, and a sync's routes drain finds every activity
		# owed rather than failing on a missing table.
		v46home = Str.trim(sh!("mktemp -d"))
		v46db = "${v46home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v46home, ["init"])
		_ = sql!(v46db, "DROP TABLE routes; PRAGMA user_version = 46; INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9841,'ride before routes','Ride','2026-05-04T08:00:00Z',3600,30000);")
		_ = stride!(ctx.bin, v46home, ["config", "get", "timezone"])
		check!("migrating a v46 database creates the routes table and owes its ride a route", Str.trim(sql!(v46db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'routes';")) == "1" and Str.trim(sh!("HOME='${v46home}' STRIDE_FORMAT=json '${ctx.bin}' doctor 2>/dev/null | jq -r '.data.pending_routes'")) == "1")?
		_ = sh!("rm -rf '${v46home}'")
		# v50 drops the base map's two tables, which the retired `basemap` filled,
		# and keeps the routes the map still draws. A v49 database holding both,
		# with rows, loses them; its route stays.
		v49home = Str.trim(sh!("mktemp -d"))
		v49db = "${v49home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v49home, ["init"])
		_ = sql!(v49db, "CREATE TABLE map_ways (way_id INTEGER PRIMARY KEY, kind TEXT NOT NULL, points TEXT NOT NULL); CREATE TABLE map_blocks (lat_block INTEGER NOT NULL, lng_block INTEGER NOT NULL, fetched_at TEXT NOT NULL, PRIMARY KEY (lat_block, lng_block)); INSERT INTO map_ways VALUES (11, 'arterial', '[41.88,-87.63,41.89,-87.64]'); INSERT INTO map_blocks VALUES (418, -877, '2026-11-19'); INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9851,'ride with a route','Ride','2026-05-04T08:00:00Z',3600,30000); INSERT INTO routes (activity_id, raw_json) VALUES (9851, '{}'); PRAGMA user_version = 49;")
		_ = stride!(ctx.bin, v49home, ["config", "get", "timezone"])
		check!("migrating a v49 database drops the base map's two tables and keeps its routes", Str.trim(sql!(v49db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN ('map_ways', 'map_blocks');")) == "0" and Str.trim(sql!(v49db, "SELECT COUNT(*) FROM routes WHERE activity_id = 9851;")) == "1" and Str.trim(sql!(v49db, "PRAGMA user_version;")) == "89")?
		_ = sh!("rm -rf '${v49home}'")
		# v67 adds a swim's laps (mirror), the views both binaries read them
		# through, and the metrics row's laps input, pool length, rests source and
		# route input: a v66 database gains them and owes its swim a laps read
		v66home = Str.trim(sh!("mktemp -d"))
		v66db = "${v66home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v66home, ["init"])
		_ = sql!(v66db, "DROP VIEW lap_rows; DROP VIEW lap_state; DROP TABLE laps; ALTER TABLE activity_metrics DROP COLUMN laps_len_used; ALTER TABLE activity_metrics DROP COLUMN pool_length_m; ALTER TABLE activity_metrics DROP COLUMN rests_from; ALTER TABLE activity_metrics DROP COLUMN route_gps_used; INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9861,'swim before laps','Swim','2026-05-04T08:00:00Z',2400,2000); PRAGMA user_version = 66;")
		_ = stride!(ctx.bin, v66home, ["config", "get", "timezone"])
		check!("migrating a v66 database creates the laps table, its views and columns, and owes its swim a laps read", Str.trim(sql!(v66db, "SELECT (SELECT COUNT(*) FROM sqlite_master WHERE name IN ('laps', 'lap_rows', 'lap_state')) || '/' || (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('laps_len_used', 'pool_length_m', 'rests_from', 'route_gps_used')) || '/' || (SELECT COUNT(*) FROM lap_state WHERE asked = 0 AND activity_id = 9861) || '/' || (SELECT user_version FROM pragma_user_version);")) == "3/4/1/89")?
		_ = sh!("rm -rf '${v66home}'")
		# v72 adds the fastest 400 m and 200 m efforts a swim swam
		# between rests, which its critical swim speed is derived from: a v67
		# database gains both columns
		v67home = Str.trim(sh!("mktemp -d"))
		v67db = "${v67home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v67home, ["init"])
		_ = sql!(v67db, "ALTER TABLE activity_metrics DROP COLUMN best_400m_s; ALTER TABLE activity_metrics DROP COLUMN best_200m_s; PRAGMA user_version = 67;")
		_ = stride!(ctx.bin, v67home, ["config", "get", "timezone"])
		check!("migrating a v67 database adds a swim's 400 m and 200 m columns", Str.trim(sql!(v67db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('best_400m_s', 'best_200m_s')) || '/' || (SELECT user_version FROM pragma_user_version);")) == "2/89")?
		_ = sh!("rm -rf '${v67home}'")
		# a database at v71, the version before this step, gains them too: the
		# step adds a column only where it is missing and runs for any database
		# below 72
		v71home = Str.trim(sh!("mktemp -d"))
		v71db = "${v71home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v71home, ["init"])
		_ = sql!(v71db, "ALTER TABLE activity_metrics DROP COLUMN best_400m_s; ALTER TABLE activity_metrics DROP COLUMN best_200m_s; PRAGMA user_version = 71;")
		_ = stride!(ctx.bin, v71home, ["config", "get", "timezone"])
		check!("migrating a v71 database adds a swim's 400 m and 200 m columns", Str.trim(sql!(v71db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('best_400m_s', 'best_200m_s')) || '/' || (SELECT user_version FROM pragma_user_version);")) == "2/89")?
		_ = sh!("rm -rf '${v71home}'")
		# v73 adds each session's working and resting reading to its metrics row:
		# a v72 database gains the eleven columns, empty until analyze rescores
		v72home = Str.trim(sh!("mktemp -d"))
		v72db = "${v72home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v72home, ["init"])
		_ = sql!(v72db, "ALTER TABLE activity_metrics DROP COLUMN work_basis; ALTER TABLE activity_metrics DROP COLUMN work_reason; ALTER TABLE activity_metrics DROP COLUMN work_s; ALTER TABLE activity_metrics DROP COLUMN rest_s; ALTER TABLE activity_metrics DROP COLUMN work_longest_s; ALTER TABLE activity_metrics DROP COLUMN work_speed; ALTER TABLE activity_metrics DROP COLUMN work_watts; ALTER TABLE activity_metrics DROP COLUMN work_hr; ALTER TABLE activity_metrics DROP COLUMN work_spacing_s; ALTER TABLE activity_metrics DROP COLUMN work_err_s; ALTER TABLE activity_metrics DROP COLUMN work_longest_err_s; PRAGMA user_version = 72;")
		_ = stride!(ctx.bin, v72home, ["config", "get", "timezone"])
		check!("migrating a v72 database adds the working and resting columns", Str.trim(sql!(v72db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('work_basis', 'work_reason', 'work_s', 'rest_s', 'work_longest_s', 'work_speed', 'work_watts', 'work_hr', 'work_spacing_s', 'work_err_s', 'work_longest_err_s')) || '/' || (SELECT user_version FROM pragma_user_version);")) == "11/89")?
		_ = sh!("rm -rf '${v72home}'")
		# v74 adds the span each pace best covers and the recording's spacing: a
		# v73 database gains the four columns, empty until analyze rescores, and
		# its pace ladder view, which reads them, is created again with its span
		v73home = Str.trim(sh!("mktemp -d"))
		v73db = "${v73home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v73home, ["init"])
		_ = sql!(v73db, "DROP VIEW activity_pace_ladder; ALTER TABLE activity_metrics DROP COLUMN best_300s_span_s; ALTER TABLE activity_metrics DROP COLUMN best_600s_span_s; ALTER TABLE activity_metrics DROP COLUMN best_20min_span_s; ALTER TABLE activity_metrics DROP COLUMN best_spacing_s; PRAGMA user_version = 73;")
		_ = stride!(ctx.bin, v73home, ["config", "get", "timezone"])
		check!("migrating a v73 database adds the pace bests' spans and the recording's spacing, and the pace ladder reads them", Str.trim(sql!(v73db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('best_300s_span_s', 'best_600s_span_s', 'best_20min_span_s', 'best_spacing_s')) || '/' || (SELECT COUNT(*) FROM pragma_table_info('activity_pace_ladder') WHERE name = 'span_s') || '/' || (SELECT user_version FROM pragma_user_version);")) == "4/1/89")?
		_ = sh!("rm -rf '${v73home}'")
		# v75 adds whether the working and resting reader read a session as a
		# run/walk: a v74 database gains the column, empty until analyze rescores
		v74home = Str.trim(sh!("mktemp -d"))
		v74db = "${v74home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v74home, ["init"])
		_ = sql!(v74db, "ALTER TABLE activity_metrics DROP COLUMN work_run_walk; PRAGMA user_version = 74;")
		_ = stride!(ctx.bin, v74home, ["config", "get", "timezone"])
		check!("migrating a v74 database adds the run/walk column", Str.trim(sql!(v74db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name = 'work_run_walk') || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/89")?
		_ = sh!("rm -rf '${v74home}'")
		# v84 adds the told efforts (ADR 0032), judgment tier, and the two columns
		# a scored row records its thresholds' sources in: a v83 database gains
		# the empty table and the columns, empty until analyze rescores.
		v83home = Str.trim(sh!("mktemp -d"))
		v83db = "${v83home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v83home, ["init"])
		_ = sql!(v83db, "DROP VIEW hr_split_sessions; DROP VIEW activity_intensity; DROP TABLE told_efforts; ALTER TABLE activity_metrics DROP COLUMN ftp_source_used; ALTER TABLE activity_metrics DROP COLUMN pace_source_used; PRAGMA user_version = 83;")
		_ = stride!(ctx.bin, v83home, ["config", "get", "timezone"])
		check!("migrating a v83 database creates the told efforts and the threshold source columns", Str.trim(sql!(v83db, "SELECT (SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'told_efforts') || '/' || (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('ftp_source_used', 'pace_source_used')) || '/' || (SELECT COUNT(*) FROM told_efforts) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/2/0/89")?
		_ = sh!("rm -rf '${v83home}'")
		# v85 adds the sessions the athlete would rather not rate, judgment tier: a
		# v84 database gains the empty table
		v84home = Str.trim(sh!("mktemp -d"))
		v84db = "${v84home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v84home, ["init"])
		_ = sql!(v84db, "DROP TABLE rating_declined; PRAGMA user_version = 84;")
		_ = stride!(ctx.bin, v84home, ["config", "get", "timezone"])
		check!("migrating a v84 database creates the declined ratings", Str.trim(sql!(v84db, "SELECT (SELECT COUNT(*) FROM rating_declined) || '/' || (SELECT user_version FROM pragma_user_version);")) == "0/89")?
		_ = sh!("rm -rf '${v84home}'")
		# v86 adds the 15-minute power best, computed tier, and the 15-minute
		# rung to the power ladder's views: a v85 database gains the column,
		# empty until analyze rescores, and the views name the rung
		v85home = Str.trim(sh!("mktemp -d"))
		v85db = "${v85home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v85home, ["init"])
		_ = sql!(v85db, "DROP VIEW activity_power_ladder; DROP VIEW power_ladder_rungs; ALTER TABLE activity_metrics DROP COLUMN best_900s_w; CREATE VIEW power_ladder_rungs AS SELECT '20min' AS rung, 1200 AS secs; CREATE VIEW activity_power_ladder AS SELECT a.id AS activity_id, '20min' AS rung, 1200 AS secs, m.best_20min_w AS watts FROM activities a JOIN activity_metrics m ON m.activity_id = a.id; PRAGMA user_version = 85;")
		_ = stride!(ctx.bin, v85home, ["config", "get", "timezone"])
		check!("migrating a v85 database adds the 15-minute power best and its rung", Str.trim(sql!(v85db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name = 'best_900s_w') || '/' || (SELECT COUNT(*) FROM power_ladder_rungs WHERE rung = '15min' AND secs = 900) || '/' || (SELECT instr(sql, 'best_900s_w') > 0 FROM sqlite_master WHERE name = 'activity_power_ladder') || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/1/1/89")?
		_ = sh!("rm -rf '${v85home}'")
		# v87 adds a run's race-distance bests, the heart rate over each and
		# whether analyze read the run for them, computed tier, and the view
		# that lists them: a v86 database gains the thirteen columns, empty
		# until analyze rescores, and the view reads them
		v86home = Str.trim(sh!("mktemp -d"))
		v86db = "${v86home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v86home, ["init"])
		_ = sql!(v86db, "DROP VIEW activity_race_bests; ALTER TABLE activity_metrics DROP COLUMN race_1k_s; ALTER TABLE activity_metrics DROP COLUMN race_mile_s; ALTER TABLE activity_metrics DROP COLUMN race_5k_s; ALTER TABLE activity_metrics DROP COLUMN race_10k_s; ALTER TABLE activity_metrics DROP COLUMN race_half_s; ALTER TABLE activity_metrics DROP COLUMN race_marathon_s; ALTER TABLE activity_metrics DROP COLUMN race_1k_z4_s; ALTER TABLE activity_metrics DROP COLUMN race_mile_z4_s; ALTER TABLE activity_metrics DROP COLUMN race_5k_z4_s; ALTER TABLE activity_metrics DROP COLUMN race_10k_z4_s; ALTER TABLE activity_metrics DROP COLUMN race_half_z4_s; ALTER TABLE activity_metrics DROP COLUMN race_marathon_z4_s; ALTER TABLE activity_metrics DROP COLUMN race_read; PRAGMA user_version = 86;")
		_ = stride!(ctx.bin, v86home, ["config", "get", "timezone"])
		check!("migrating a v86 database adds a run's race-distance bests and their view", Str.trim(sql!(v86db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name LIKE 'race_%') || '/' || (SELECT COUNT(*) FROM pragma_table_info('activity_race_bests') WHERE name IN ('distance', 'secs', 'z4_s', 'run_m', 'setting', 'status')) || '/' || (SELECT user_version FROM pragma_user_version);")) == "13/6/89")?
		_ = sh!("rm -rf '${v86home}'")
		# v76 adds the detail mirror that holds the rating given in Strava, the
		# view that reads a session's rating from either source, and the metrics
		# column recording the rating a row was scored from: a v75 database
		# gains all three, owes every activity a detail read, and keeps its
		# stride ratings in the view
		v75home = Str.trim(sh!("mktemp -d"))
		v75db = "${v75home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v75home, ["init"])
		_ = sql!(v75db, "DROP VIEW session_ratings; DROP TABLE activity_details; ALTER TABLE activity_metrics DROP COLUMN spe_used; INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (9871, 'v75 run', 'Run', '2026-07-01T07:00:00Z', 1800); INSERT INTO ratings (activity_id, rpe, rated_at) VALUES (9871, 6, 0); PRAGMA user_version = 75;")
		_ = stride!(ctx.bin, v75home, ["config", "get", "timezone"])
		check!("migrating a v75 database adds the detail mirror, the ratings view and the metrics column", Str.trim(sql!(v75db, "SELECT (SELECT COUNT(*) FROM sqlite_master WHERE name IN ('activity_details', 'session_ratings')) || '/' || (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name = 'spe_used') || '/' || (SELECT COUNT(*) FROM activity_details) || '/' || (SELECT source || ':' || CAST(rpe AS INTEGER) FROM session_ratings WHERE activity_id = 9871) || '/' || (SELECT user_version FROM pragma_user_version);")) == "2/1/0/stride:6/89")?
		_ = sh!("rm -rf '${v75home}'")
		# v77 adds where daily_load's fitness and fatigue start (ADR 0029): a v76
		# database gains the table, empty, and the family view reads it
		v76home = Str.trim(sh!("mktemp -d"))
		v76db = "${v76home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v76home, ["init"])
		_ = sql!(v76db, "DROP VIEW monthly_family_fitness; DROP TABLE load_start; PRAGMA user_version = 76;")
		_ = stride!(ctx.bin, v76home, ["config", "get", "timezone"])
		check!("migrating a v76 database adds the start of fitness and the family view that reads it", Str.trim(sql!(v76db, "SELECT (SELECT COUNT(*) FROM sqlite_master WHERE name = 'load_start') || '/' || (SELECT COUNT(*) FROM sqlite_master WHERE name = 'monthly_family_fitness' AND sql LIKE '%load_start%') || '/' || (SELECT COUNT(*) FROM load_start) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/1/0/89")?
		_ = sh!("rm -rf '${v76home}'")
		# v78 gives every row of the ladder views its setting and every metrics
		# row the other setting's threshold it may be scored from: a v77
		# database reads a treadmill run's best at the treadmill setting once
		# migrated
		v77home = Str.trim(sh!("mktemp -d"))
		v77db = "${v77home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v77home, ["init"])
		_ = sql!(v77db, "DROP VIEW activity_pace_ladder; ALTER TABLE activity_metrics DROP COLUMN pace_cross_used; CREATE VIEW activity_pace_ladder AS SELECT a.id AS activity_id, a.start_local AS start_local, a.sport_type AS sport_type, '20min' AS rung, 1200 AS secs, m.best_20min_speed AS speed FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.best_20min_speed, 0) > 0; INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,trainer) VALUES (9881,'treadmill','Run','2026-05-04T08:00:00Z',1500,4500,1); INSERT INTO activity_metrics (activity_id, best_20min_speed) VALUES (9881, 3.0); PRAGMA user_version = 77;")
		_ = stride!(ctx.bin, v77home, ["config", "get", "timezone"])
		check!("migrating a v77 database keys a treadmill run's pace best by its setting", Str.trim(sql!(v77db, "SELECT (SELECT group_concat(setting) FROM activity_pace_ladder WHERE activity_id = 9881) || '/' || (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name = 'pace_cross_used') || '/' || (SELECT user_version FROM pragma_user_version);")) == "treadmill/1/89")?
		_ = sh!("rm -rf '${v77home}'")
		# A history that opens mid-training: an hour of lifting rated 5 every day
		# for six weeks through today, 50 load a day from its first day. Fitness
		# and fatigue start from the opening's mean, so its first weeks read
		# balanced and level, not as a fatigue debt and a ramp, and the families
		# still sum to the overall fitness. The same hours rising from nothing
		# start from zero, as the athlete did.
		mid_ctx = { ..ctx, home: Str.trim(sh!("mktemp -d")) }
		mid_db = "${mid_ctx.home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, mid_ctx.home, ["init"])
		_ = stride!(ctx.bin, mid_ctx.home, ["config", "set", "hr_z1_max", "125"])
		_ = stride!(ctx.bin, mid_ctx.home, ["config", "set", "hr_z2_max", "145"])
		_ = stride!(ctx.bin, mid_ctx.home, ["config", "set", "hr_z3_max", "158"])
		_ = stride!(ctx.bin, mid_ctx.home, ["config", "set", "hr_z4_max", "168"])
		_ = sql!(mid_db, "WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i < 41) INSERT INTO activities (id, name, sport_type, start_local, moving_time) SELECT 9950 + i, 'lift', 'WeightTraining', date('now', '-' || (41 - i) || ' days') || 'T07:00:00Z', 3600 FROM k; INSERT INTO ratings (activity_id, rpe, rated_at) SELECT id, 5, '2026-01-01' FROM activities;")
		_ = stride!(ctx.bin, mid_ctx.home, ["analyze"])
		mid = strjq!(mid_ctx, ["summary"], "[.data.fitness_start.start, (.data.fitness_start.seed * 10 | round), .data.form_state, (.data.ctl * 10 | round), (.data.ramp_7d * 10 | round), .data.ctl_warming_up, ([.data.family_fitness[].ctl] | add * 10 | round)] | map(tostring) | join(\"/\")")
		check!("a history that opens at a steady 50 a day starts seeded at 50 and reads balanced and level, the family summing to it (${mid})", mid == "seeded/500/balanced/500/0/false/500")?
		mid_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' summary 2>&1"))
		check!("...and the summary says where fitness started", Str.contains(mid_text, "fitness and fatigue start at 50.0, the average of its first four weeks"))?
		# every other surface that shows the seeded numbers labels them: `load`'s
		# rows and screen, `analyze`'s payload and screen, `doctor`'s payload and
		# details
		mid_load = strjq!(mid_ctx, ["load", "7"], "[.data[].fitness_start_code] | unique | join(\",\")")
		mid_load_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' load 50 2>&1"))
		check!("...and load labels every seeded row and names the seed under its table (${mid_load})", mid_load == "seeded" and Str.contains(mid_load_text, "fitness and fatigue start at 50.0, the average of its first four weeks"))?
		mid_an = strjq!(mid_ctx, ["analyze"], "[.data.fitness_start.start, (.data.fitness_start.seed * 10 | round)] | map(tostring) | join(\"/\")")
		mid_an_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' analyze 2>&1"))
		check!("...and analyze carries the seed and says so under its verdict (${mid_an})", mid_an == "seeded/500" and Str.contains(mid_an_text, "fitness and fatigue start at 50.0, the average of its first four weeks"))?
		mid_doc = strjq!(mid_ctx, ["doctor"], "[.data.fitness_start.start, (.data.fitness_start.seed * 10 | round)] | map(tostring) | join(\"/\")")
		mid_doc_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' doctor 2>&1"))
		check!("...and doctor carries the seed and prints where fitness started (${mid_doc})", mid_doc == "seeded/500" and Str.contains(mid_doc_text, "fitness start: at 50.0 on "))?
		# compare, review, events and project show fitness from the seeded weeks
		# too: each carries the start in its payload and names the seed under
		# its screen
		seed_says = |text| Str.contains(text, "fitness and fatigue start at 50.0, the average of its first four weeks")
		mid_start = ".data.fitness_start | [.start, (.seed * 10 | round)] | map(tostring) | join(\"/\")"
		mid_cmp = strjq!(mid_ctx, ["compare", "7d"], mid_start)
		mid_cmp_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' compare 7d 2>&1"))
		check!("...and compare carries the seed and names it under its windows (${mid_cmp})", mid_cmp == "seeded/500" and seed_says(mid_cmp_text))?
		mid_rev = strjq!(mid_ctx, ["review"], mid_start)
		mid_rev_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' review 2>&1"))
		check!("...and review carries the seed and names it under the week (${mid_rev})", mid_rev == "seeded/500" and seed_says(mid_rev_text))?
		_ = stride!(ctx.bin, mid_ctx.home, ["event", "add", ten_days_out!(mid_ctx), "seeded race"])
		mid_ev = strjq!(mid_ctx, ["events"], mid_start)
		mid_ev_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' events 2>&1"))
		check!("...and events carries the seed and names it under the projections (${mid_ev})", mid_ev == "seeded/500" and seed_says(mid_ev_text))?
		mid_proj = strjq!(mid_ctx, ["project", ten_days_out!(mid_ctx)], mid_start)
		mid_proj_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' project ${ten_days_out!(mid_ctx)} 2>&1"))
		check!("...and project carries the seed and names it under the projection (${mid_proj})", mid_proj == "seeded/500" and seed_says(mid_proj_text))?
		_ = sql!(mid_db, "UPDATE activities SET moving_time = 600 + (id - 9950) * 120; DELETE FROM activity_metrics;")
		_ = stride!(ctx.bin, mid_ctx.home, ["analyze"])
		rising = strjq!(mid_ctx, ["summary"], "[.data.fitness_start.start, .data.fitness_start.seed] | map(tostring) | join(\"/\")")
		check!("the same hours rising from nothing start from zero (${rising})", rising == "zero_rising/0" and Str.trim(sql!(mid_db, "SELECT start || '/' || seed FROM load_start;")) == "zero_rising/0.0")?
		rising_text = Str.trim(sh!("HOME='${mid_ctx.home}' '${ctx.bin}' compare 7d 2>&1; HOME='${mid_ctx.home}' '${ctx.bin}' review 2>&1; HOME='${mid_ctx.home}' '${ctx.bin}' events 2>&1"))
		check!("...and compare, review and events name no seed for it", !(Str.contains(rising_text, "the average of its first four weeks")) and Str.contains(rising_text, "fitness"))?
		_ = sh!("rm -rf '${mid_ctx.home}'")
		# v51 adds each session's maximum heart rate to the activity mirror: a v50
		# database gains the column, its rows keep every other field, and NULL there
		# reads as no heart-rate data for the zone proposal until the next sync
		v50home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v50db = "${v50home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v50home, ["init"])
		_ = sql!(v50db, "ALTER TABLE activities DROP COLUMN max_hr; PRAGMA user_version = 50; INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (9861,'ride before max_hr','Ride','2026-05-04T08:00:00Z',3600,140);")
		_ = stride!(ctx.bin, v50home, ["config", "get", "timezone"])
		check!("migrating a v50 database adds the max_hr mirror column, NULL on the rows it had", Str.trim(sql!(v50db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activities') WHERE name = 'max_hr') || '/' || (SELECT COALESCE(max_hr, 'null') || ',' || CAST(avg_hr AS INTEGER) FROM activities WHERE id = 9861) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/null,140/89")?
		_ = sh!("rm -rf '${v50home}'")
		# v54 adds the weather forecast's two mirror tables and the view every surface
		# reads them through; a v53 database gains them, empty, and keeps its config
		v53home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v53db = "${v53home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v53home, ["init"])
		_ = sql!(v53db, "DROP VIEW weather_forecast; DROP TABLE weather_days; DROP TABLE weather_fetch; PRAGMA user_version = 53; INSERT INTO config (key, value) VALUES ('weather_lat', '41.88');")
		_ = stride!(ctx.bin, v53home, ["config", "get", "timezone"])
		check!("migrating a v53 database adds the weather tables and their view, empty, keeping the config", Str.trim(sql!(v53db, "SELECT (SELECT COUNT(*) FROM sqlite_master WHERE name IN ('weather_days', 'weather_fetch', 'weather_forecast')) || '/' || (SELECT COUNT(*) FROM weather_forecast) || '/' || (SELECT value FROM config WHERE key = 'weather_lat') || '/' || (SELECT user_version FROM pragma_user_version);")) == "3/0/41.88/89")?
		_ = sh!("rm -rf '${v53home}'")
		# v55 adds the view the unit system is resolved from; a v54 database gains
		# it, one row carrying the units row it already had and no weight
		v54home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v54db = "${v54home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v54home, ["init"])
		_ = sql!(v54db, "DROP VIEW units_evidence; PRAGMA user_version = 54; INSERT INTO config (key, value) VALUES ('units', 'imperial');")
		_ = stride!(ctx.bin, v54home, ["config", "get", "timezone"])
		check!("migrating a v54 database adds the units view, one row with no weight stored, carrying the config", Str.trim(sql!(v54db, "SELECT COUNT(*) || '/' || MAX(config) || '/' || COALESCE(MAX(w), 'null') || '/' || (SELECT user_version FROM pragma_user_version) FROM units_evidence;")) == "1/imperial/null/89")?
		_ = sh!("rm -rf '${v54home}'")
		# v58 records which power rung a row's NP came from, and fills it for the rows a
		# v57 database already scored from their load model, so progress keeps a power
		# row in its EF trend before the next analyze rescores it; a row scored by HR
		# stays without one
		v57home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v57db = "${v57home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v57home, ["init"])
		_ = sql!(v57db, "ALTER TABLE activity_metrics DROP COLUMN np_source; PRAGMA user_version = 57; INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9871,'power row','Ride','2026-05-04T08:00:00Z',3600),(9872,'hr row','Ride','2026-05-05T08:00:00Z',3600); INSERT INTO activity_metrics (activity_id,tss,load_model,normalized_power) VALUES (9871,80.0,'power_stream',200.0),(9872,60.0,'hr_zones',200.0);")
		_ = stride!(ctx.bin, v57home, ["config", "get", "timezone"])
		check!("migrating a v57 database names the NP source of the rows the power rung scored, and only those", Str.trim(sql!(v57db, "SELECT group_concat(COALESCE(np_source, 'null'), ',') || '/' || (SELECT user_version FROM pragma_user_version) FROM (SELECT np_source FROM activity_metrics WHERE activity_id IN (9871, 9872) ORDER BY activity_id);")) == "power_stream,null/89")?
		_ = sh!("rm -rf '${v57home}'")
		# v63 adds the activity list's indoor flag and workout type to the mirror:
		# a v62 database gains both columns, and the rows it had read them unknown
		# (NULL) until a sync re-lists them, never as an outdoor or untyped session.
		# SQLite refuses to drop a column a view reads, so the fixture drops the
		# views that read the flag first; the migration recreates every view.
		v62home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v62db = "${v62home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v62home, ["init"])
		_ = sql!(v62db, "DROP VIEW hr_split_sessions; DROP VIEW activity_intensity; DROP VIEW activity_power_ladder; DROP VIEW monthly_threshold; DROP VIEW activity_pace_ladder; DROP VIEW activity_race_bests; ALTER TABLE activities DROP COLUMN trainer; ALTER TABLE activities DROP COLUMN workout_type; PRAGMA user_version = 62; INSERT INTO activities (id,name,sport_type,start_local,moving_time,device_watts) VALUES (9881,'ride before the flags','Ride','2026-05-04T08:00:00Z',3600,1);")
		_ = stride!(ctx.bin, v62home, ["config", "get", "timezone"])
		check!("migrating a v62 database adds the trainer and workout_type mirror columns, NULL on the rows it had", Str.trim(sql!(v62db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activities') WHERE name IN ('trainer', 'workout_type')) || '/' || (SELECT COALESCE(trainer, 'null') || ',' || COALESCE(workout_type, 'null') || ',' || device_watts FROM activities WHERE id = 9881) || '/' || (SELECT user_version FROM pragma_user_version);")) == "2/null,null,1/89")?
		_ = sh!("rm -rf '${v62home}'")
		# v64 adds whether a set was written per side to the computed set rows: a
		# v63 database gains the column with its rows unknown (NULL), and the next
		# analyze rebuilds them from the kept text with the flag read
		v63home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v63db = "${v63home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v63home, ["init"])
		_ = sql!(v63db, "ALTER TABLE strength_sets DROP COLUMN per_side; PRAGMA user_version = 63; INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175'); INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9891,'lift before the flag','WeightTraining','2026-05-04T08:00:00Z',2700); INSERT INTO strength_notes (activity_id, description) VALUES (9891, 'Lunge' || char(10) || '3 × 8 reps/side • 20 lbs/side'); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, hold_s, weight_kg, source) VALUES (9891, 0, 'Lunge', 3, 16, 0, 9.0718474, 'peloton');")
		_ = stride!(ctx.bin, v63home, ["config", "get", "timezone"])
		check!("migrating a v63 database adds the per_side column, NULL on the set rows it had", Str.trim(sql!(v63db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('strength_sets') WHERE name = 'per_side') || '/' || (SELECT COALESCE(per_side, 'null') || ',' || reps FROM strength_sets WHERE activity_id = 9891) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/null,16/89")?
		_ = stride!(ctx.bin, v63home, ["analyze"])
		check!("...and the next analyze reads the flag from the kept text, the reps still counting both sides", Str.trim(sql!(v63db, "SELECT group_concat(per_side || ',' || reps, ' ') FROM strength_sets WHERE activity_id = 9891;")) == "1,16")?
		# v66 adds the trainer flag a metrics row was scored from and recreates
		# activity_power_ladder keyed by power population: a database already at
		# v65 runs it, gaining the column, NULL on the rows it had (which the
		# input comparison reads as changed, so the next analyze rescores them
		# under the flag), and the view that names the rows on the water apart.
		# The stand-in view is a v65 one in the respect that matters, not naming
		# that population.
		v65home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v65db = "${v65home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v65home, ["init"])
		_ = sql!(v65db, "DROP VIEW activity_power_ladder; CREATE VIEW activity_power_ladder AS SELECT a.id AS activity_id, a.sport_family AS sport_family FROM activities a; ALTER TABLE activity_metrics DROP COLUMN trainer_used; PRAGMA user_version = 65; INSERT INTO activities (id,name,sport_type,start_local,moving_time,trainer) VALUES (9891,'run before the input','Run','2026-05-04T08:00:00Z',1800,1); INSERT INTO activity_metrics (activity_id,tss,metrics_rev) VALUES (9891,40,1);")
		_ = stride!(ctx.bin, v65home, ["config", "get", "timezone"])
		check!("migrating a v65 database adds trainer_used to the metrics rows, NULL on the rows it had", Str.trim(sql!(v65db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name = 'trainer_used') || '/' || (SELECT COALESCE(trainer_used, 'null') FROM activity_metrics WHERE activity_id = 9891) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/null/89")?
		check!("...and recreates activity_power_ladder keyed by power population", Str.trim(sql!(v65db, "SELECT instr(sql, 'RowingOnWater') > 0 FROM sqlite_master WHERE type = 'view' AND name = 'activity_power_ladder';")) == "1")?
		_ = sh!("rm -rf '${v65home}'")
		# v71 adds the erg ratio and scale columns to the metrics rows, NULL on
		# the rows a v70 database had until analyze rescores them
		v70home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v70db = "${v70home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v70home, ["init"])
		_ = sql!(v70db, "ALTER TABLE activity_metrics DROP COLUMN erg_ratio; ALTER TABLE activity_metrics DROP COLUMN erg_scale; PRAGMA user_version = 70; INSERT INTO activities (id,name,sport_type,start_local,moving_time,trainer) VALUES (9892,'row before the scale','Rowing','2026-05-04T08:00:00Z',1800,1); INSERT INTO activity_metrics (activity_id,tss,metrics_rev) VALUES (9892,40,1);")
		_ = stride!(ctx.bin, v70home, ["config", "get", "timezone"])
		check!("migrating a v70 database adds erg_ratio and erg_scale to the metrics rows, NULL on the rows it had", Str.trim(sql!(v70db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name IN ('erg_ratio', 'erg_scale')) || '/' || (SELECT COALESCE(erg_ratio, 'null') || ',' || COALESCE(erg_scale, 'null') FROM activity_metrics WHERE activity_id = 9892) || '/' || (SELECT user_version FROM pragma_user_version);")) == "2/null,null/89")?
		_ = sh!("rm -rf '${v70home}'")
		_ = sh!("rm -rf '${v63home}'")
		# v65 adds each metrics row's heart-rate load: a v64 database gains the
		# column, NULL on the rows it had until analyze rescores them
		v64home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v64db = "${v64home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v64home, ["init"])
		_ = sql!(v64db, "ALTER TABLE activity_metrics DROP COLUMN hr_load; PRAGMA user_version = 64; INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (9901,'lift before the heart-rate load','WeightTraining','2026-05-04T08:00:00Z',3600,100); INSERT INTO activity_metrics (activity_id, tss, load_model) VALUES (9901, 30, 'hr_avg');")
		_ = stride!(ctx.bin, v64home, ["config", "get", "timezone"])
		check!("migrating a v64 database adds the heart-rate load column, NULL on the rows it had", Str.trim(sql!(v64db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activity_metrics') WHERE name = 'hr_load') || '/' || (SELECT COALESCE(hr_load, 'null') || ',' || load_model FROM activity_metrics WHERE activity_id = 9901) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/null,hr_avg/89")?
		_ = sh!("rm -rf '${v64home}'")
		# v70 makes the sport family a column SQLite generates from sport_type.
		# A v69 database holds it as a plain column two triggers keep; one that
		# has lost both triggers holds blank families, and every activity it
		# holds drops out of every FTP and threshold. Migrating either computes
		# every family, leaves no trigger, and indexes the column again.
		fam_probe = "SELECT (SELECT hidden FROM pragma_table_xinfo('activities') WHERE name = 'sport_family') || '/' || (SELECT group_concat(COALESCE(sport_family, 'null'), ',') FROM (SELECT sport_family FROM activities WHERE id >= 9911 ORDER BY id)) || '/' || (SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND tbl_name = 'activities') || '/' || (SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_activities_family_start') || '/' || (SELECT user_version FROM pragma_user_version);"
		v69_plain = "PRAGMA legacy_alter_table = ON; DROP INDEX idx_activities_family_start; ALTER TABLE activities DROP COLUMN sport_family; ALTER TABLE activities ADD COLUMN sport_family TEXT; CREATE INDEX idx_activities_family_start ON activities(sport_family, start_local); PRAGMA user_version = 69;"
		v69home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v69db = "${v69home}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v69home, ["init"])
		_ = sql!(v69db, "${v69_plain} INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (9911,'trainer ride','VirtualRide',NULL,'2026-05-04T08:00:00Z',3600),(9912,'erg','VirtualRow','','2026-05-05T08:00:00Z',1800);")
		check!("a v69 fixture without its family triggers holds blank families", Str.trim(sql!(v69db, fam_probe)) == "0/null,/0/1/69")?
		_ = stride!(ctx.bin, v69home, ["config", "get", "timezone"])
		check!("migrating a v69 database that lost its family triggers computes every family, keeps no trigger, and indexes the column", Str.trim(sql!(v69db, fam_probe)) == "2/Ride,Rowing/0/1/89")?
		_ = sql!(v69db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9913,'gravel','GravelRide','2026-05-06T08:00:00Z',3600); UPDATE activities SET sport_type = 'TrailRun' WHERE id = 9911;")
		check!("...where an insert and a sport_type edit read their families with no trigger", Str.trim(sql!(v69db, fam_probe)) == "2/Run,Rowing,Ride/0/1/89")?
		_ = sh!("rm -rf '${v69home}'")
		# the same column kept by both triggers, as every v69 database that
		# never lost them holds it: a trigger left behind would fail every
		# insert, since SQLite refuses an UPDATE of a generated column
		v69khome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		v69kdb = "${v69khome}/.stride/db.sqlite"
		_ = stride!(ctx.bin, v69khome, ["init"])
		_ = sql!(v69kdb, "${v69_plain} CREATE TRIGGER activities_family_ai AFTER INSERT ON activities BEGIN UPDATE activities SET sport_family = NEW.sport_type WHERE id = NEW.id; END; CREATE TRIGGER activities_family_au AFTER UPDATE OF sport_type ON activities BEGIN UPDATE activities SET sport_family = NEW.sport_type WHERE id = NEW.id; END; INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9911,'trainer ride','VirtualRide','2026-05-04T08:00:00Z',3600);")
		_ = stride!(ctx.bin, v69khome, ["config", "get", "timezone"])
		_ = sql!(v69kdb, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9912,'erg','VirtualRow','2026-05-05T08:00:00Z',1800);")
		check!("migrating a v69 database whose triggers keep the family drops them, and the next insert reads its family", Str.trim(sql!(v69kdb, fam_probe)) == "2/Ride,Rowing/0/1/89")?
		_ = sh!("rm -rf '${v69khome}'")
		Ok({})
	}

	# ── every released schema migrates to the current one ────────────────
	# tests/fixtures/db/releases.tsv names, for each release, the schema version
	# its database is on and the fixture that release's own binary wrote
	# (tools/release-fixtures.sh: its init, synthetic rows, its own analyze).
	# Each fixture must migrate to the current schema with every judgment-tier
	# row intact, analyze, answer a summary that conforms to its schema, and
	# open again without a change to its schema or its judgment rows.
	b_release_migrations! : Ctx => Try({}, _)
	b_release_migrations! = |ctx| {
		pins = "tests/fixtures/db/releases.tsv"
		# A fixture is made from a release's published binary, so the newest
		# release may still lack one; every release before it must have a row.
		unpinned = Str.trim(sh!("grep -oE '^## \\[[0-9]+\\.[0-9]+\\.[0-9]+\\]' CHANGELOG.md | tr -d '#[] ' | sed 1d | while read -r v; do awk -F'\\t' -v t=\"v$v\" '$1 == t { f = 1 } END { exit !f }' ${pins} || printf '%s ' \"v$v\"; done"))
		check!("every release but the newest has a row in releases.tsv (missing: ${unpinned})", unpinned == "")?
		bad_rows = Str.trim(sh!("grep -v '^#' ${pins} | while IFS=$(printf '\\t') read -r tag v file; do f=tests/fixtures/db/releases/$file; if [ -f \"$f\" ] && [ \"$(tail -1 \"$f\")\" = \"PRAGMA user_version = $v;\" ]; then :; else printf '%s ' \"$tag\"; fi; done"))
		check!("every row names a fixture on the schema version it states (bad: ${bad_rows})", bad_rows == "")?
		files = Str.split_on(Str.trim(sh!("grep -v '^#' ${pins} | cut -f3 | sort -u")), "\n")
		check!("releases.tsv names fixtures to migrate (${Str.join_with(files, " ")})", files != [] and files != [""])?
		# ...and the row comparison can speak: one judgment row changed between two
		# copies of a fixture is reported, by table
		probe = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		first = List.first(files) ?? ""
		_ = sh!("sqlite3 '${probe}/a.sqlite' < 'tests/fixtures/db/releases/${first}' && sqlite3 '${probe}/b.sqlite' < 'tests/fixtures/db/releases/${first}' && sqlite3 '${probe}/b.sqlite' \"UPDATE config SET value = 'UTC' WHERE key = 'timezone';\"")
		changed = Str.trim(sh!("sh tools/judgment-rows.sh '${probe}/a.sqlite' '${probe}/b.sqlite' 2>&1"))
		check!("the row comparison reports a changed judgment row (${changed})", Str.starts_with(changed, "config: missing or changed"))?
		_ = sh!("rm -rf '${probe}'")
		current = Str.trim(sql!(ctx.db, "PRAGMA user_version;"))
		release_migrate_all!(ctx, current, files)
	}

	release_migrate_all! : Ctx, Str, List(Str) => Try({}, _)
	release_migrate_all! = |ctx, current, files|
		match files {
			[] => Ok({})
			[file, .. as rest] => {
				release_migrate_one!(ctx, current, file)?
				release_migrate_all!(ctx, current, rest)
			}
		}

	release_migrate_one! : Ctx, Str, Str => Try({}, _)
	release_migrate_one! = |ctx, current, file| {
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"
		before = "${home}/before.sqlite"
		once = "${home}/once.sqlite"
		fixture = "tests/fixtures/db/releases/${file}"
		loaded = Str.trim(sh!("mkdir -p '${home}/.stride' && sqlite3 '${before}' < '${fixture}' 2>&1 && sqlite3 '${db}' < '${fixture}' 2>&1"))
		check!("${file} loads into SQLite (${loaded})", loaded == "")?
		plan_table = if (Str.trim(sql!(before, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'planned_sessions';")) == "1") "planned_sessions" else "prescriptions"
		seeded = Str.trim(sql!(before, "SELECT (SELECT COUNT(*) FROM ${plan_table}) || '/' || (SELECT COUNT(*) FROM config WHERE key IN ('hr_z1_max', 'hr_z2_max', 'hr_z3_max', 'hr_z4_max', 'timezone', 'strava_access_token', 'strava_refresh_token', 'strava_expires_at', 'strava_client_id', 'strava_client_secret'));"))
		check!("${file} holds its seeded planned sessions and config before it migrates (${seeded})", seeded == "5/10")?
		_ = stride!(ctx.bin, home, ["config", "get", "timezone"])
		check!("${file} migrates to schema ${current}", Str.trim(sql!(db, "PRAGMA user_version;")) == current)?
		lost = Str.trim(sh!("sh tools/judgment-rows.sh '${before}' '${db}' 2>&1"))
		check!("${file} keeps every judgment-tier row (lost: ${lost})", lost == "")?
		_ = sh!("sqlite3 '${db}' \".backup '${once}'\"")
		check!("${file} analyzes once migrated", stride_status!(ctx.bin, home, ["analyze"]) == 0)?
		check!("${file} answers a summary that conforms to its schema", validate_schema!({ ..ctx, home: home, db: db }, "summary", "summary") == "")?
		shape = "SELECT type || ' ' || name || ' ' || COALESCE(sql, '') FROM sqlite_master ORDER BY type, name;"
		_ = stride!(ctx.bin, home, ["config", "get", "timezone"])
		check!("${file} opens again on the same schema version and shape", Str.trim(sql!(db, "PRAGMA user_version;")) == current and sql!(db, shape) == sql!(once, shape))?
		again = Str.trim(sh!("sh tools/judgment-rows.sh '${once}' '${db}' 2>&1"))
		check!("${file} keeps its judgment-tier rows through the second open (lost: ${again})", again == "")?
		_ = sh!("rm -rf '${home}'")
		Ok({})
	}
}
