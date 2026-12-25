# The recordings a spec names by step that the generic steps of
# tests/E2eAthleteSql.roc cannot state: a whole programme of sessions, or a
# device's way of recording them, each written once here as the SQL that
# builds it into the fixture's tables (E2eAthleteSql's `sess`, `streams_fx`,
# `laps_fx`, `list_patch_fx` and the rates), with the source of each
# assumption beside it. Every function is pure and returns SQL text.

import E2eAthleteSql exposing [hard_of, kind_of, secs_of]

E2eAthleteRecordings :: [].{
	# Two signals on one session. A rider and runner, twenty-six weeks, a ride
	# and a run every three days each, trained as every trained shape is
	# (kind_of's mixed): the rides carry power and the runs a 1 Hz distance,
	# and every one a chest strap's heart rate that trails the effort
	# (streams' hrlag). Every third session is rated besides. Strava lists a
	# session's relative effort as `suffer_score`, which stride stores from the
	# listing; its formula is unpublished, so each session's is Edwards'
	# summated heart-rate zone score (minutes in each zone times the zone's
	# number; Edwards 1993, The Heart Rate Monitor Book) at the zones every
	# shape sets, halved: an assumption a real listing confirms or corrects.
	relative_effort : Str
	relative_effort =
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT id, json_object('suffer_score', ROUND(((secs - l) * 2 + l * CASE kind WHEN 'hard' THEN 5 ELSE 3 END) / 120.0)) FROM sess_x WHERE hr = 1;

	# The ramp. Two cyclists ride with power and heart rate through the same
	# year at two sizes, so a week's ramp is read at a low fitness and at a
	# high one. In weeks counted back from the current one (0), each rides her
	# usual week from week 48 to 41, takes twelve weeks off (40 to 29), rides
	# her usual week again for seventeen (28 to 12), adds a second ride to each
	# riding day of one week (11, the spike), rides her usual week for three,
	# builds for four (7 to 4) with a second ride on each riding day, longer
	# each week, and rides her usual week again to the current one. A usual
	# ride trains as every trained shape does (kind_of's mixed); a second ride
	# is easy throughout.
	#   ramp-low   four rides a week (Tuesday, Thursday, Saturday and Sunday)
	#              of 45 minutes, against a threshold of 180 W; second rides of
	#              45 minutes in the spike and of 60 to 75 in the build
	#   ramp-high  six rides a week (all but Monday) of 90 minutes, against
	#              300 W; second rides of 120 minutes in the spike and of 100
	#              to 150 in the build
	# Weeks are counted from Monday, as stride's are.
	# `weekdays` are SQLite's day numbers, 0 for Sunday; the second rides
	# last `spike` seconds in the spike week and `build` (weeks 7 to 4) in the
	# build.
	ramp : { weekdays : Str, secs : Str, p : Str, spike : Str, b7 : Str, b6 : Str, b5 : Str, b4 : Str } -> Str
	ramp = |r| {
		kind = kind_of("mixed", "1000 + d")
		hard = hard_of("mixed", "1000 + d")
		days = "dow IN (${r.weekdays})"
		\\CREATE TABLE ramp_days AS
		\\WITH RECURSIVE k(d) AS (SELECT 0 UNION ALL SELECT d + 1 FROM k WHERE d < 48 * 7 + 6)
		\\SELECT d, date('now', '-' || d || ' days') AS day,
		\\       CAST(ROUND((julianday(date('now', '-6 days', 'weekday 1')) - julianday(date('now', '-' || d || ' days', '-6 days', 'weekday 1'))) / 7) AS INTEGER) AS w,
		\\       CAST(strftime('%w', 'now', '-' || d || ' days') AS INTEGER) AS dow
		\\FROM k;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
		\\SELECT 1000 + d, 'Ride', day, ${r.secs}, 8.0, 1, ${r.p}, NULL, ${kind}, ${hard}
		\\FROM ramp_days WHERE ${days} AND w <= 48 AND w NOT BETWEEN 29 AND 40;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
		\\SELECT 2000 + d, 'Ride', day, CASE w WHEN 11 THEN ${r.spike} WHEN 7 THEN ${r.b7} WHEN 6 THEN ${r.b6} WHEN 5 THEN ${r.b5} ELSE ${r.b4} END, 8.0, 1, ${r.p}, NULL, 'easy', 0
		\\FROM ramp_days WHERE ${days} AND w IN (11, 7, 6, 5, 4);
	}

	# The sports no load rung was checked on, beside a weekly ride with power
	# and heart rate, for twenty-six weeks: walks every three days and hikes of
	# three to four and a half hours every other week, both on a phone's GPS
	# with no strap (gps_streams); a sail of three hours every other week, its
	# distance a phone's GPS's too; a soccer match every week and a yoga class
	# every week, each with a chest strap and no distance; a lifting session
	# every week with neither a strap nor a rating nor a log; and four
	# consecutive ski days of five hours, with a strap, five weeks back.
	# Strava's API reference lists Walk, Hike, Sail, Soccer, Yoga,
	# WeightTraining and AlpineSki among its sport types. A ski day's distance
	# counts the lifts: twenty-minute cycles of twelve minutes riding a lift at
	# 3.5 m/s, its heart rate 95 bpm, and eight skiing down at 9 m/s, at 140. A
	# match warms up from 100 to 150 bpm over ten minutes, then holds 150 with
	# a 40-second sprint at 172 every four minutes; a class holds 82 bpm, and
	# 96 through a four-minute flow every ten. Each heart rate carries up to 3
	# bpm of noise. The levels are assumptions a real recording confirms or
	# corrects.
	odd_hr : Str
	odd_hr =
		\\CREATE TABLE odd_hr AS
		\\WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 18000),
		\\x AS (SELECT x.id, x.sport, s.t, ((((x.id * 7919 + s.t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS noise
		\\      FROM sess x JOIN s ON s.t < x.secs WHERE x.sport IN ('AlpineSki', 'Soccer', 'Yoga'))
		\\SELECT id, sport, t,
		\\       CASE sport WHEN 'AlpineSki' THEN CASE WHEN t % 1200 < 720 THEN 95 ELSE 140 END
		\\                  WHEN 'Soccer' THEN CASE WHEN t < 600 THEN CAST(100 + 50.0 * t / 600 AS INTEGER) WHEN t % 240 < 40 THEN 172 ELSE 150 END
		\\                  ELSE CASE WHEN t % 600 >= 120 AND t % 600 < 360 THEN 96 ELSE 82 END END + noise AS hr,
		\\       CASE WHEN sport = 'AlpineSki' THEN (t / 1200) * 6840.0 + CASE WHEN t % 1200 < 720 THEN (t % 1200) * 3.5 ELSE 2520 + (t % 1200 - 720) * 9.0 END END AS d
		\\FROM x;
		\\CREATE INDEX odd_hr_by_id ON odd_hr (id, t);
		\\INSERT OR REPLACE INTO streams_fx (id, body)
		\\SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'heartrate', json_object('data', json_group_array(hr)),
		\\                                 'moving', json_object('data', json_group_array(json('true'))))
		\\              FROM (SELECT t, hr FROM odd_hr o WHERE o.id = x.id ORDER BY t))
		\\FROM sess x WHERE x.sport IN ('AlpineSki', 'Soccer', 'Yoga');
		\\UPDATE streams_fx SET body = json_set(body, '$.distance', json_object('data', json((SELECT json_group_array(ROUND(d, 1)) FROM (SELECT d FROM odd_hr o WHERE o.id = streams_fx.id ORDER BY t)))))
		\\WHERE id IN (SELECT id FROM sess WHERE sport = 'AlpineSki');
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT id, json_object('average_heartrate', ROUND(AVG(hr), 1), 'max_heartrate', MAX(hr) + 0.0) FROM odd_hr GROUP BY id;
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.distance', (SELECT ROUND(MAX(d), 1) FROM odd_hr o WHERE o.id = list_patch_fx.id))
		\\WHERE id IN (SELECT id FROM sess WHERE sport = 'AlpineSki');

	# Sessions on given weekdays, one a day, for `weeks` weeks back from
	# today, ids counting up from `id0` from the oldest; `weekdays` are
	# SQLite's day numbers, 0 for Sunday, and every session lasts `secs` and
	# moves its heart rate by `hro`.
	weekly : { id0 : Str, sport : Str, weeks : Str, weekdays : Str, secs : Str, hr : Str, mode : Str, hro : Str } -> Str
	weekly = |w| {
		kind = kind_of(w.mode, "id")
		hard = hard_of(w.mode, "id")
		"WITH RECURSIVE k(d) AS (SELECT 0 UNION ALL SELECT d + 1 FROM k WHERE d < ${w.weeks} * 7 - 1),\nx AS (SELECT d, date('now', '-' || d || ' days') AS day FROM k WHERE CAST(strftime('%w', 'now', '-' || d || ' days') AS INTEGER) IN (${w.weekdays})),\ny AS (SELECT ${w.id0} + row_number() OVER (ORDER BY d) - 1 AS id, day FROM x)\nINSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, hro)\nSELECT id, '${w.sport}', day, ${w.secs}, NULL, ${w.hr}, NULL, NULL, ${kind}, ${hard}, ${w.hro} FROM y;"
	}

	# the break: six whole calendar months with no session, ending three
	# months back; rides with power and timed runs alternate every four days
	# on either side of it
	# The break runs from the start of the month `from_months` back to the
	# start of the month `to_months` back. A side after it starts on its last
	# day and runs to today; a side before it ends `step` days before its
	# first and holds `n` sessions. Rides and runs alternate, a ride at the
	# threshold power `p` (SQL over `i`, 0 the session nearest the break) and
	# a run at 3.4 m/s, trained as `kind_of`'s mixed counts the pairs.
	around_break : { id0 : Str, after : Bool, n : Str, step : Str, p : Str, from_months : Str, to_months : Str } -> Str
	around_break = |b| {
		gap_end = "date('now', 'start of month', '-${b.to_months} months')"
		gap_start = "date('now', 'start of month', '-${b.from_months} months')"
		kexpr = if (b.after) "date(${gap_end}, '+' || ((i + 1) * ${b.step}) || ' days') <= date('now')" else "i < ${b.n}"
		dayexpr = if (b.after) "date(${gap_end}, '+' || (i * ${b.step}) || ' days')" else "date(${gap_start}, '-' || ((i + 1) * ${b.step}) || ' days')"
		kind = kind_of("mixed", "i / 2")
		hard = hard_of("mixed", "i / 2")
		secs = secs_of
		"WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE ${kexpr}),\nx AS (SELECT i, ${b.id0} + i AS id FROM k)\nINSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)\nSELECT id, CASE WHEN i % 2 = 0 THEN 'Ride' ELSE 'Run' END, ${dayexpr}, ${secs}, CASE WHEN i % 2 = 0 THEN 8.0 END, 0,\n       CASE WHEN i % 2 = 0 THEN ${b.p} END, CASE WHEN i % 2 = 1 THEN 3.4 END, ${kind}, ${hard} FROM x;"
	}

	# Its swims are steady and continuous, as a swimmer swims who never
	# stops at the wall and never swims hard: no laps, no rest, a 1 Hz
	# distance stream at the shape's easy pace throughout. Their pace drifts
	# as a distance swim's does: Lipinska, Allen and Hopkins model 1500 m lap
	# times with a quadratic term in lap number, the first, second,
	# penultimate and last laps faster than the rest, and a lap-time
	# variability of their own (doi.org/10.1123/ijspp.2015-0117). The sizes
	# here are assumptions a real swim confirms or corrects: the start and
	# the finish 4% faster than the middle along a parabola over the swim,
	# and each 50 m within 1.5% either side of that. Every other swim carries
	# a heart rate, held at the swimmer shape's easy swimming level (118 to
	# 122 bpm, under the athlete's land easy level of 128, for the reasons
	# that shape's heart-rate paragraph cites) with up to 6 bpm of noise, in
	# zone 1 to 2 throughout; the rest carry none.
	steady_swims : Str
	steady_swims =
		\\CREATE TABLE rich_swim AS
		\\WITH RECURSIVE g(id, t, d, secs, v) AS (
		\\  SELECT id, 0, 0.0, secs, v FROM sess_x WHERE sport = 'Swim'
		\\  UNION ALL
		\\  SELECT id, t + 1,
		\\         d + 0.68 * v
		\\           * (1.0 + 0.04 * (2.0 * t / secs - 1.0) * (2.0 * t / secs - 1.0))
		\\           * (0.985 + (((((id * 7919 + CAST(d / 50 AS INTEGER) * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 31) / 1000.0),
		\\         secs, v
		\\  FROM g WHERE t + 1 < secs)
		\\SELECT id, t, d, 120 + ((((id * 7919 + t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 - 6 AS hr FROM g;
		\\INSERT OR REPLACE INTO streams_fx (id, body)
		\\SELECT id, json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(ROUND(d, 1))),
		\\                       'moving', json_object('data', json_group_array(json('true'))))
		\\FROM (SELECT id, t, d FROM rich_swim ORDER BY id, t) GROUP BY id;
		\\UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', json((SELECT json_group_array(hr) FROM (SELECT hr FROM rich_swim r WHERE r.id = streams_fx.id ORDER BY t)))))
		\\WHERE id IN (SELECT id FROM sess WHERE sport = 'Swim' AND id % 2 = 0);
		\\INSERT OR REPLACE INTO list_patch_fx (id, patch) SELECT id, json_object('distance', ROUND(MAX(d), 1)) FROM rich_swim GROUP BY id;
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate', (SELECT ROUND(AVG(hr), 1) FROM rich_swim r WHERE r.id = list_patch_fx.id), '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM rich_swim r WHERE r.id = list_patch_fx.id))
		\\WHERE id IN (SELECT id FROM sess WHERE sport = 'Swim' AND id % 2 = 0);

	# An athlete five months into training who never trains hard: three or four
	# sessions a week, every one easy, her heart rate in zones 1 to 3 and never
	# above the zone 3 ceiling her zones set (beginner_check holds both).
	#
	# Zones. She sets them as `stride setup max_hr=` sets them from a maximum,
	# and her maximum is Tanaka's age formula, 208 - 0.7 x age (Tanaka,
	# Monahan and Seals 2001, J Am Coll Cardiol 37(1):153,
	# doi.org/10.1016/S0735-1097(00)01054-8), at 40, so 180 bpm; her age is
	# set too, so stride reads her zones as an age formula's.
	#
	# Weeks. Twenty-one, the newest the current one; each holds two runs, an
	# indoor ride and, in three weeks of four, a lifting session or, in every
	# third week, a row on the gym's erg. Ids are 1000 + 2w + j for the runs,
	# 2000 + w for the rides, 3000 + w for the rows and 4000 + w for the lifts.
	#
	# Runs. Couch to 5K, the NHS's beginner programme, starts with a brisk
	# 5-minute walk and then 60 s of running and 90 s of walking for 20
	# minutes, and ends with a 30-minute run, each session ending with a
	# 5-minute walk (nhs.uk/live-well/exercise/running-and-aerobic-exercises/
	# get-running-with-couch-to-5k). She follows it from that start to that end
	# at her own pace, over the twenty-one weeks in `c25k`'s stages, the
	# second run of a week one repeat (or five minutes) longer. She runs at 2.30
	# m/s, 0.01 m/s faster each week, and walks at 1.45 m/s; her heart rate
	# runs at 145 bpm, 0.15 a week lower, drifting up 3 bpm over the first 30
	# minutes, and walks at 122, taking 40 s to move between the two, with up
	# to 2 bpm of noise on each sample. Strava lists each as Run, outdoors.
	#
	# Recording. She records runs, rows and lifts on a Garmin watch set to
	# Smart recording, which "records key points where you change direction,
	# pace, or heart rate", where Every Second "records points every second"
	# (Garmin, Forerunner 230 owner's manual, System Settings, Data Recording
	# Settings, www8.garmin.com/manuals/webhelp/forerunner230/EN-US). Strava's
	# streams hold the samples the device recorded, so a sample comes 8 to 20
	# s after the last on a steady stretch, 1 to 4 s after it one time in six
	# (a turn, a change of pace), and 1 s after every change between running
	# and walking: a spacing assumed from the manual's rule, which a real
	# Smart-mode response confirms or corrects. A run's samples carry time,
	# distance, heart rate, cadence (80
	# running and 56 walking, steps per foot), positions round a 1,200 m loop
	# with up to 3 m of noise, the moving flag (true throughout) and a flat
	# grade. A row is listed as Rowing on a machine with a distance and
	# streams heart rate alone, at 132 bpm: the manual's topics name a run, a
	# ride and training indoors and no rowing profile or stroke rate, so a row
	# on the watch holds no stroke and no distance, an assumption a real row
	# recorded on such a watch confirms or corrects; a lift streams heart rate alone,
	# 100 bpm between sets and 118 in a 45-second set every three minutes.
	#
	# Rides. On a smart bike whose own app posts each ride with one sample a
	# second: Strava lists it as Ride with trainer true and device_watts true,
	# its distance the app's virtual 7 m/s. She rides at 60% of a threshold
	# that rises from 140 W by 1 W a week, with up to 8 W of noise, her heart
	# rate rising from 95 to 124 bpm over 5 minutes and drifting 6 bpm an hour,
	# so her watts at the same heart rate climb with the weeks.
	#
	# Ratings. Every lift but one week in four is rated 4, or 5 in odd weeks,
	# and two rows are rated 4; each lift logs four exercises, the dumbbells
	# heavier as the weeks go.
	#
	# Names. Every session of a kind carries one name, as an athlete's do who
	# never renames them: the watch's runs "Philadelphia Running", rows "Indoor
	# Rowing" and lifts "Strength", and the bike's rides "Morning Ride". Her
	# last two runs she named herself, one with an emoji after its words and
	# one in emoji alone, since athletes do both on Strava. The
	# names are assumptions in the shape Garmin Connect and Strava give
	# untitled activities, which a real export confirms or corrects.
	couch_to_5k : Str
	couch_to_5k =
		\\CREATE TABLE bw (w INTEGER PRIMARY KEY);
		\\WITH RECURSIVE k(w) AS (SELECT 0 UNION ALL SELECT w + 1 FROM k WHERE w < 20) INSERT INTO bw SELECT w FROM k;
		\\CREATE TABLE c25k (w0 INTEGER, r INTEGER, wk INTEGER, n INTEGER);
		\\INSERT INTO c25k VALUES (0, 60, 90, 8), (2, 90, 120, 6), (4, 180, 90, 5), (6, 300, 120, 4), (8, 480, 120, 3), (10, 600, 90, 2), (12, 1200, 0, 1), (14, 1500, 0, 1), (17, 1800, 0, 1);
		\\-- one row per run: its seconds of running (r) and walking (wk) in each of
		\\-- its n repeats, its two speeds and its running heart rate
		\\CREATE TABLE brun (id INTEGER PRIMARY KEY, w INTEGER, r INTEGER, wk INTEGER, n INTEGER, rv REAL, wv REAL, run_hr REAL);
		\\INSERT INTO brun
		\\SELECT 1000 + 2 * bw.w + jj.j, bw.w, c.r + CASE WHEN c.wk = 0 AND jj.j = 1 THEN 300 ELSE 0 END, c.wk, c.n + CASE WHEN c.wk > 0 AND jj.j = 1 THEN 1 ELSE 0 END,
		\\       2.30 + 0.01 * bw.w, 1.45, 145 - 0.15 * bw.w
		\\FROM bw, (SELECT 0 AS j UNION ALL SELECT 1) jj, c25k c
		\\WHERE c.w0 = (SELECT MAX(w0) FROM c25k WHERE w0 <= bw.w);
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
		\\SELECT id, 'Run', date('now', '-' || ((20 - w) * 7 + CASE (id - 1000) % 2 WHEN 0 THEN 6 ELSE 2 END) || ' days'), 600 + n * (r + wk), NULL, 0, NULL, NULL, 'easy', 0, 0 FROM brun;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
		\\SELECT 2000 + w, 'Ride', date('now', '-' || ((20 - w) * 7 + 4) || ' days'), 1800 + (w % 3) * 900, 7.0, 0, 140 + w, NULL, 'easy', 0, 1 FROM bw;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
		\\SELECT CASE WHEN w % 3 = 0 THEN 3000 ELSE 4000 END + w, CASE WHEN w % 3 = 0 THEN 'Rowing' ELSE 'WeightTraining' END,
		\\       date('now', '-' || ((20 - w) * 7 + 1) || ' days'),
		\\       CASE WHEN w % 3 = 0 THEN 1200 + (w % 2) * 600 ELSE 2400 + (w % 2) * 600 END,
		\\       CASE WHEN w % 3 = 0 THEN 2.5 END, 0, NULL, NULL, 'easy', 0
		\\FROM bw WHERE w % 4 <> 3;
		\\
		\\-- the Garmin's samples: a run's land 1 s after each change between running
		\\-- and walking, and every session's come 8 to 20 s apart, or 1 to 4 s one
		\\-- time in six
		\\CREATE TABLE bt (id INTEGER, i INTEGER, t INTEGER, PRIMARY KEY (id, i));
		\\WITH RECURSIVE g(id, i, t, secs, r, c, me) AS (
		\\  SELECT s.id, 0, 0, s.secs, COALESCE(b.r, 0), COALESCE(b.r + b.wk, 1), CASE WHEN b.id IS NULL THEN 0 ELSE 300 + b.n * (b.r + b.wk) END
		\\  FROM sess s LEFT JOIN brun b ON b.id = s.id WHERE s.sport IN ('Run', 'Rowing', 'WeightTraining')
		\\  UNION ALL
		\\  SELECT id, i + 1,
		\\         MIN(t + CASE WHEN ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 12) % 6 = 0
		\\                      THEN 1 + ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 4
		\\                      ELSE 8 + ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 END,
		\\             CASE WHEN me = 0 OR t >= me THEN secs WHEN t < 300 THEN 301
		\\                  ELSE t - (t - 300) % c + CASE WHEN (t - 300) % c < r THEN r ELSE c END + 1 END,
		\\             secs),
		\\         secs, r, c, me
		\\  FROM g WHERE t < secs)
		\\INSERT INTO bt (id, i, t) SELECT id, i, t FROM g;
		\\
		\\-- each sample's heart rate, and a run's distance, cadence and position
		\\CREATE TABLE bsmp AS
		\\WITH x AS (SELECT p.id, p.i, p.t, s.sport, b.r, b.wk, b.n, b.rv, b.wv, b.run_hr, b.r + b.wk AS c, 300 + b.n * (b.r + b.wk) AS me,
		\\                  ((((p.id * 7919 + p.t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) AS h
		\\           FROM bt p JOIN sess s ON s.id = p.id LEFT JOIN brun b ON b.id = p.id),
		\\y AS (SELECT *, (t - 300) / c AS k, (t - 300) % c AS ph,
		\\             CASE WHEN r IS NULL THEN sport WHEN t < 300 THEN 'warm' WHEN t >= me THEN 'cool' WHEN (t - 300) % c < r THEN 'run' ELSE 'walk' END AS seg FROM x),
		\\z AS (SELECT *, CASE seg WHEN 'cool' THEN me WHEN 'run' THEN 300 + k * c WHEN 'walk' THEN 300 + k * c + r ELSE 0 END AS s0,
		\\             CASE seg WHEN 'cool' THEN n * r WHEN 'run' THEN k * r + ph WHEN 'walk' THEN (k + 1) * r ELSE 0 END AS run_s,
		\\             run_hr + 3.0 * MIN(t / 1800.0, 1.0) AS rh FROM y),
		\\v AS (SELECT id, i, t, seg,
		\\             CAST(ROUND(CASE seg
		\\               WHEN 'run' THEN 122 + (rh - 122) * MIN((t - s0) / 40.0, 1.0)
		\\               WHEN 'warm' THEN 92 + 30 * MIN(t / 60.0, 1.0)
		\\               WHEN 'walk' THEN rh + (122 - rh) * MIN((t - s0) / 40.0, 1.0)
		\\               WHEN 'cool' THEN rh + (122 - rh) * MIN((t - s0) / 40.0, 1.0)
		\\               WHEN 'Rowing' THEN 92 + 40 * MIN(t / 120.0, 1.0)
		\\               ELSE CASE WHEN t % 180 < 45 THEN 118 ELSE 100 END END) AS INTEGER) + h % 5 - 2 AS hr,
		\\             CASE WHEN r IS NULL THEN NULL ELSE ROUND(rv * run_s + wv * (t - run_s), 1) END AS d
		\\      FROM z)
		\\SELECT v.*, v.d - 1200 * CAST(v.d / 1200 AS INTEGER) AS lap_m,
		\\       ((((id * 313 + t * 2731 + 5) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS jx,
		\\       ((((id * 571 + t * 1453 + 3) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS jy
		\\FROM v;
		\\
		\\INSERT INTO streams_fx (id, body)
		\\SELECT b.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(d)),
		\\                                 'heartrate', json_object('data', json_group_array(hr)),
		\\                                 'cadence', json_object('data', json_group_array(CASE seg WHEN 'run' THEN 80 ELSE 56 END)),
		\\                                 'latlng', json_object('data', json_group_array(json_array(
		\\                                    ROUND(39.97 + (CASE WHEN lap_m < 400 THEN 0 WHEN lap_m < 600 THEN lap_m - 400 WHEN lap_m < 1000 THEN 200 ELSE 1200 - lap_m END + jy) / 111320.0, 6),
		\\                                    ROUND(-75.19 + (CASE WHEN lap_m < 400 THEN lap_m WHEN lap_m < 600 THEN 400 WHEN lap_m < 1000 THEN 1000 - lap_m ELSE 0 END + jx) / 85200.0, 6)))),
		\\                                 'moving', json_object('data', json_group_array(json('true'))),
		\\                                 'grade_smooth', json_object('data', json_group_array(0.0)))
		\\              FROM (SELECT * FROM bsmp s WHERE s.id = b.id ORDER BY i))
		\\FROM brun b;
		\\INSERT INTO streams_fx (id, body)
		\\SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'heartrate', json_object('data', json_group_array(hr)),
		\\                                 'moving', json_object('data', json_group_array(json('true'))))
		\\              FROM (SELECT * FROM bsmp s WHERE s.id = x.id ORDER BY i))
		\\FROM sess x WHERE x.sport IN ('Rowing', 'WeightTraining');
		\\
		\\-- the rides, one sample a second
		\\CREATE TABLE bride AS
		\\WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 3600)
		\\SELECT x.id, s.t,
		\\       CAST(ROUND(x.p * 0.6) AS INTEGER) + (((((s.t * s.t) % 65521 * 7919 + x.id * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 17 - 8 AS watts,
		\\       CAST(ROUND(95 + (29 + 6.0 * s.t / 3600) * MIN(s.t / 300.0, 1.0)) AS INTEGER) + ((((x.id * 313 + s.t * 2731 + 5) * 2654435761) % 4294967296) >> 20) % 5 - 2 AS hr,
		\\       84 + ((((x.id * 571 + s.t * 1453 + 3) * 2654435761) % 4294967296) >> 20) % 5 AS cad
		\\FROM sess x JOIN s ON s.t < x.secs WHERE x.sport = 'Ride';
		\\INSERT INTO streams_fx (id, body)
		\\SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'watts', json_object('data', json_group_array(watts)),
		\\                                 'heartrate', json_object('data', json_group_array(hr)), 'cadence', json_object('data', json_group_array(cad)),
		\\                                 'distance', json_object('data', json_group_array(ROUND(7.0 * t, 1))),
		\\                                 'moving', json_object('data', json_group_array(json('true'))))
		\\              FROM (SELECT * FROM bride r WHERE r.id = x.id ORDER BY t))
		\\FROM sess x WHERE x.sport = 'Ride';
		\\
		\\-- the listing's distance, watts and heart rate, which the samples fix; a
		\\-- device's average heart rate is over time, so each sample holds until the
		\\-- next
		\\CREATE TABLE bhr AS
		\\SELECT id, hr, COALESCE(LEAD(t) OVER (PARTITION BY id ORDER BY t), t + 1) - t AS dt FROM bsmp
		\\UNION ALL
		\\SELECT id, hr, 1 FROM bride;
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT id, json_object('average_heartrate', ROUND(SUM(hr * dt) * 1.0 / SUM(dt), 1), 'max_heartrate', MAX(hr) + 0.0) FROM bhr GROUP BY id;
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.distance', (SELECT d FROM bsmp s WHERE s.id = list_patch_fx.id ORDER BY i DESC LIMIT 1))
		\\WHERE id IN (SELECT id FROM brun);
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.average_watts', (SELECT ROUND(AVG(watts), 1) FROM bride r WHERE r.id = list_patch_fx.id),
		\\                                         '$.weighted_average_watts', (SELECT ROUND(AVG(watts) * 1.02, 1) FROM bride r WHERE r.id = list_patch_fx.id))
		\\WHERE id IN (SELECT id FROM sess WHERE sport = 'Ride');
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.name', (SELECT CASE sport WHEN 'Run' THEN 'Philadelphia Running' WHEN 'Ride' THEN 'Morning Ride' WHEN 'Rowing' THEN 'Indoor Rowing' ELSE 'Strength' END FROM sess WHERE sess.id = list_patch_fx.id));
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.name', 'Philadelphia Running 🏃🏽‍♀️') WHERE id = (SELECT id FROM brun ORDER BY id DESC LIMIT 1);
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.name', '🏃💨') WHERE id = (SELECT id FROM brun ORDER BY id DESC LIMIT 1 OFFSET 1);
		\\INSERT OR REPLACE INTO rates_fx (id, rpe)
		\\SELECT id, CASE WHEN (id - 4000) % 2 = 1 THEN 5 ELSE 4 END FROM sess WHERE sport = 'WeightTraining' AND (id - 4000) % 4 <> 2
		\\UNION ALL
		\\SELECT id, 4 FROM sess WHERE id IN (3000, 3012);

	# The beginner, her runs of the last four weeks moved onto a treadmill for
	# the winter: everything couch_to_5k builds, the same Couch to 5K at the
	# same speeds and heart rate on the same Garmin in Smart recording, and her
	# rides, rows and lifts as they are. Garmin records a run with GPS off as
	# "Treadmill Running", its speed and distance from the watch's
	# accelerometer, which the manual says calibrates itself and grows more
	# accurate after a few outdoor runs with GPS (Forerunner 230 owner's
	# manual, Training Indoors, www8.garmin.com/manuals/webhelp/forerunner230/
	# EN-US), so the treadmill's speed here is her outdoor speed, an assumption
	# a real treadmill run's distance confirms or corrects. Strava lists each as
	# Run with trainer true, with time, distance, heart rate and cadence
	# samples and no positions or grade. Ids are the beginner's.
	# `from_week` is the first of the beginner's weeks on the treadmill.
	treadmill_weeks : Str -> Str
	treadmill_weeks = |from_week|
		\\UPDATE sess SET trn = 1 WHERE id IN (SELECT id FROM brun WHERE w >= ${from_week});
		\\UPDATE streams_fx SET body = json_remove(body, '$.latlng', '$.grade_smooth') WHERE id IN (SELECT id FROM brun WHERE w >= ${from_week});
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.name', 'Treadmill Running') WHERE id IN (SELECT id FROM brun WHERE w >= ${from_week});

	# Swims in a pool and in open water, built in the shapes Strava returns
	# them, each shape's assumption beside the SQL that builds it with its
	# source. The swimmer's critical swim speed (CSS) is 1.10 m/s, 1:31 per
	# 100 m, the same in every pool and every week, and every pace below is an
	# offset from it in seconds per 100 m: easy CSS + 12, steady CSS + 6, pull
	# CSS + 8, and in a set the 100s CSS - 2, the 200s CSS - 3 and the 400s
	# CSS - 1. Swim Smooth defines CSS as "the pace you can sustain over 1500m
	# at max effort", calculated "using a 400m and 200m time trial", with
	# "Easy efforts (CSS +8-10s)", "Steady efforts (CSS +6s), e.g. 10x400m with
	# 30s rest" and "Hard zone work at CSS pace", such as a set of 100s, 200s,
	# 300s and a 400 (blog.swimsmooth.com/p/understanding-training-zones). The
	# set's paces faster than CSS, shorter repeats swum faster, are an
	# assumption that page does not settle; under the critical speed model
	# below each repeat is well inside what the swimmer can hold (a 200 at
	# CSS - 3 for 176 s of the 533 s it could last, a 400 at CSS - 1 for 360 s
	# of 1,634). A test's two all-out swims follow that model, speed = CS +
	# D'/t, with CS 1.10 m/s and D' 20 m, so a 400 m takes 345 s and a 200 m
	# 164 s, and TrainingPeaks' critical velocity, (400 - 200) / (t400 -
	# t200), reads 1.10 m/s back from them
	# (trainingpeaks.com/learn/articles/calculating-swimming-tss-score/). The
	# same formula through a set's fastest 400 and 200, 200 / (360 - 176),
	# reads 1.087 m/s. A swim's speed in m/s is the same in a yards pool as in
	# a metres one.
	#
	# Sport type. Strava's API reference lists `Swim` as the only swimming
	# value of SportType (developers.strava.com/swagger/sport_type.json), and
	# its help centre's list of sport types names no other
	# (support.strava.com/en-us/articles/15402005), so a pool swim and an
	# open-water swim are both listed as `Swim`. What tells them apart is GPS:
	# "Indoor swims on Strava will not display a map; instead, a laps view will
	# be displayed", while an outdoor swim is recorded with GPS and shows a map
	# (support.strava.com/en-us/articles/15401830-swim-activities-on-strava). A
	# pool swim's route read here finds no `latlng` stream; an open-water
	# swim's finds one.
	#
	# Pool swims. Garmin calls a length "one trip down the pool" and an
	# interval "one or more consecutive lengths. A new interval starts after a
	# rest" (www8.garmin.com/manuals/webhelp/marqexpedition, swim terms). Strava
	# computes a pool swim's distance by "adding up the lap distances" and its
	# moving time by adding the timer time of each lap "more than zero yards"
	# (the swim article above), so the device's laps reach Strava with a rest
	# as a lap of no distance whose timer time is the rest's: here every run of
	# lengths between two rests is one lap, easy and hard lengths alike, and
	# every rest another, laps carrying the Lap model's fields
	# (developers.strava.com/swagger/lap.json; no cadence or pace zone, since
	# no stroke or zone data is built), and the listing's distance and moving
	# time are the laps' sums. The stream follows a pool swim's time and
	# distance streams quoted on Strava's developer forum
	# (communityhub.strava.com/developers-api-7/how-to-interpret-detailed-activity-data-from-activity-streams-1849):
	# time [0, 28, 57, 85, ...] and distance [0, 25, 50, 75, ...], one sample
	# per length; across a 41 s rest after 400 m it reads 400 at 404 s, 412.5
	# at 446 s and 425 at 479 s, so a rest has no sample of its own, and the
	# sample at its end reads half a length on; and it ends [..., 4287, 4299]
	# with [..., 3200, 3200], a last sample after the last length with the
	# distance held. That is one device's swim, and a real swim from another
	# device confirms or corrects it. The moving flag is true on every sample
	# that gains distance and on the first, and false on the last, an
	# assumption the reference does not settle: MovingStream is booleans and
	# says no more.
	#
	# Pool sessions, three a week for half a year, in 25 m and in 25 yd
	# (22.86 m) pools: sets (400 easy; 10 x 100 at CSS - 2 on 15 s rest; 4 x 200
	# at CSS - 3 on 20 s rest; 2 x 400 at CSS - 1 on 30 s rest; 200 easy), an
	# endurance swim (300 easy, 1,500 steady, 4 x 100 pull on 15 s rest, 200
	# easy), once a month a 1,500 at CSS in its place, and every seventh week a
	# CSS test in place of the yards sets (400 easy, 60 s rest, 400 all-out,
	# 300 s rest, 200 all-out, 200 easy), in metres and in yards in turn.
	# Distances are in the pool's own unit: a 100 in a yards pool is four
	# lengths, 91.44 m.
	#
	# Open water. Suunto: "GPS signal will be lost every time the watch is
	# underwater as the signal does not travel under the surface of the water"
	# (suunto.com, how-to-get-more-accurate-open-water-swim-tracking). DC
	# Rainmaker's test: the watch regains a fix "for about 1 second" each time
	# the arm clears the water, raw points can be "perhaps 10 meters
	# incorrect", and recent watches read a swim's distance within 1 to 3%
	# while older ones were 15 to 20% out, partly from phantom out-and-back
	# trips (dcrainmaker.com/2021/08/massive-openwater-accuracy.html). So a
	# sample comes every 1 to 3 s; in every 30 s the fix is lost for 2 to 15 s,
	# the distance and position holding and then jumping on at the next fix;
	# each position is up to 8 m off the line swum; and half the swims read 3%
	# more distance than was swum, the zig-zag a track adds. The distance
	# stream is the device's, not recomputed from the positions, and the
	# moving flag is true throughout (Strava reads an outdoor swim's moving time
	# from GPS, the swim article above). Open water is swum weekly for twelve
	# weeks, a steady swim of 30 to 50 minutes at CSS + 6 or a varied one (10
	# minutes easy, five times 3 minutes at CSS and 2 easy, 10 minutes easy);
	# each is one lap, as the reference's sample lists one.
	#
	# Heart rate. A wrist sensor under water reads low: against a chest strap,
	# a Polar M600 at the wrist read maximal and mean heart rate significantly
	# lower, with limits of agreement of -53.0 to 33.9 bpm (Olstad and Zinner
	# 2020, doi.org/10.1371/journal.pone.0231522), and maximal heart rate
	# swimming was 6.7 +/- 5.3 bpm below running (Olstad et al. 2019,
	# doi.org/10.3390/sports7110235). Half the swims carry a heart rate, held
	# a little under the levels the other shapes' sessions on land hold (easy
	# 128, moderate 152, hard 174): easy 118 to 122, steady 134 to 142, sets
	# 146 to 150, efforts at CSS 158 to 160, and 166 to 172 on repeats faster
	# than CSS, which end above the Z3 ceiling of 158 as a hard effort does,
	# with up to 6 bpm of noise on each sample; the rest carry none, and half
	# of those are rated.
	pool_swimmer : Str
	pool_swimmer =
		Str.join_with(
			[
				pool_swimmer_plans,
				swim_unrested,
				pool_swimmer_reps,
				pool_laps,
				swim_one_lap,
				pool_swimmer_open_water,
				pool_fixtures,
			],
			"\n",
		)

	pool_swimmer_plans : Str
	pool_swimmer_plans =
		\\CREATE TABLE plan_fx (plan TEXT, j INTEGER, reps INTEGER, lengths INTEGER, off REAL, maxeff INTEGER, rest INTEGER, after INTEGER, hb INTEGER);
		\\INSERT INTO plan_fx VALUES
		\\  ('sets', 0, 1, 16, 12, 0, 0, 30, 120), ('sets', 1, 10, 4, -2, 0, 15, 30, 150), ('sets', 2, 4, 8, -3, 0, 20, 30, 168), ('sets', 3, 2, 16, -1, 0, 30, 30, 166), ('sets', 4, 1, 8, 12, 0, 0, 0, 118),
		\\  ('steady', 0, 1, 12, 12, 0, 0, 30, 120), ('steady', 1, 1, 60, 6, 0, 0, 60, 142), ('steady', 2, 4, 4, 8, 0, 15, 30, 138), ('steady', 3, 1, 8, 12, 0, 0, 0, 118),
		\\  ('tempo', 0, 1, 16, 12, 0, 0, 60, 120), ('tempo', 1, 1, 60, 0, 0, 0, 120, 160), ('tempo', 2, 1, 8, 12, 0, 0, 0, 118),
		\\  ('css', 0, 1, 16, 12, 0, 0, 60, 120), ('css', 1, 1, 16, 0, 1, 0, 300, 170), ('css', 2, 1, 8, 0, 1, 0, 60, 172), ('css', 3, 1, 8, 12, 0, 0, 0, 118);
		\\CREATE TABLE pool_fx (id INTEGER PRIMARY KEY, day TEXT, pool_m REAL, hr INTEGER, plan TEXT);
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 78),
		\\x AS (SELECT i, i / 3 AS w, i % 3 AS s FROM k)
		\\INSERT INTO pool_fx (id, day, pool_m, hr, plan)
		\\SELECT 1000 + i, date('now', '-' || (1 + w * 7 + s * 2) || ' days'),
		\\       CASE WHEN s = 1 AND (w % 7 <> 3 OR (w / 7) % 2 = 1) THEN 22.86 ELSE 25.0 END,
		\\       CASE WHEN i % 2 = 0 THEN 1 ELSE 0 END,
		\\       CASE WHEN s = 1 AND w % 7 = 3 THEN 'css' WHEN s = 2 AND w % 4 = 1 THEN 'tempo' WHEN s = 2 THEN 'steady' ELSE 'sets' END
		\\FROM x;

	pool_swimmer_reps : Str
	pool_swimmer_reps =
		\\-- one row per interval, in order (k), with its speed, its seconds and the
		\\-- rest after it; t0 is when it starts and d0 the distance before it
		\\CREATE TABLE rep_fx AS
		\\WITH RECURSIVE n(r) AS (SELECT 0 UNION ALL SELECT r + 1 FROM n WHERE r < 9),
		\\a AS (SELECT p.id, p.pool_m, f.j, n.r, f.lengths, f.hb, f.lengths * p.pool_m AS dist,
		\\             CASE WHEN f.maxeff = 1 THEN f.lengths * p.pool_m * 1.10 / (f.lengths * p.pool_m - 20.0) ELSE 100.0 / (100.0 / 1.10 + f.off) END AS v,
		\\             CASE WHEN n.r = f.reps - 1 THEN f.after ELSE f.rest END AS rest_after
		\\      FROM pool_fx p JOIN plan_fx f ON f.plan = p.plan JOIN n ON n.r < f.reps),
		\\b AS (SELECT *, dist / v AS dur, row_number() OVER (PARTITION BY id ORDER BY j, r) AS k FROM a)
		\\SELECT *, COALESCE(SUM(dur + rest_after) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS t0,
		\\       COALESCE(SUM(dist) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS d0,
		\\       k = MAX(k) OVER (PARTITION BY id) AS last
		\\FROM b;

	pool_swimmer_open_water : Str
	pool_swimmer_open_water =
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, stopped)
		\\SELECT p.id, 'Swim', p.day, (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0), NULL, 0, NULL, NULL,
		\\       CASE p.plan WHEN 'sets' THEN 'moderate' WHEN 'steady' THEN 'easy' ELSE 'hard' END, 0,
		\\       (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist = 0)
		\\FROM pool_fx p;
		\\
		\\CREATE TABLE ow_fx (id INTEGER PRIMARY KEY, day TEXT, secs INTEGER, varied INTEGER, zig REAL, hr INTEGER);
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 12)
		\\INSERT INTO ow_fx (id, day, secs, varied, zig, hr)
		\\SELECT 3000 + i, date('now', '-' || (62 + i * 7) || ' days'),
		\\       CASE WHEN i % 2 = 1 THEN 2700 ELSE 1800 + ((i / 2) % 3) * 600 END,
		\\       i % 2, CASE WHEN i % 4 IN (1, 2) THEN 1.03 ELSE 1.0 END, CASE WHEN (i / 2) % 2 = 0 THEN 1 ELSE 0 END
		\\FROM k;
		\\-- the swum distance after e seconds: steady at CSS + 6, or easy at CSS + 12
		\\-- with five 3-minute efforts at CSS from the tenth minute, 2 minutes apart
		\\CREATE TABLE ow_smp AS
		\\WITH RECURSIVE g(id, i, e, last) AS (
		\\  SELECT id, 0, 0, secs FROM ow_fx
		\\  UNION ALL
		\\  SELECT id, i + 1, MIN(e + 1 + ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 3, last), last FROM g WHERE e < last),
		\\f AS (SELECT g.id, g.i, g.e, (g.e / 30) * 30 + ((((g.id * 131 + (g.e / 30) * 7177 + 99) * 2654435761) % 4294967296) >> 20) % 10 AS lo,
		\\             2 + ((((g.id * 977 + (g.e / 30) * 4513 + 7) * 2654435761) % 4294967296) >> 20) % 14 AS ln FROM g),
		\\h AS (SELECT f.id, f.i, f.e, CASE WHEN f.e > f.lo AND f.e <= f.lo + f.ln THEN f.lo ELSE f.e END AS fix FROM f),
		\\m AS (SELECT h.*, o.varied, o.zig, o.hr AS has_hr,
		\\             CASE WHEN o.varied = 1 THEN 100.0 / (100.0 / 1.10 + 12) * h.fix
		\\                    + (1.10 - 100.0 / (100.0 / 1.10 + 12)) * (MIN(MAX(h.fix - 600, 0), 180) + MIN(MAX(h.fix - 900, 0), 180) + MIN(MAX(h.fix - 1200, 0), 180) + MIN(MAX(h.fix - 1500, 0), 180) + MIN(MAX(h.fix - 1800, 0), 180))
		\\                  ELSE 100.0 / (100.0 / 1.10 + 6) * h.fix END AS swum,
		\\             CASE WHEN o.varied = 1 AND h.e >= 600 AND h.e < 2100 AND (h.e - 600) % 300 < 180 THEN 158 WHEN o.varied = 1 THEN 122 ELSE 134 END AS hb
		\\      FROM h JOIN ow_fx o ON o.id = h.id)
		\\SELECT id, i, e, ROUND(swum * zig, 1) AS d, swum, fix,
		\\       hb + ((((id * 7919 + e * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 - 6 AS hr,
		\\       ((((id * 313 + fix * 2731 + 5) * 2654435761) % 4294967296) >> 20) % 17 - 8 AS jx,
		\\       ((((id * 571 + fix * 1453 + 3) * 2654435761) % 4294967296) >> 20) % 17 - 8 AS jy
		\\FROM m;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
		\\SELECT id, 'Swim', day, secs, NULL, 0, NULL, NULL, CASE WHEN varied = 1 THEN 'moderate' ELSE 'easy' END, 0 FROM ow_fx;
		\\
		\\-- the open-water streams, with their positions, swum out and back along a
		\\-- 500 m line 20 m apart in a lake, and the heart rate where the swim has one
		\\INSERT INTO streams_fx (id, body)
		\\SELECT o.id, (SELECT json_object('time', json_object('data', json_group_array(e)), 'distance', json_object('data', json_group_array(d)),
		\\                                 'moving', json_object('data', json_group_array(json('true'))),
		\\                                 'latlng', json_object('data', json_group_array(json_array(
		\\                                    ROUND(41.9 + (CASE WHEN CAST(swum / 500 AS INTEGER) % 2 = 0 THEN 0 ELSE 20 END + jy) / 111320.0, 6),
		\\                                    ROUND(-87.59 + (CASE WHEN CAST(swum / 500 AS INTEGER) % 2 = 0 THEN swum - 500 * CAST(swum / 500 AS INTEGER) ELSE 500 - (swum - 500 * CAST(swum / 500 AS INTEGER)) END + jx) / 82920.0, 6)))))
		\\              FROM (SELECT e, d, swum, jx, jy FROM ow_smp s WHERE s.id = o.id ORDER BY i))
		\\FROM ow_fx o;
		\\UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', json((SELECT json_group_array(hr) FROM (SELECT hr FROM ow_smp s WHERE s.id = streams_fx.id ORDER BY i)))))
		\\WHERE id IN (SELECT id FROM ow_fx WHERE hr = 1);
		\\
		\\-- the open-water laps, as the reference's Lap model, and the listing's
		\\-- distance and heart rate, which the lap and the stream fix
		\\INSERT INTO laps_fx (id, body)
		\\SELECT o.id, json_array(json_object('id', o.id * 1000 + 1, 'resource_state', 2, 'name', 'Lap 1',
		\\                     'activity', json_object('id', o.id, 'resource_state', 1), 'athlete', json_object('id', 1, 'resource_state', 1),
		\\                     'elapsed_time', o.secs, 'moving_time', o.secs,
		\\                     'start_date', o.day || 'T07:30:00Z', 'start_date_local', o.day || 'T07:30:00Z',
		\\                     'distance', (SELECT d FROM ow_smp s WHERE s.id = o.id ORDER BY i DESC LIMIT 1),
		\\                     'start_index', 0, 'end_index', (SELECT MAX(i) FROM ow_smp s WHERE s.id = o.id), 'total_elevation_gain', 0.0,
		\\                     'average_speed', ROUND((SELECT d FROM ow_smp s WHERE s.id = o.id ORDER BY i DESC LIMIT 1) / o.secs, 3),
		\\                     'max_speed', ROUND(1.10 * o.zig, 3), 'lap_index', 1, 'split', 1))
		\\FROM ow_fx o;
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT o.id, json_object('distance', (SELECT d FROM ow_smp s WHERE s.id = o.id ORDER BY i DESC LIMIT 1)) FROM ow_fx o;
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate', (SELECT ROUND(AVG(hr), 1) FROM ow_smp s WHERE s.id = list_patch_fx.id), '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM ow_smp s WHERE s.id = list_patch_fx.id))
		\\WHERE id IN (SELECT id FROM ow_fx WHERE hr = 1);

	# A pool swim's samples and laps, from `rep_fx`, one row per interval in its
	# order (k), with its pool, lengths, speed, seconds, heart rate and the rest
	# after it, t0 when it starts and d0 the distance before it, and `last` on
	# the final one: the samples as the swimmer's paragraph on pool swims gives
	# them, and each interval a lap, with the rest after it a lap of its own.
	pool_laps : Str
	pool_laps =
		\\-- the stream's samples: the start, the end of every length, half a length
		\\-- on a second after every rest, and the distance held 12 s after the last
		\\-- length
		\\CREATE TABLE pool_smp AS
		\\WITH RECURSIVE q(q) AS (SELECT 1 UNION ALL SELECT q + 1 FROM q WHERE q < 60),
		\\s AS (
		\\  SELECT id, 0 AS t, 0.0 AS d, hb, 'start' AS what FROM rep_fx WHERE k = 1
		\\  UNION ALL
		\\  SELECT r.id, CAST(ROUND(r.t0 + CASE WHEN q.q = r.lengths THEN r.dur ELSE q.q * r.pool_m / r.v END) AS INTEGER), r.d0 + q.q * r.pool_m, r.hb, 'length' FROM rep_fx r JOIN q ON q.q <= r.lengths
		\\  UNION ALL
		\\  SELECT id, CAST(ROUND(t0 + dur + rest_after) AS INTEGER) + 1, d0 + dist + pool_m / 2, hb - 10, 'rest' FROM rep_fx WHERE rest_after > 0 AND NOT last
		\\  UNION ALL
		\\  SELECT id, CAST(ROUND(t0 + dur) AS INTEGER) + 12, d0 + dist, hb - 10, 'end' FROM rep_fx WHERE last)
		\\SELECT id, row_number() OVER (PARTITION BY id ORDER BY t) - 1 AS i, t, d, what,
		\\       hb + ((((id * 7919 + t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 - 6 AS hr
		\\FROM s;
		\\-- the laps: each interval, then the rest after it as a lap of its own
		\\CREATE TABLE pool_lap AS
		\\WITH l AS (
		\\  SELECT id, 2 * k - 1 AS ord, CAST(ROUND(t0) AS INTEGER) AS ts, CAST(ROUND(t0 + dur) AS INTEGER) + CASE WHEN last THEN 12 ELSE 0 END AS te, dist, v FROM rep_fx
		\\  UNION ALL
		\\  SELECT id, 2 * k, CAST(ROUND(t0 + dur) AS INTEGER), CAST(ROUND(t0 + dur + rest_after) AS INTEGER), 0.0, 0.0 FROM rep_fx WHERE rest_after > 0 AND NOT last)
		\\SELECT l.id, row_number() OVER (PARTITION BY l.id ORDER BY l.ord) AS n, l.ts, l.te, l.dist, l.v,
		\\       (SELECT MAX(i) FROM pool_smp s WHERE s.id = l.id AND s.t <= l.ts + CASE WHEN l.dist > 0 THEN 1 ELSE 0 END) AS si,
		\\       (SELECT MAX(i) FROM pool_smp s WHERE s.id = l.id AND s.t <= l.te + CASE WHEN l.dist > 0 THEN 0 ELSE 1 END) AS ei
		\\FROM l;

	# What the mock serves for every pool swim in `pool_fx` (id, day, pool_m,
	# hr), from its samples and laps: the stream's time, distance and moving
	# flag, its heart rate where the swim has one, its laps as the reference's
	# Lap model, and the listing's distance and heart rate, which the laps and
	# the stream fix.
	pool_fixtures : Str
	pool_fixtures =
		\\INSERT INTO streams_fx (id, body)
		\\SELECT p.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(d)),
		\\                                 'moving', json_object('data', json_group_array(json(CASE WHEN what = 'end' THEN 'false' ELSE 'true' END))))
		\\              FROM (SELECT t, d, what FROM pool_smp s WHERE s.id = p.id ORDER BY i))
		\\FROM pool_fx p;
		\\UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', json((SELECT json_group_array(hr) FROM (SELECT hr FROM pool_smp s WHERE s.id = streams_fx.id ORDER BY i)))))
		\\WHERE id IN (SELECT id FROM pool_fx WHERE hr = 1);
		\\INSERT INTO laps_fx (id, body)
		\\SELECT p.id, (SELECT json_group_array(json(lap)) FROM (
		\\  SELECT json_object('id', l.id * 1000 + l.n, 'resource_state', 2, 'name', 'Lap ' || l.n,
		\\                     'activity', json_object('id', l.id, 'resource_state', 1), 'athlete', json_object('id', 1, 'resource_state', 1),
		\\                     'elapsed_time', l.te - l.ts, 'moving_time', l.te - l.ts,
		\\                     'start_date', strftime('%Y-%m-%dT%H:%M:%SZ', p.day || ' 07:30:00', '+' || l.ts || ' seconds'),
		\\                     'start_date_local', strftime('%Y-%m-%dT%H:%M:%SZ', p.day || ' 07:30:00', '+' || l.ts || ' seconds'),
		\\                     'distance', ROUND(l.dist, 2), 'start_index', l.si, 'end_index', l.ei, 'total_elevation_gain', 0.0,
		\\                     'average_speed', ROUND(l.dist / (l.te - l.ts), 3), 'max_speed', ROUND(l.v, 3), 'lap_index', l.n, 'split', l.n) AS lap
		\\  FROM pool_lap l WHERE l.id = p.id ORDER BY l.n))
		\\FROM pool_fx p;
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT p.id, json_object('distance', ROUND((SELECT SUM(dist) FROM pool_lap l WHERE l.id = p.id), 1)) FROM pool_fx p;
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate', (SELECT ROUND(AVG(hr), 1) FROM pool_smp s WHERE s.id = list_patch_fx.id), '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM pool_smp s WHERE s.id = list_patch_fx.id))
		\\WHERE id IN (SELECT id FROM pool_fx WHERE hr = 1);

	# A device's interval is every length swum between two rests (Garmin's swim
	# terms, in the swimmer's paragraph on pool swims), so a swimmer who swims
	# her warm-up straight into a set, or a set straight into her cool-down,
	# records easy and hard lengths in one lap. The swimmer swims each warm-up
	# of her sets and of her monthly 1,500 straight into what follows it, and
	# the last hard group of her sets straight into the cool-down; she rests
	# after the 1,500 and around every test. swim_unrested takes those rests
	# out of the plans, and swim_one_lap joins every run of intervals with no
	# rest between them into one lap.
	swim_unrested : Str
	swim_unrested =
		\\UPDATE plan_fx SET after = 0 WHERE (plan IN ('sets', 'tempo') AND j = 0) OR (plan = 'sets' AND j = (SELECT MAX(p.j) FROM plan_fx p WHERE p.plan = 'sets') - 1);

	swim_one_lap : Str
	swim_one_lap =
		\\CREATE TABLE pool_lap_one AS
		\\WITH f AS (SELECT *, CASE WHEN dist = 0 OR LAG(dist, 1, 0) OVER (PARTITION BY id ORDER BY n) = 0 THEN 1 ELSE 0 END AS starts FROM pool_lap),
		\\g AS (SELECT *, SUM(starts) OVER (PARTITION BY id ORDER BY n) AS grp FROM f)
		\\SELECT id, grp AS n, MIN(ts) AS ts, MAX(te) AS te, SUM(dist) AS dist, MAX(v) AS v, MIN(si) AS si, MAX(ei) AS ei FROM g GROUP BY id, grp;
		\\DELETE FROM pool_lap;
		\\INSERT INTO pool_lap (id, n, ts, te, dist, v, si, ei) SELECT id, n, ts, te, dist, v, si, ei FROM pool_lap_one;
		\\DROP TABLE pool_lap_one;

	# An adult who swims easy laps twice a week for twenty-two weeks in a 25 m
	# pool and never swims hard or tests: a 200 m warm-up, repeats of 100 m or,
	# on alternate swims, 200 m, then a 100 m cool-down, resting at the wall
	# between every two, the repeats growing from four 100s or two 200s to ten
	# and five over the weeks. She swims her repeats at 0.72 m/s, 0.002 m/s
	# faster each week (2:19 to 2:12 per 100 m), the warm-up at 0.96 of that and
	# the cool-down at 0.94; she rests 40 to 120 s after each repeat, and once a
	# swim, after the middle one, 3 to 4 minutes. A chest strap that reads under
	# water is on every third swim: 112 bpm in the warm-up, 120 to 123 in the
	# repeats and 110 in the cool-down, 10 lower at the wall, with up to 6 bpm of
	# noise, in zones 1 and 2 throughout; she rates none. The paces and heart
	# rates are assumptions a real easy swimmer's history confirms or corrects.
	# Every pool swim is recorded as the swimmer's pool swims are, a sample per
	# length and a lap per interval and per rest (the swimmer's paragraph on
	# pool swims cites each part), so the swimmer's swim and lap checks hold
	# her pool swims too; her lengths take about 35 s, so her pool streams'
	# samples fall more than 30 s apart.
	#
	# In her last six weeks she also swims three times in a lake, 30 minutes
	# at 0.75 m/s, on a watch in a battery-saving mode. Garmin's UltraTrac
	# "records track points and sensor data less frequently", one point a
	# minute by default and an interval the athlete may set
	# (www8.garmin.com/manuals/webhelp/fenix2, About UltraTrac); these swims
	# record a sample every 150 s, an interval set longer, past the 120 s a
	# pool length may last, an assumption a real recording confirms or
	# corrects. Each is listed as `Swim` with a route holding positions, as
	# the swimmer's open-water swims are, and one lap, with no heart rate.
	easy_pool : Str
	easy_pool =
		Str.join_with([easy_pool_reps, pool_laps, easy_pool_sessions, pool_fixtures], "\n")

	easy_pool_reps : Str
	easy_pool_reps =
		\\CREATE TABLE pool_fx (id INTEGER PRIMARY KEY, day TEXT, pool_m REAL, hr INTEGER, plan TEXT);
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 44)
		\\INSERT INTO pool_fx (id, day, pool_m, hr, plan)
		\\SELECT 1000 + i, date('now', '-' || ((21 - i / 2) * 7 + CASE i % 2 WHEN 0 THEN 4 ELSE 1 END) || ' days'), 25.0,
		\\       CASE WHEN i % 3 = 0 THEN 1 ELSE 0 END, CASE WHEN i % 2 = 0 THEN '100s' ELSE '200s' END
		\\FROM k;
		\\-- one row per interval: the warm-up (j 0), each repeat (j 1, r its
		\\-- number) and the cool-down (j 2), with its lengths, speed and heart rate
		\\-- and the rest after it
		\\CREATE TABLE es_int AS
		\\WITH RECURSIVE n(r) AS (SELECT 0 UNION ALL SELECT r + 1 FROM n WHERE r < 11),
		\\p AS (SELECT id, pool_m, plan, 0.72 + 0.002 * ((id - 1000) / 2) AS v,
		\\             CASE plan WHEN '100s' THEN 4 + ((id - 1000) / 2) * 6 / 21 ELSE 2 + ((id - 1000) / 2) * 3 / 21 END AS reps
		\\      FROM pool_fx)
		\\SELECT id, pool_m, 0 AS j, 0 AS r, 8 AS lengths, v * 0.96 AS v, 112 AS hb, 60 + (id * 7) % 31 AS rest_after FROM p
		\\UNION ALL
		\\SELECT p.id, p.pool_m, 1, n.r, CASE p.plan WHEN '100s' THEN 4 ELSE 8 END, p.v, 120 + p.id % 4,
		\\       CASE WHEN n.r = p.reps / 2 THEN 180 + (p.id * 13) % 61 ELSE 40 + ((((p.id * 7919 + n.r * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 81 END
		\\FROM p JOIN n ON n.r < p.reps
		\\UNION ALL
		\\SELECT id, pool_m, 2, 0, 4, v * 0.94, 110, 0 FROM p;
		\\CREATE TABLE rep_fx AS
		\\WITH b AS (SELECT *, lengths * pool_m AS dist, lengths * pool_m / v AS dur, row_number() OVER (PARTITION BY id ORDER BY j, r) AS k FROM es_int)
		\\SELECT *, COALESCE(SUM(dur + rest_after) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS t0,
		\\       COALESCE(SUM(dist) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS d0,
		\\       k = MAX(k) OVER (PARTITION BY id) AS last
		\\FROM b;

	easy_pool_sessions : Str
	easy_pool_sessions =
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, stopped)
		\\SELECT p.id, 'Swim', p.day, (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0), NULL, 0, NULL, NULL, 'easy', 0,
		\\       (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist = 0)
		\\FROM pool_fx p;
		\\-- no open water: the swim and lap checks read these and find nothing
		\\CREATE TABLE ow_fx (id INTEGER PRIMARY KEY, day TEXT, secs INTEGER, varied INTEGER, zig REAL, hr INTEGER);
		\\CREATE TABLE ow_smp (id INTEGER, i INTEGER, e INTEGER, d REAL);

	lake_swims : Str
	lake_swims =
		\\-- three lake swims on the older watch: 30 minutes at 0.75 m/s, a sample
		\\-- every 150 s along a line in a lake, one lap, no heart rate
		\\CREATE TABLE lake_fx (id INTEGER PRIMARY KEY, day TEXT);
		\\INSERT INTO lake_fx (id, day) VALUES (2000, date('now', '-38 days')), (2001, date('now', '-24 days')), (2002, date('now', '-10 days'));
		\\CREATE TABLE lake_smp AS
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i < 12)
		\\SELECT l.id, k.i, k.i * 150 AS e, ROUND(0.75 * k.i * 150, 1) AS d FROM lake_fx l, k;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
		\\SELECT id, 'Swim', day, 1800, NULL, 0, NULL, NULL, 'easy', 0 FROM lake_fx;
		\\INSERT INTO streams_fx (id, body)
		\\SELECT l.id, (SELECT json_object('time', json_object('data', json_group_array(e)), 'distance', json_object('data', json_group_array(d)),
		\\                                 'moving', json_object('data', json_group_array(json('true'))),
		\\                                 'latlng', json_object('data', json_group_array(json_array(41.9, ROUND(-87.59 + d / 82920.0, 6)))))
		\\              FROM (SELECT e, d FROM lake_smp s WHERE s.id = l.id ORDER BY i))
		\\FROM lake_fx l;
		\\INSERT INTO laps_fx (id, body)
		\\SELECT l.id, json_array(json_object('id', l.id * 1000 + 1, 'resource_state', 2, 'name', 'Lap 1',
		\\                     'activity', json_object('id', l.id, 'resource_state', 1), 'athlete', json_object('id', 1, 'resource_state', 1),
		\\                     'elapsed_time', 1800, 'moving_time', 1800,
		\\                     'start_date', l.day || 'T07:30:00Z', 'start_date_local', l.day || 'T07:30:00Z',
		\\                     'distance', 1350.0, 'start_index', 0, 'end_index', 12, 'total_elevation_gain', 0.0,
		\\                     'average_speed', 0.75, 'max_speed', 0.75, 'lap_index', 1, 'split', 1))
		\\FROM lake_fx l;
		\\INSERT INTO list_patch_fx (id, patch) SELECT id, json_object('distance', 1350.0) FROM lake_fx;

	# A walker of 64 who walks four days a week and hikes every other Saturday,
	# for twenty-six weeks, recording both on a phone, and never trains hard. She
	# sets her zones as `stride setup max_hr=` sets them from a maximum, Tanaka's
	# age formula (the beginner's paragraph cites it) at her age, so 163 bpm,
	# and her age too.
	# Walks last 30 to 60 minutes at 1.38 to 1.56 m/s, a little faster over the
	# weeks, and hikes 90 to 150 minutes at 1.10 to 1.16 m/s. The phone records
	# each as gps_streams records a phone's GPS: samples 1 to 3 s apart, the
	# distance in 7 m steps, and four stops, two recorded and two paused. Its
	# positions follow that distance round a 2,000 m loop in a park for a walk,
	# 600 m by 400 m, and out and back along a straight trail for a hike, each
	# up to 5 m off the line, and Strava lists each as Walk or Hike, outdoors,
	# with the stream's last distance and its default name for a morning
	# session. A chest strap is on every fourth walk and on two hikes in three:
	# on a walk it rises from 84 bpm to 102 to 108 over five minutes, and on a
	# hike it swings from 116 to 128 and back every 30 minutes, the climbs, with
	# up to 3 bpm of noise, under her zone 3 ceiling throughout; the rest carry
	# none. She rates some walks on Strava's save screen and none with `stride
	# rate`: a walk without a strap, and a strapped walk that asks Strava to
	# score it from the rating and one that does not. The speeds, the loop, the
	# heart rates and the ratings are assumptions a real walker's history
	# confirms or corrects.
	walker_sessions : Str
	walker_sessions =
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 104)
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
		\\SELECT 1000 + i, 'Walk', date('now', '-' || ((25 - i / 4) * 7 + CASE i % 4 WHEN 0 THEN 7 WHEN 1 THEN 5 WHEN 2 THEN 3 ELSE 1 END) || ' days'),
		\\       1800 + ((i * 37) % 5) * 450, NULL, CASE WHEN i % 4 = 1 THEN 1 ELSE 0 END, NULL, (1.38 + 0.0008 * i + ((i * 13) % 5) * 0.02) / 0.68, 'easy', 0, 0
		\\FROM k;
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 13)
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
		\\SELECT 2000 + i, 'Hike', date('now', '-' || (2 + (12 - i) * 14) || ' days'), 5400 + (i % 3) * 1800, NULL,
		\\       CASE WHEN i % 3 <> 1 THEN 1 ELSE 0 END, NULL, (1.10 + (i % 3) * 0.03) / 0.68, 'easy', 0, 0
		\\FROM k;
		\\-- her ratings on Strava's save screen: 3 of 10, on every walk with i % 4 = 3,
		\\-- which carries no strap, and on every strapped walk with i % 8 = 1, asking
		\\-- Strava to score it from the rating, or i % 8 = 5, not asking
		\\INSERT INTO strava_rates_fx (id, pe, prefer)
		\\SELECT id, 3.0, CASE WHEN (id - 1000) % 8 = 1 THEN 1 ELSE 0 END FROM sess WHERE sport = 'Walk' AND (id - 1000) % 4 IN (1, 3);

	# the walker's positions and heart rate, over the samples gps_streams
	# recorded for her walks and hikes
	walker_positions : Str
	walker_positions =
		\\CREATE TABLE walk_smp AS
		\\WITH hv AS (SELECT id, MAX(d) / 2 AS half FROM gps_fx GROUP BY id),
		\\g AS (SELECT g.id, g.i, g.e, g.d, s.sport, s.hr AS has_hr, hv.half,
		\\             ((((g.id * 7919 + g.i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) AS h
		\\      FROM gps_fx g JOIN sess s ON s.id = g.id JOIN hv ON hv.id = g.id),
		\\p AS (SELECT *, d - 2000 * CAST(d / 2000 AS INTEGER) AS lap_m, CASE WHEN d <= half THEN d ELSE 2 * half - d END AS along FROM g)
		\\SELECT id, i, e, d, sport,
		\\       CASE WHEN has_hr = 0 THEN NULL
		\\            WHEN sport = 'Walk' THEN CAST(ROUND(84 + (102 + id % 7 - 84) * MIN(e / 300.0, 1.0)) AS INTEGER) + h % 7 - 3
		\\            ELSE CAST(ROUND(84 + (116 + 12 * ABS(e % 1800 - 900) / 900.0 - 84) * MIN(e / 300.0, 1.0)) AS INTEGER) + h % 7 - 3 END AS hr,
		\\       CASE WHEN sport = 'Walk' THEN CASE WHEN lap_m < 600 THEN lap_m WHEN lap_m < 1000 THEN 600 WHEN lap_m < 1600 THEN 1600 - lap_m ELSE 0 END ELSE along * 0.8 END
		\\         + ((h >> 4) % 11) - 5 AS x,
		\\       CASE WHEN sport = 'Walk' THEN CASE WHEN lap_m < 600 THEN 0 WHEN lap_m < 1000 THEN lap_m - 600 WHEN lap_m < 1600 THEN 400 ELSE 2000 - lap_m END ELSE along * 0.6 END
		\\         + ((h >> 8) % 11) - 5 AS y
		\\FROM p;
		\\CREATE INDEX walk_smp_by_id ON walk_smp (id, i);
		\\UPDATE streams_fx SET body = json_set(body, '$.latlng', json_object('data', json((SELECT json_group_array(json_array(ROUND(45.52 + y / 111320.0, 6), ROUND(-122.68 + x / 78050.0, 6))) FROM (SELECT x, y FROM walk_smp w WHERE w.id = streams_fx.id ORDER BY i)))))
		\\WHERE id IN (SELECT id FROM walk_smp);
		\\UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', json((SELECT json_group_array(hr) FROM (SELECT hr FROM walk_smp w WHERE w.id = streams_fx.id ORDER BY i)))))
		\\WHERE id IN (SELECT id FROM sess WHERE hr = 1);
		\\-- the listing's distance is the stream's last, its heart rate over time
		\\-- (each sample holding until the next), and its name Strava's default
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT id, json_object('distance', (SELECT d FROM walk_smp w WHERE w.id = s.id ORDER BY i DESC LIMIT 1), 'name', 'Morning ' || sport) FROM sess s;
		\\UPDATE list_patch_fx SET patch = json_set(patch,
		\\  '$.average_heartrate', (SELECT ROUND(SUM(hr * dt) * 1.0 / SUM(dt), 1) FROM (SELECT hr, COALESCE(LEAD(e) OVER (ORDER BY i), e + 1) - e AS dt FROM walk_smp w WHERE w.id = list_patch_fx.id)),
		\\  '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM walk_smp w WHERE w.id = list_patch_fx.id))
		\\WHERE id IN (SELECT id FROM sess WHERE hr = 1);

	# A gym-goer who trains by a chest strap paired to a watch and has no power
	# meter and no distance: for twenty-six weeks, the elliptical on Mondays (30
	# to 45 minutes), lifting on Wednesdays (40 or 50), a group class on
	# Saturdays (45 or 60), yoga on Thursdays every other week (60) and the stair
	# machine on Tuesdays in the weeks between (20 to 30), all easy. Strava lists
	# the elliptical and the stair machine as Elliptical and StairStepper with
	# trainer true, the class as Workout, the lifting as WeightTraining and the
	# yoga as Yoga with trainer false, each with no distance and Strava's default
	# name for a morning session, and the watch records one sample a second:
	# time, heart rate and the moving flag, true throughout. Her zones are the
	# ones every shape but the beginner and the walker sets; she rates nothing
	# and logs no sets.
	#
	# Her heart rate, with up to 3 bpm of noise on each sample: on the elliptical
	# it rises from 88 to 124 to 128 bpm over six minutes and drifts 4 bpm a half
	# hour, and on the stair machine from 90 to 132 to 135 over five, drifting 3;
	# in a class it rises from 92 to 120 over a five-minute warm-up, then holds
	# four minutes at 146, in zone 3, and four at 120 in turn, and falls to 102
	# over a five-minute cool-down; lifting, 98 between sets and 120 in a
	# 45-second set every two and a half minutes; yoga, 82, and 94 through a
	# four-minute flow every ten. The strap starts dry on every fifth session,
	# reading 0 bpm for its first one to three minutes (hr_gaps says why), and
	# the listing's average is over the samples it delivered. The levels are
	# assumptions a real gym-goer's history confirms or corrects.
	gym_hr : Str
	gym_hr =
		\\CREATE TABLE ew (w INTEGER PRIMARY KEY);
		\\WITH RECURSIVE k(w) AS (SELECT 0 UNION ALL SELECT w + 1 FROM k WHERE w < 25) INSERT INTO ew SELECT w FROM k;
		\\INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
		\\SELECT 1000 + w, 'Elliptical', date('now', '-' || ((25 - w) * 7 + 7) || ' days'), 1800 + (w % 3) * 450, NULL, 1, NULL, NULL, 'easy', 0, 1 FROM ew
		\\UNION ALL
		\\SELECT 2000 + w, 'WeightTraining', date('now', '-' || ((25 - w) * 7 + 5) || ' days'), 2400 + (w % 2) * 600, NULL, 1, NULL, NULL, 'easy', 0, 0 FROM ew
		\\UNION ALL
		\\SELECT 3000 + w, 'Workout', date('now', '-' || ((25 - w) * 7 + 2) || ' days'), 2700 + (w % 2) * 900, NULL, 1, NULL, NULL, 'easy', 0, 0 FROM ew
		\\UNION ALL
		\\SELECT 4000 + w, 'Yoga', date('now', '-' || ((25 - w) * 7 + 4) || ' days'), 3600, NULL, 1, NULL, NULL, 'easy', 0, 0 FROM ew WHERE w % 2 = 0
		\\UNION ALL
		\\SELECT 5000 + w, 'StairStepper', date('now', '-' || ((25 - w) * 7 + 6) || ' days'), 1200 + (w % 3) * 300, NULL, 1, NULL, NULL, 'easy', 0, 1 FROM ew WHERE w % 2 = 1;
		\\CREATE TABLE ehr AS
		\\WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 3600),
		\\x AS (SELECT x.id, x.sport, x.secs, s.t, (s.t - 300) % 480 AS ph,
		\\             ((((x.id * 7919 + s.t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS noise
		\\      FROM sess x JOIN s ON s.t < x.secs)
		\\SELECT id, t,
		\\       CASE WHEN id % 5 = 2 AND t < 60 + (id % 3) * 60 THEN 0
		\\            ELSE CAST(ROUND(CASE sport
		\\              WHEN 'Elliptical' THEN 88 + (124 + id % 5 - 88) * MIN(t / 360.0, 1.0) + 4.0 * t / 1800
		\\              WHEN 'StairStepper' THEN 90 + (132 + id % 4 - 90) * MIN(t / 300.0, 1.0) + 3.0 * t / 1800
		\\              WHEN 'Workout' THEN CASE WHEN t < 300 THEN 92 + 28.0 * t / 300
		\\                                       WHEN t >= secs - 300 THEN 120 - 18.0 * (t - secs + 300) / 300
		\\                                       WHEN ph < 240 THEN 120 + 26 * MIN(ph / 40.0, 1.0)
		\\                                       ELSE 146 - 26 * MIN((ph - 240) / 40.0, 1.0) END
		\\              WHEN 'WeightTraining' THEN CASE WHEN t < 120 THEN 85 + 13.0 * t / 120 WHEN t % 150 < 45 THEN 120 ELSE 98 END
		\\              ELSE CASE WHEN t % 600 >= 120 AND t % 600 < 360 THEN 94 ELSE 82 END END) AS INTEGER) + noise END AS hr
		\\FROM x;
		\\CREATE INDEX ehr_by_id ON ehr (id, t);
		\\INSERT INTO streams_fx (id, body)
		\\SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'heartrate', json_object('data', json_group_array(hr)),
		\\                                 'moving', json_object('data', json_group_array(json('true'))))
		\\              FROM (SELECT t, hr FROM ehr e WHERE e.id = x.id ORDER BY t))
		\\FROM sess x;
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT id, json_object('average_heartrate', ROUND(AVG(CASE WHEN hr > 0 THEN hr END), 1), 'max_heartrate', MAX(hr) + 0.0) FROM ehr GROUP BY id;
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.name', (SELECT 'Morning ' || CASE sport WHEN 'WeightTraining' THEN 'Weight Training' WHEN 'StairStepper' THEN 'Stair-Stepper' ELSE sport END FROM sess WHERE sess.id = list_patch_fx.id));
}
