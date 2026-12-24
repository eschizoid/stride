-- A database made by stride v0.1.0 (schema 4) with tools/release-fixtures.sh: its own
-- init, the synthetic rows that script writes, then its own analyze (exit 0).
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE activities (
  id              INTEGER PRIMARY KEY,
  name            TEXT,
  sport_type      TEXT,
  start_local     TEXT,
  moving_time     INTEGER,
  distance        REAL,
  elevation       REAL,
  relative_effort REAL,
  avg_watts       REAL,
  avg_hr          REAL
, weighted_avg_watts REAL);
INSERT INTO activities VALUES(1001,'Fixture ride','Ride','2026-06-01T07:00:00Z',3600,30000.0,150.0,NULL,200.0,140.0,NULL);
INSERT INTO activities VALUES(1002,'Fixture run','Run','2026-06-03T07:00:00Z',2700,7500.0,40.0,NULL,NULL,150.0,NULL);
INSERT INTO activities VALUES(1003,'Fixture lift','WeightTraining','2026-06-05T18:00:00Z',2400,0.0,0.0,NULL,NULL,NULL,NULL);
INSERT INTO activities VALUES(1004,'Fixture long ride','Ride','2026-06-07T07:00:00Z',5400,45000.0,300.0,NULL,180.0,135.0,NULL);
CREATE TABLE activity_metrics (
  activity_id      INTEGER PRIMARY KEY REFERENCES activities(id),
  tss              REAL,
  normalized_power REAL,
  intensity_factor REAL,
  z1_s INTEGER, z2_s INTEGER, z3_s INTEGER, z4_s INTEGER, z5_s INTEGER,
  computed_at      TEXT  -- provenance only; written, never read back
, best_20min_w REAL, ftp_used REAL, zones_used TEXT, metrics_rev INTEGER);
CREATE TABLE daily_load (
  day  TEXT PRIMARY KEY,
  tss  REAL,
  ctl  REAL,
  atl  REAL,
  tsb  REAL
);
CREATE TABLE prescriptions (
  id                    INTEGER PRIMARY KEY,
  created_at            TEXT,
  target_date           TEXT,
  session_type          TEXT,
  detail                TEXT,
  rationale             TEXT,
  completed_activity_id INTEGER
, status TEXT, skipped_reason TEXT);
INSERT INTO prescriptions VALUES(1,'2026-06-01T00:00:00Z','2026-06-10','threshold','Ride 3x12 min','build',NULL,'open',NULL);
INSERT INTO prescriptions VALUES(2,'2026-06-01T00:00:00Z','2026-06-07','endurance','Ride 90 min','base',1004,'done',NULL);
INSERT INTO prescriptions VALUES(3,'2026-06-01T00:00:00Z','2026-06-06','rest','Rest day','recover',NULL,'done',NULL);
INSERT INTO prescriptions VALUES(4,'2026-06-01T00:00:00Z','2026-06-04','threshold','Ride 2x20 min','build',NULL,'skipped','travel');
INSERT INTO prescriptions VALUES(5,'2026-06-01T00:00:00Z','2026-06-03','vo2max','Ride 5x4 min','top end',NULL,'skipped','ran instead');
CREATE TABLE config (
  key   TEXT PRIMARY KEY,
  value TEXT
);
INSERT INTO config VALUES('hr_z1_max','130');
INSERT INTO config VALUES('hr_z2_max','145');
INSERT INTO config VALUES('hr_z3_max','160');
INSERT INTO config VALUES('hr_z4_max','172');
INSERT INTO config VALUES('timezone','America/Chicago');
INSERT INTO config VALUES('strava_access_token','fixture-access-token');
INSERT INTO config VALUES('strava_refresh_token','fixture-refresh-token');
INSERT INTO config VALUES('strava_expires_at','1767225600');
INSERT INTO config VALUES('strava_client_id','12345');
INSERT INTO config VALUES('strava_client_secret','fixture-client-secret');
CREATE TABLE streams (
  activity_id INTEGER PRIMARY KEY REFERENCES activities(id),
  raw_json    TEXT
);
CREATE INDEX idx_activities_start ON activities(start_local);
COMMIT;
PRAGMA user_version = 4;
