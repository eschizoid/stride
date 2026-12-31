# The SQL a fake athlete is written in (tests/E2eAthlete.roc reads a spec and
# calls these): a scratch database whose `sess` table holds one row per
# session, the views and tables every recording reads, the statements each
# step of a spec stands for, and the export that writes what the mock serves.
# Every function is pure and returns SQL text; sqlite3 runs it.
#
# A session's row in `sess`: the sport, the day, the seconds, a cruising
# speed for the distance of a session with no distance stream, the kind and
# its hard seconds, and the threshold power and speed the session is ridden
# against (NULL where it has none). A hard session's hard seconds are one
# block, or each of `reps` repeats with `rec` easy seconds between them;
# `stopped` is the seconds a session spent standing still on top of its
# moving seconds. `c2` marks an erg row whose distance is its monitor's
# restatement of its watts through Concept2's formula, watts = 2.80 /
# (seconds per metre)^3 (concept2.com/training/watts-calculator), read on its
# own erg's scale: its threshold power is a constant times 2.80 v^3 for its
# threshold speed v, and each fraction of that power is rowed at the cube
# root of the fraction of v (`fe` easy, `fv` in the block), so its watts and
# distance streams record one effort. `twin` names the session a row records
# again, the same effort with another set of streams. The activity list, the
# streams, the logs and the ratings are all read from it, into a scratch
# database whose rows the mock serves as files. A recording whose sessions
# are not built from `sess` alone (the pool swims) writes their streams and
# laps itself, and patches each one's listing (`list_patch_fx`, merged into
# the listing's JSON) with what its streams and laps fix.
#
# A session's key in `sess` and in every fixture table is small, since the
# recordings compute with it; the id Strava serves for it, everywhere the
# mock names an activity (the listing, the stream, route and laps files, a
# lap's activity, a log and a rating), is that key plus `id_base`, 2^53.
# Strava may send any 64-bit id, and past 2^53 a 64-bit float holds only the
# even integers, so a float anywhere on an id's path stores every other
# session under the wrong id. The checks in tools/fake-athletes.sh read the
# athlete's database through the same offset.
#
# JSON a subquery returns is wrapped in json() where another JSON function
# takes it, `json((SELECT json_group_array(...) ...))`: SQLite keeps a
# value's JSON type across a subquery in some releases and not in others
# (3.55 does not), and without it the array or the boolean is written as a
# quoted string.

E2eAthleteSql :: [].{
	# A hard block is held at the power a maximal effort of its length holds,
	# by Monod and Scherrer's two-parameter critical power model, P(t) = CP +
	# W'/t, scaled so a 20-minute block holds the session's threshold power
	# exactly: its fraction of that power (sess_x's `fp`) is 1 + wprime_s *
	# (1/t - 1/1200), where wprime_s is W' as seconds of the 20-minute power.
	# An erg row rows that fraction at the cube root of the same fraction of
	# its threshold speed (`fv`), as Concept2's formula gives. The size of W'
	# is an assumption a real athlete's tested curve confirms or corrects; the
	# curve check holds each trained shape's fitted W' to within half of it,
	# reading it from the fixture's `wprime_fx`.
	wprime_s : Str
	wprime_s = "80"

	# the tables and the view every spec's steps write into and read
	prelude : Str
	prelude =
		\\CREATE TABLE sess (id INTEGER PRIMARY KEY, sport TEXT, day TEXT, secs INTEGER, cruise REAL, hr INTEGER, p REAL, v REAL, kind TEXT, hard_s INTEGER, reps INTEGER NOT NULL DEFAULT 1, rec INTEGER NOT NULL DEFAULT 0, stopped INTEGER NOT NULL DEFAULT 0, est_w REAL, hro INTEGER NOT NULL DEFAULT 0, trn INTEGER, c2 INTEGER NOT NULL DEFAULT 0, twin INTEGER);
		\\CREATE TABLE stops_fx (id INTEGER, j INTEGER, at_m INTEGER, dur INTEGER, start_e INTEGER, PRIMARY KEY (id, j));
		\\CREATE VIEW sess_x AS
		\\SELECT *, CASE kind WHEN 'hard' THEN hard_s WHEN 'moderate' THEN secs / 2 ELSE 0 END AS l,
		\\       CASE kind WHEN 'hard' THEN 174 ELSE 152 END + hro AS hb,
		\\       128 + hro AS he,
		\\       CASE kind WHEN 'hard' THEN 1.0 + ${wprime_s} * (1.0 / hard_s - 1.0 / 1200) ELSE 0.8 END AS fp,
		\\       CASE WHEN kind = 'hard' AND c2 = 1 THEN pow(1.0 + ${wprime_s} * (1.0 / hard_s - 1.0 / 1200), 1.0 / 3) WHEN kind = 'hard' THEN 1.0 WHEN c2 = 1 THEN 0.928318 ELSE 0.85 END AS fv,
		\\       CASE WHEN c2 = 1 THEN 0.843433 ELSE 0.68 END AS fe
		\\FROM sess;
		\\CREATE TABLE streams_fx (id INTEGER PRIMARY KEY, body TEXT);
		\\CREATE TABLE logs_fx (id INTEGER PRIMARY KEY, body TEXT);
		\\CREATE TABLE notes_fx (id INTEGER PRIMARY KEY, description TEXT);
		\\CREATE TABLE rates_fx (id INTEGER PRIMARY KEY, rpe INTEGER);
		\\CREATE TABLE strava_rates_fx (id INTEGER PRIMARY KEY, pe REAL, prefer INTEGER);
		\\CREATE TABLE laps_fx (id INTEGER PRIMARY KEY, body TEXT);
		\\CREATE TABLE list_patch_fx (id INTEGER PRIMARY KEY, patch TEXT);
		\\CREATE TABLE erg_k_fx (k REAL);
		\\CREATE TABLE plans_fx (ord INTEGER PRIMARY KEY, day TEXT, intent TEXT NOT NULL, detail TEXT NOT NULL, rationale TEXT NOT NULL, target TEXT NOT NULL, status TEXT NOT NULL, act INTEGER, reason TEXT NOT NULL);
		\\CREATE TABLE id_base (v INTEGER NOT NULL);
		\\INSERT INTO id_base (v) VALUES (9007199254740992);

	# the table the curve check reads W' from
	wprime_table : Str
	wprime_table = "CREATE TABLE wprime_fx (s INTEGER NOT NULL); INSERT INTO wprime_fx (s) VALUES (${wprime_s});"

	# The kind of a session and its hard seconds, by a key (its id unless
	# given). Every trained athlete but flat trains the way most athletes do,
	# the `mixed` mode: a session is one of three kinds, picked from its key,
	# a quarter hard, with a 5- to 20-minute block after a 10-minute warm-up
	# (every other hard session holds the full 20, so a 60-day window always
	# finds a threshold), an eighth moderate, with half the session in zone 3,
	# and the rest easy throughout. `sparse` is a sport trained every week or
	# two, whose every other session is a twenty-minute effort, so each 60-day
	# window still finds a threshold; `sparse-varied` is `sparse` for a sport
	# trained often enough that every other hard session may be a 5- or
	# 10-minute block instead, alternately, while a twenty-minute one still
	# falls inside every 60 days (rich's rides, one every 11 days, hold one
	# every 44), so its curve has a best of each length to fit; `hard` makes
	# every session a twenty-minute effort, and `easy` every session easy
	# throughout.
	#
	# Easy is heart rate 128 (zone 2), 60% of threshold power and 68% of
	# threshold speed; moderate 152 (zone 3), 80% and 85%; hard 174 (zone 5),
	# 100% of threshold speed and, in power, what a maximal effort of the
	# block's length holds (wprime_s), which is threshold power over 20
	# minutes and more over a shorter block, against the zones every athlete
	# but the beginner and the walker sets (sess_x in the prelude). An erg row
	# (`c2`) rows each of those powers at the speed Concept2's formula gives
	# it, 84.3% and 92.8% of threshold speed easy and moderate. A session's
	# `hro` moves its every heart rate by that many beats, for a sport whose
	# heart rate sits at another height for the same effort.
	kind_of : Str, Str -> Str
	kind_of = |mode, k|
		match mode {
			"hard" => "'hard'"
			"easy" => "'easy'"
			"sparse" => "CASE WHEN (${k}) % 2 = 0 THEN 'hard' WHEN (${k}) % 4 = 1 THEN 'moderate' ELSE 'easy' END"
			"sparse-varied" => "CASE WHEN (${k}) % 2 = 0 THEN 'hard' WHEN (${k}) % 4 = 1 THEN 'moderate' ELSE 'easy' END"
			_ => "CASE WHEN (${k}) % 4 = 0 THEN 'hard' WHEN (${k}) % 8 = 2 THEN 'moderate' ELSE 'easy' END"
		}

	hard_of : Str, Str -> Str
	hard_of = |mode, k|
		match mode {
			"mixed" => "CASE WHEN ((${k}) / 4) % 2 = 0 THEN 1200 ELSE 300 + (((${k}) / 8) % 3) * 300 END"
			"sparse-varied" => "CASE WHEN ((${k}) / 2) % 2 = 0 THEN 1200 ELSE 300 + (((${k}) / 4) % 2) * 300 END"
			_ => "1200"
		}

	# the modes kind_of reads
	modes : List(Str)
	modes = ["mixed", "sparse", "sparse-varied", "hard", "easy"]

	# A session lasts 30 to 120 minutes, in 15-minute steps, drawn from its id.
	secs_of : Str
	secs_of = "1800 + ((id * 37) % 7) * 900"

	# Adds `n` sessions of one sport, one every `step` days, the newest `from`
	# days ago, ids counting up from `id0`: `cruise` in m/s (NULL for no
	# distance), `hr` 1 for a heart rate, `p` and `v` the threshold power and
	# speed as SQL over `i` (0 is the newest; NULL for none), `mode` one of
	# `modes`.
	series : { id0 : Str, sport : Str, n : Str, from : Str, step : Str, cruise : Str, hr : Str, p : Str, v : Str, mode : Str } -> Str
	series = |s| {
		kind = kind_of(s.mode, "id")
		hard = hard_of(s.mode, "id")
		"WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < ${s.n}),\nx AS (SELECT i, ${s.id0} + i AS id FROM k)\nINSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)\nSELECT id, '${s.sport}', date('now', '-' || (${s.from} + i * ${s.step}) || ' days'), ${secs_of}, ${s.cruise}, ${s.hr}, ${s.p}, ${s.v}, ${kind}, ${hard} FROM x;"
	}

	# Adds one session on a day expression, of a kind given outright.
	one : { id : Str, sport : Str, day : Str, secs : Str, cruise : Str, hr : Str, p : Str, v : Str, kind : Str, hard_s : Str } -> Str
	one = |s| "INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s) VALUES (${s.id}, '${s.sport}', ${s.day}, ${s.secs}, ${s.cruise}, ${s.hr}, ${s.p}, ${s.v}, '${s.kind}', ${s.hard_s});"

	# the distance, in metres, a session with threshold speed v has covered
	# after t moving seconds: easy before and after the block, the block's own
	# pace through it, and through each repeat after the first, `rec` easy
	# seconds apart
	dist_at : Str -> Str
	dist_at = |t| {
		later = List.fold(
			["1", "2", "3", "4"],
			"",
			|acc, k| "${acc} + CASE WHEN reps > ${k} THEN MIN(MAX(${t} - 600 - ${k} * (l + rec), 0), l) ELSE 0 END",
		)
		"(fe * v * MIN(${t}, 600) + fv * v * MIN(MAX(${t} - 600, 0), l) + fe * v * MAX(${t} - 600 - l, 0) + (fv - fe) * v * (0${later}))"
	}

	# Writes what the mock serves for the shape into the directory `dir`: the
	# activity list, newest first, as Strava pages it (100 to a page), with
	# each field Strava sends only when the session has it and each listing
	# patched by its row in `list_patch_fx`; every stream body; every laps
	# body; the lifting logs as one list of the connector's workouts; and the
	# ratings, one "id rpe" per line.
	#
	# SummaryActivity in Strava's API reference types `id` as a 64-bit integer
	# and `id_str` as the same id in a string; each row carries both, as Strava
	# sends them, and stride reads `id_str`. It types `trainer` as a boolean
	# ("recorded on a training machine"), `device_watts` as a boolean ("false
	# if estimated") and `workout_type` as an integer, which its list sample
	# sends as null. A session's `trn` sets its flag: 1 on a machine, 0 not,
	# and -1 leaves the field out of the listing, which stride reads as
	# unknown, the state of a session it holds no flag for; with no `trn` an
	# erg row and a virtual ride are on a machine and every other session is
	# not. A ride with a power meter says device_watts true and one with
	# Strava's estimate false; a hard run carries workout type 3 and a hard
	# ride 12, and every other session null. The reference lists no workout
	# type codes: 3 and 12 are assumed to be a run and a ride tagged as a
	# workout, an assumption a real response confirms or corrects.
	export_strava : Str -> Str
	export_strava = |dir| {
		dist = dist_at("secs")
		\\CREATE TABLE list_fx AS
		\\WITH a AS (
		\\  SELECT id, day, json_object('id', id + (SELECT v FROM id_base), 'id_str', CAST(id + (SELECT v FROM id_base) AS TEXT), 'name', sport || ' session ' || id, 'sport_type', sport,
		\\           'start_date', day || 'T07:30:00Z', 'start_date_local', day || 'T07:30:00Z',
		\\           'moving_time', secs, 'elapsed_time', secs + stopped,
		\\           'distance', CASE WHEN v IS NOT NULL THEN ROUND(${dist}, 1) WHEN cruise IS NOT NULL THEN ROUND(secs * cruise, 1) ELSE 0.0 END,
		\\           'total_elevation_gain', 0.0,
		\\           'trainer', json(CASE COALESCE(trn, CASE WHEN sport IN ('Rowing', 'VirtualRide') THEN 1 ELSE 0 END) WHEN 1 THEN 'true' ELSE 'false' END),
		\\           'workout_type', CASE WHEN kind = 'hard' AND sport = 'Run' THEN 3 WHEN kind = 'hard' AND sport IN ('Ride', 'VirtualRide') THEN 12 END) AS j,
		\\         CASE WHEN hr = 1 THEN ROUND((1.0 * he * (secs - l) + hb * l) / secs, 1) END AS ahr,
		\\         CASE WHEN hr = 1 THEN CASE WHEN l > 0 THEN hb ELSE he + 7 END END AS mhr,
		\\         CASE WHEN p IS NOT NULL THEN ROUND(p * (0.6 * (secs - l) + fp * l) / secs, 1) END AS aw,
		\\         est_w, trn
		\\  FROM sess_x),
		\\b AS (
		\\  SELECT id, day, trn,
		\\         CASE WHEN aw IS NOT NULL THEN json_set(j2, '$.average_watts', aw, '$.weighted_average_watts', ROUND(aw * 1.05, 1), '$.device_watts', json('true'))
		\\              WHEN est_w IS NOT NULL THEN json_set(j2, '$.average_watts', est_w, '$.device_watts', json('false'))
		\\              ELSE j2 END AS j
		\\  FROM (SELECT id, day, aw, est_w, trn, CASE WHEN ahr IS NULL THEN j ELSE json_set(j, '$.average_heartrate', ahr, '$.max_heartrate', mhr + 0.0) END AS j2 FROM a))
		\\SELECT id, day, CASE WHEN trn = -1 THEN json_remove(j, '$.trainer') ELSE j END AS j FROM b;
		\\UPDATE list_fx SET j = json_patch(j, (SELECT patch FROM list_patch_fx p WHERE p.id = list_fx.id)) WHERE id IN (SELECT id FROM list_patch_fx);
		\\WITH r AS (SELECT (row_number() OVER (ORDER BY day DESC, id DESC) - 1) / 100 + 1 AS page, row_number() OVER (ORDER BY day DESC, id DESC) AS ord, j FROM list_fx)
		\\SELECT writefile('${dir}/page-' || page || '.json', (SELECT json_group_array(json(j)) FROM (SELECT j FROM r r2 WHERE r2.page = r1.page ORDER BY ord)))
		\\FROM (SELECT DISTINCT page FROM r) r1;
		\\SELECT writefile('${dir}/streams/' || (id + (SELECT v FROM id_base)) || '.json', body) FROM streams_fx;
		\\SELECT writefile('${dir}/laps/' || (id + (SELECT v FROM id_base)) || '.json', (SELECT json_group_array(json_set(lap.value, '$.activity.id', laps_fx.id + (SELECT v FROM id_base))) FROM (SELECT value FROM json_each(laps_fx.body) ORDER BY key) lap)) FROM laps_fx;
		\\SELECT writefile('${dir}/logs.json', (SELECT json_group_array(json(body)) FROM (SELECT json_set(body, '$.activity_id', CAST(id + (SELECT v FROM id_base) AS TEXT)) AS body FROM logs_fx ORDER BY id))) WHERE EXISTS (SELECT 1 FROM logs_fx);
		\\SELECT writefile('${dir}/detail/' || (id + (SELECT v FROM id_base)) || '.json', json_object('id', id + (SELECT v FROM id_base), 'description', (SELECT n.description FROM notes_fx n WHERE n.id = u.id), 'perceived_exertion', (SELECT r.pe FROM strava_rates_fx r WHERE r.id = u.id), 'prefer_perceived_exertion', json((SELECT CASE r.prefer WHEN 1 THEN 'true' WHEN 0 THEN 'false' END FROM strava_rates_fx r WHERE r.id = u.id)))) FROM (SELECT id FROM notes_fx UNION SELECT id FROM strava_rates_fx) u;
		\\SELECT writefile('${dir}/rates.txt', (SELECT group_concat((id + (SELECT v FROM id_base)) || ' ' || rpe, char(10)) || char(10) FROM rates_fx)) WHERE EXISTS (SELECT 1 FROM rates_fx);
		\\SELECT writefile('${dir}/plans.json', (SELECT json_group_array(json_object('day', day, 'intent', intent, 'detail', detail, 'rationale', rationale, 'target', target, 'status', status, 'activity', CASE WHEN act IS NULL THEN '' ELSE CAST(act + (SELECT v FROM id_base) AS TEXT) END, 'reason', reason)) FROM (SELECT * FROM plans_fx ORDER BY ord))) WHERE EXISTS (SELECT 1 FROM plans_fx);
	}

	# A planned session, as the athlete or the coach writes one with `stride
	# plan add`, in the order the spec lists them: its day as SQL, its intent,
	# its prescription, its rationale and its target ('' for none), and how it
	# ended. A done session is planned on the day of the session of `sess`
	# named by `act` and completed with it; a session `act` names that `sess`
	# lacks leaves the day NULL, which tools/fake-athletes.sh refuses. A
	# skipped one carries the reason given.
	plan : { day : Str, intent : Str, detail : Str, rationale : Str, target : Str, status : Str, act : Str, reason : Str } -> Str
	plan = |p| {
		lit = |s| "'${Str.replace_each(s, "'", "''")}'"
		"INSERT INTO plans_fx (day, intent, detail, rationale, target, status, act, reason) VALUES (${p.day}, ${lit(p.intent)}, ${lit(p.detail)}, ${lit(p.rationale)}, ${lit(p.target)}, ${lit(p.status)}, ${p.act}, ${lit(p.reason)});"
	}

	# A 1 Hz stream over the whole of every session the WHERE clause (over
	# sess) picks, as Strava keys it by type: power, heart rate and distance,
	# each easy outside the session's block and at the block's own level
	# through it, and the moving flag, grade and cadence where `kinds` names
	# them. `hrlag` in place of `hr` gives a heart rate that trails the
	# effort, closing on each new level with a 30-second time constant, so it
	# stands within 5% of the gap after 90 s: an assumption standing for
	# heart-rate kinetics at the start and end of a block, which a real
	# recording confirms or corrects. The reference's stream models give the
	# shapes: MovingStream is booleans, SmoothGradeStream floats in percent,
	# CadenceStream integers in rotations per minute. The values are
	# assumptions a real response confirms or corrects: a session with no stop
	# is moving throughout, every shape is flat (no elevation gain), so its
	# grade is 0, an altitude stream (`alt`) is a GPS's reading of flat
	# ground or water, swinging 1.5 m either way every 40 s with up to half a
	# metre of jitter, and cadence is 85 easy and 92 in the block for a ride's
	# pedalling, 22 and 28 for a row's strokes and 82 and 88 for a run's
	# steps per foot.
	#
	# An erg row's distance (`c2`) is the one its monitor records. Concept2's
	# Logbook API lists a row as strokes, each with its running time in tenths
	# of a second and its running distance in decimetres
	# (log.concept2.com/developers/documentation), so the distance steps once
	# a stroke, here every 2 or 3 s (24 a minute), holds between strokes and is
	# rounded to 0.1 m; each stroke's distance sits up to 0.2 m either way of
	# what the second's watts give, an assumption a real row's stroke data
	# confirms or corrects. One real history's erg rows read watts 1.079 to
	# 1.112 times Concept2's formula at their distance's pace over 30-second
	# stretches (the 10th and 90th percentiles), so a row's watts and distance
	# streams never agree second by second.
	streams : Str, List(Str) -> Str
	streams = |cond, kinds| {
		inblock = "t >= 600 AND t < 600 + l"
		wants = |k| List.contains(kinds, k)
		watts = if (wants("watts")) ", 'watts', json_object('data', json_group_array(CAST(CASE WHEN ${inblock} THEN p * fp ELSE p * 0.6 END AS INTEGER)))" else ""
		heart =
			if wants("hrlag") {
				", 'heartrate', json_object('data', json_group_array(CAST(ROUND(CASE WHEN ${inblock} THEN hb - (hb - he) * exp(-(t - 600) / 30.0) WHEN l > 0 AND t >= 600 + l THEN he + (hb - he) * exp(-(t - 600 - l) / 30.0) ELSE he END) AS INTEGER)))"
			} else if wants("hr") {
				", 'heartrate', json_object('data', json_group_array(CASE WHEN ${inblock} THEN hb ELSE he END))"
			} else {
				""
			}
		stroke = "((5 * (2 * t / 5) + 1) / 2)"
		stroke_err = "CASE WHEN 2 * t / 5 = 0 THEN 0 ELSE ((((id * 7919 + (2 * t / 5) * 104729 + 12345) * 2654435761) % 4294967296) >> 22) % 5 * 0.1 - 0.2 END"
		d_stroke = dist_at(stroke)
		d_t = dist_at("t")
		dist = if (wants("dist")) ", 'distance', json_object('data', json_group_array(CASE WHEN c2 = 1 THEN ROUND(${d_stroke} + ${stroke_err}, 1) ELSE ROUND(${d_t}, 1) END))" else ""
		moving = if (wants("moving")) ", 'moving', json_object('data', json_group_array(json('true')))" else ""
		alt = if (wants("alt")) ", 'altitude', json_object('data', json_group_array(ROUND(1.5 - ABS(t % 40 - 20) * 0.15 + ((((id * 7919 + t * 104729 + 12345) * 2654435761) % 4294967296) >> 22) % 11 * 0.1 - 0.5, 2)))" else ""
		grade = if (wants("grade")) ", 'grade_smooth', json_object('data', json_group_array(0.0))" else ""
		cadence = if (wants("cadence")) ", 'cadence', json_object('data', json_group_array(CASE sport WHEN 'Rowing' THEN CASE WHEN ${inblock} THEN 28 ELSE 22 END WHEN 'Run' THEN CASE WHEN ${inblock} THEN 88 ELSE 82 END ELSE CASE WHEN ${inblock} THEN 92 ELSE 85 END END))" else ""
		fields = Str.join_with([watts, heart, dist, moving, alt, grade, cadence], "")
		"WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < (SELECT MAX(secs) FROM sess))\nINSERT OR REPLACE INTO streams_fx (id, body)\nSELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t))${fields})\n              FROM (SELECT t, x.id AS id, x.sport AS sport, x.p AS p, x.v AS v, x.l AS l, x.hb AS hb, x.he AS he, x.fp AS fp, x.fv AS fv, x.fe AS fe, x.reps AS reps, x.rec AS rec, x.c2 AS c2 FROM s WHERE t < x.secs ORDER BY t))\nFROM sess_x x WHERE ${cond};"
	}

	# the stream kinds `streams` writes
	stream_kinds : List(Str)
	stream_kinds = ["watts", "hr", "hrlag", "dist", "moving", "alt", "grade", "cadence"]

	# A distance stream for every session the WHERE clause (over sess) picks,
	# as a phone's GPS records one: a sample every 1 to 3 seconds, the
	# distance in whole steps of 7 m, so a sample that comes before the next
	# step repeats the last distance (about a quarter of them, as a watch's
	# do), and four stops of 5 to 40 seconds (lights, turns) spread over the
	# session, each adding its seconds to the session's elapsed time. The
	# first and third stops are recorded, the distance standing still while
	# the samples go on; the second and fourth are paused, with no sample
	# inside them. The spacing and the stops are drawn from the session's id
	# and the sample's index, so a build is the same stream every time. The
	# moving flag is false on the samples inside a recorded stop and true on
	# every other, and the grade is 0 on a flat course, assumptions about how
	# Strava fills those streams that a real response confirms or corrects; a
	# phone records no cadence.
	gps_streams : Str -> Str
	gps_streams = |cond| {
		hash = "(((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296)"
		dist = dist_at("t")
		\\CREATE TABLE IF NOT EXISTS gps_fx (id INTEGER, i INTEGER, e INTEGER, d REAL, PRIMARY KEY (id, i));
		\\WITH RECURSIVE j(j) AS (SELECT 0 UNION ALL SELECT j + 1 FROM j WHERE j < 3),
		\\st AS (SELECT id, j, (j + 1) * secs / 5 + ((id * 37 + j * 11) % 121) - 60 AS at_m, 5 + ((id * 7 + j * 13) % 36) AS dur FROM sess, j WHERE ${cond})
		\\INSERT INTO stops_fx (id, j, at_m, dur, start_e)
		\\SELECT id, j, at_m, dur, at_m + COALESCE(SUM(dur) OVER (PARTITION BY id ORDER BY j ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) FROM st;
		\\UPDATE sess SET stopped = (SELECT SUM(dur) FROM stops_fx f WHERE f.id = sess.id) WHERE id IN (SELECT id FROM stops_fx);
		\\WITH RECURSIVE g(id, i, e, last) AS (
		\\  SELECT id, 0, 0, secs + stopped FROM sess WHERE ${cond}
		\\  UNION ALL
		\\  SELECT id, i + 1, MIN(e + 1 + (${hash} >> 20) % 3, last), last FROM g WHERE e < last),
		\\m AS (SELECT g.id, g.i, g.e - (SELECT COALESCE(SUM(MIN(MAX(g.e - f.start_e, 0), f.dur)), 0) FROM stops_fx f WHERE f.id = g.id) AS t, g.e FROM g),
		\\q AS (SELECT id, i, e, CAST(${dist} / 7.0 AS INTEGER) * 7.0 AS q
		\\      FROM (SELECT m.*, x.v AS v, x.fv AS fv, x.fe AS fe, x.l AS l, x.reps AS reps, x.rec AS rec FROM m JOIN sess_x x ON x.id = m.id))
		\\INSERT INTO gps_fx (id, i, e, d)
		\\SELECT id, i, e, q FROM q
		\\WHERE NOT EXISTS (SELECT 1 FROM stops_fx f WHERE f.id = q.id AND f.j % 2 = 1 AND q.e > f.start_e AND q.e < f.start_e + f.dur);
		\\INSERT OR REPLACE INTO streams_fx (id, body)
		\\SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(e)), 'distance', json_object('data', json_group_array(d)),
		\\                                 'moving', json_object('data', json_group_array(json(mv))), 'grade_smooth', json_object('data', json_group_array(0.0)))
		\\              FROM (SELECT e, d, CASE WHEN EXISTS (SELECT 1 FROM stops_fx f WHERE f.id = g.id AND f.j % 2 = 0 AND g.e > f.start_e AND g.e < f.start_e + f.dur) THEN 'false' ELSE 'true' END AS mv
		\\                    FROM gps_fx g WHERE g.id = x.id ORDER BY i))
		\\FROM sess x WHERE ${cond};
	}

	# A strength log for an activity, as Strava's connector writes it: each
	# set spec "name:kg:reps" is three sets of that exercise.
	log : Str, List(Str) -> Str
	log = |aid, specs| {
		sets = List.map(
			specs,
			|spec| {
				parts = Str.split_on(spec, ":")
				name = List.get(parts, 0).ok_or("")
				kg = List.get(parts, 1).ok_or("")
				reps = List.get(parts, 2).ok_or("")
				one_set = "{\"exercise_name\":\"${name}\",\"weight\":{\"value\":\"${kg} kg\",\"unit\":\"Volume\"},\"reps\":{\"value\":\"${reps}\",\"unit\":\"Steps\"}}"
				"${one_set},${one_set},${one_set}"
			},
		)
		joined = Str.join_with(sets, ",")
		"INSERT OR REPLACE INTO logs_fx (id, body) VALUES (${aid}, '{\"activity_id\":\"${aid}\",\"exercise_sets\":[${joined}]}');"
	}

	# Logs every lifting session of a series, the weights rising by `rise` kg a
	# session from the oldest (0 keeps them flat), each session a full body day.
	logs : I64, I64, I64 -> Str
	logs = |id0, n, rise| {
		lines = List.map(
			ints(n),
			|i| {
				# i 0 is the newest, so the oldest lifts the least
				up = (n - 1 - i) * rise
				log(
					I64.to_str(id0 + i),
					[
						"Back Squat:${I64.to_str(60 + up)}:5",
						"Romanian Deadlift:${I64.to_str(50 + up)}:8",
						"Bench Press:${I64.to_str(40 + up // 2)}:6",
						"Pull Up:0:8",
					],
				)
			},
		)
		Str.join_with(lines, "\n")
	}

	# Pastes a strength app's share summary into the description of `n`
	# sessions from id `id0` (0 the newest), as an athlete does who logs
	# classes in Peloton's strength app: an exercise line, then a set line
	# `S × R • W lbs`, with `reps/side` and `lbs/side` for single-side work and
	# `sec/side` for a hold, the grammar src/strength/Peloton.roc pins with the
	# app's own pastes (its `sample` and expects). Each class holds lunges at 8 a
	# side with the dumbbell stepping up 5 lb every eighth class, rows at 12 a
	# side (past the 10 reps an estimate is reliable to), swings at 15 (past
	# the 12-rep ceiling) and a weighted plank held 30 s a side.
	pastes : Str, Str -> Str
	pastes = |id0, n|
		\\WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < ${n})
		\\INSERT OR REPLACE INTO notes_fx (id, description)
		\\SELECT ${id0} + i, 'Block 1' || char(10) || 'Dumbbell Reverse Lunge' || char(10) || '3 × 8 reps/side • ' || (20 + ((${n} - 1 - i) / 8) * 5) || ' lbs/side'
		\\  || char(10) || 'Dumbbell Iso Wide Grip Row' || char(10) || '3 × 12 reps/side • 30 lbs/side'
		\\  || char(10) || 'Block 2' || char(10) || 'Kettlebell Swing' || char(10) || '3 × 15 • 35 lbs'
		\\  || char(10) || 'Weighted Plank' || char(10) || '3 × 30 sec/side • 20 lbs'
		\\FROM k;

	# rates every session the WHERE clause (over sess) picks by `rpe`, SQL over
	# sess: by default its kind, easy 4, moderate 6, hard 8
	rate : Str, Str -> Str
	rate = |cond, rpe| "INSERT OR REPLACE INTO rates_fx (id, rpe) SELECT id, ${rpe} FROM sess WHERE ${cond};"

	rate_by_kind : Str
	rate_by_kind = "CASE kind WHEN 'hard' THEN 8 WHEN 'moderate' THEN 6 ELSE 4 END"

	# ── the recording habits ──────────────────────────────────────────────
	# Each is SQL a spec runs over its own sessions after building their
	# streams, so a session carries the habit as Strava serves it: its
	# streams, and its listing patched with what they fix (`list_patch_fx`).

	# Two classes in one recording, for every ride the WHERE clause (over sess)
	# picks, whose stream holds watts, heart rate, distance, the moving flag and
	# cadence one sample a second: the ride runs on into a second class of 45
	# or 60 minutes, as an indoor bike's classes are, at 75% of the first
	# class's easy watts. Between the two the rider stands for a minute
	# choosing it, at 0 W and 0 rpm with the moving flag false and the heart
	# rate falling 10 beats, and in the second class the heart rate is back at
	# the first class's last level within three minutes and holds there. One
	# real ride recorded that way, two endurance classes back to back, held
	# 197 W at 141 bpm over its first half and 151 W at 147 bpm over its
	# second; the levels here are assumptions in that ride's shape, which other
	# real rides confirm or correct. The bike's virtual distance runs on at
	# 0.9 of the first class's easy speed, the cube root of the watts' 75%.
	two_classes : Str -> Str
	two_classes = |cond|
		\\CREATE TABLE class2_fx AS
		\\WITH RECURSIVE s(k) AS (SELECT 0 UNION ALL SELECT k + 1 FROM s WHERE k + 1 < 3600),
		\\x AS (SELECT x.id, x.secs, x.p, x.v, x.fe, CASE WHEN (x.id / 2) % 2 = 0 THEN 2700 ELSE 3600 END AS c2s,
		\\             json_extract(f.body, '$.distance.data[#-1]') AS d_end, json_extract(f.body, '$.heartrate.data[#-1]') AS hr_end
		\\      FROM sess_x x JOIN streams_fx f ON f.id = x.id WHERE x.id IN (SELECT id FROM sess WHERE ${cond}))
		\\SELECT x.id, s.k, x.secs + s.k AS t, CASE WHEN s.k < 60 THEN 'false' ELSE 'true' END AS mv,
		\\       CASE WHEN s.k < 60 THEN 0 ELSE CAST(x.p * 0.6 * 0.75 AS INTEGER) END AS w,
		\\       CAST(ROUND(CASE WHEN s.k < 60 THEN x.hr_end - 10.0 * s.k / 60 WHEN s.k < 240 THEN x.hr_end - 10 + 10.0 * (s.k - 60) / 180 ELSE x.hr_end END) AS INTEGER) AS hr,
		\\       CASE WHEN s.k < 60 THEN 0 ELSE 80 END AS cad,
		\\       ROUND(x.d_end + MAX(s.k - 59, 0) * 0.9 * x.fe * x.v, 1) AS d
		\\FROM x JOIN s ON s.k < x.c2s;
		\\CREATE INDEX class2_by_id ON class2_fx (id, k);
		\\UPDATE streams_fx SET body = json_set(body,
		\\  '$.time.data', json((SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '$.time.data') UNION ALL SELECT 1000000 + k, t FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o))),
		\\  '$.watts.data', json((SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '$.watts.data') UNION ALL SELECT 1000000 + k, w FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o))),
		\\  '$.heartrate.data', json((SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '$.heartrate.data') UNION ALL SELECT 1000000 + k, hr FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o))),
		\\  '$.distance.data', json((SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '$.distance.data') UNION ALL SELECT 1000000 + k, d FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o))),
		\\  '$.cadence.data', json((SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '$.cadence.data') UNION ALL SELECT 1000000 + k, cad FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o))),
		\\  '$.moving.data', json((SELECT json_group_array(json(v)) FROM (SELECT CAST(key AS INTEGER) AS o, CASE type WHEN 'true' THEN 'true' ELSE 'false' END AS v FROM json_each(streams_fx.body, '$.moving.data') UNION ALL SELECT 1000000 + k, mv FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o))))
		\\WHERE id IN (SELECT id FROM class2_fx);
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT f.id, json_object('elapsed_time', json_extract(f.body, '$.time.data[#-1]') + 1, 'moving_time', mt, 'distance', json_extract(f.body, '$.distance.data[#-1]'),
		\\                         'average_watts', ROUND(1.0 * sw / mt, 1), 'weighted_average_watts', ROUND(1.05 * sw / mt, 1), 'average_heartrate', ahr)
		\\FROM (SELECT f.id, f.body, (SELECT COUNT(*) FROM json_each(f.body, '$.moving.data') WHERE type = 'true') AS mt,
		\\             (SELECT SUM(value) FROM json_each(f.body, '$.watts.data')) AS sw,
		\\             (SELECT ROUND(AVG(value), 1) FROM json_each(f.body, '$.heartrate.data')) AS ahr
		\\      FROM streams_fx f WHERE f.id IN (SELECT id FROM class2_fx)) f;

	# A chest strap's lost samples, for the sessions gps_runs records: on every
	# session the first WHERE clause (over sess) picks, a strap that starts late,
	# reading nothing for its first 2 to 6 minutes; on every one the second
	# picks, three dropouts of 20 to 90 seconds spread over the session. A strap
	# reads through the skin's moisture at its electrodes, which its makers say
	# to wet before a session, and loses contact when the strap shifts, so a
	# dry start and a few lost stretches are common on a real history. A sample
	# the strap did not deliver reads 0 bpm in the stream: an assumption about
	# how Strava fills a heart-rate stream across a lost sample, which a real
	# response confirms or corrects. The listing's average heart rate is over
	# the samples the strap delivered.
	hr_gaps : Str, Str -> Str
	hr_gaps = |late, drops|
		\\CREATE TABLE IF NOT EXISTS hrgap_fx (id INTEGER, s0 INTEGER, s1 INTEGER);
		\\INSERT INTO hrgap_fx (id, s0, s1) SELECT id, 0, 120 + ((id * 13) % 5) * 60 FROM sess WHERE ${late};
		\\WITH RECURSIVE j(j) AS (SELECT 0 UNION ALL SELECT j + 1 FROM j WHERE j < 2),
		\\g AS (SELECT id, (j + 1) * secs / 4 + ((id * 37 + j * 11) % 121) - 60 AS s0, 20 + ((id * 7 + j * 13) % 71) AS dur FROM sess, j WHERE ${drops})
		\\INSERT INTO hrgap_fx (id, s0, s1) SELECT id, s0, s0 + dur FROM g;

	# Runs a watch records by GPS, for every session the WHERE clause (over
	# sess) picks: a sample every 1 to 3 seconds and the distance in whole steps
	# of 7 m, so a sample that comes before the next step repeats the last
	# distance, as gps_streams records a phone's, with no stop; the heart rate
	# where the session has one, less what hr_gaps lost, and the cadence, grade
	# and moving flag `streams` gives a run. The spacing is drawn from the
	# session's id and the sample's index, so a build is the same stream every
	# time. The listing's distance is the stream's last.
	gps_runs : Str -> Str
	gps_runs = |cond| {
		h = "(((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296)"
		dist = dist_at("t")
		\\CREATE TABLE IF NOT EXISTS hrgap_fx (id INTEGER, s0 INTEGER, s1 INTEGER);
		\\CREATE TABLE IF NOT EXISTS gpsrun_fx (id INTEGER, i INTEGER, t INTEGER, d REAL, hr INTEGER, cad INTEGER, PRIMARY KEY (id, i));
		\\WITH RECURSIVE g(id, i, e, last) AS (
		\\  SELECT id, 0, 0, secs - 1 FROM sess WHERE ${cond}
		\\  UNION ALL
		\\  SELECT id, i + 1, MIN(e + 1 + (${h} >> 20) % 3, last), last FROM g WHERE e < last),
		\\m AS (SELECT g.id, g.i, g.e AS t, x.v, x.fv, x.fe, x.l, x.reps, x.rec, x.hb, x.he, x.hr AS has_hr FROM g JOIN sess_x x ON x.id = g.id)
		\\INSERT INTO gpsrun_fx (id, i, t, d, hr, cad)
		\\SELECT id, i, t, CAST(${dist} / 7.0 AS INTEGER) * 7.0,
		\\       CASE WHEN has_hr = 0 THEN NULL
		\\            WHEN EXISTS (SELECT 1 FROM hrgap_fx z WHERE z.id = m.id AND m.t >= z.s0 AND m.t < z.s1) THEN 0
		\\            WHEN t >= 600 AND t < 600 + l THEN hb ELSE he END,
		\\       CASE WHEN t >= 600 AND t < 600 + l THEN 88 ELSE 82 END
		\\FROM m;
		\\INSERT OR REPLACE INTO streams_fx (id, body)
		\\SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(d)),
		\\                                 'moving', json_object('data', json_group_array(json('true'))), 'grade_smooth', json_object('data', json_group_array(0.0)),
		\\                                 'cadence', json_object('data', json_group_array(cad)))
		\\              FROM (SELECT t, d, cad FROM gpsrun_fx g WHERE g.id = x.id ORDER BY i))
		\\FROM sess x WHERE ${cond};
		\\UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', json((SELECT json_group_array(hr) FROM (SELECT hr FROM gpsrun_fx g WHERE g.id = streams_fx.id ORDER BY i)))))
		\\WHERE id IN (SELECT id FROM gpsrun_fx WHERE hr IS NOT NULL);
		\\INSERT INTO list_patch_fx (id, patch)
		\\SELECT id, json_object('distance', (SELECT d FROM gpsrun_fx g WHERE g.id = s.id ORDER BY i DESC LIMIT 1)) FROM sess s WHERE ${cond};
		\\UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate',
		\\  (SELECT ROUND(SUM(hr * dt) * 1.0 / SUM(dt), 1) FROM (SELECT hr, COALESCE(LEAD(t) OVER (ORDER BY i), t + 1) - t AS dt FROM gpsrun_fx g WHERE g.id = list_patch_fx.id) WHERE hr > 0))
		\\WHERE id IN (SELECT id FROM hrgap_fx) AND id IN (SELECT id FROM gpsrun_fx);
	}

	# [0, 1, .., n - 1]
	ints : I64 -> List(I64)
	ints = |n| ints_go(n, [])

	ints_go : I64, List(I64) -> List(I64)
	ints_go = |n, acc| if (n <= 0) acc else ints_go(n - 1, List.prepend(acc, n - 1))
}
