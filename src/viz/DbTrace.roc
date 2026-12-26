import core.Cadence
import core.Laps
import core.Series
import core.Sports
import core.Units
import core.WPrime
import rr.Cmd
import rr.Sqlite
import DbKit

DbTrace :: [].{
	# The session trace's queries, each beside its row decoder: the picker,
	# each channel's samples bucketed to the plot, the laps, splits and
	# blocks.

	Seg : { kind : Str, start_s : I64, dur_s : I64 }

	# How many sessions the picker offers. The bound is about how far back a
	# comparison can reach: a season's worth of sessions is what makes "the
	# same workout in the spring" a question the window can answer at all.
	# Every one is downsampled in the boot task, three queries per session,
	# so the bound is also that task's cost — linear in the count.
	trace_menu_limit : I64
	trace_menu_limit = 120

	# The sessions the picker offers, newest first. The gate is "carries a
	# stream this window can plot", NOT "has detected work blocks": the
	# detector finds no structure in a large share of real sessions, and a
	# ride held at one effort is still a ride worth looking at. Gating on
	# blocks would also hide any sport whose sessions rarely trip the detector.
	#
	# `chan` is decided per ROW by which stream that session actually carries,
	# preferring power, rather than guessed from the sport. Sports do not
	# divide cleanly: strength work carries heart rate and never watts, but a
	# run may carry either, and picking by sport draws an empty plot for
	# whichever sessions the guess gets wrong. `sport` still rides along, for
	# the picker's filter rather than for the channel, and `word` with it: the
	# sport type in plain words with its setting (session_word), so the
	# header names a hike, a treadmill run or an indoor ride as one.
	# A pace-family session carrying a distance stream plots PACE - what a
	# runner actually reads - even when it also carries heart rate; power
	# still outranks everything (a meter is the most direct measurement on
	# the chart). The family gate keeps rides off the pace channel: a ride's
	# distance stream is real but nobody reads a ride in min/km.
	# the families whose trace is pace when no power stream exists: every
	# family a pace target can be written for (Sports.pace_target_families),
	# as an SQL list, so adding a pace family there adds its trace here
	pace_trace_fams_sql : Str
	pace_trace_fams_sql = Str.join_with(List.map(Sports.pace_target_families, |f| "'${f}'"), ",")

	expect pace_trace_fams_sql == "'Run','Walk','Swim','Rowing'"

	trace_menu_from : Str
	trace_menu_from = "SELECT a.id AS id, CAST(substr(a.start_local, 1, 10) AS TEXT) AS day, CAST(COALESCE(a.name,'') AS TEXT) AS name, CAST(COALESCE(a.sport_family,'') AS TEXT) AS sport, CASE WHEN json_extract(st.raw_json,'$.watts.data') IS NOT NULL THEN '$.watts.data' WHEN a.sport_family IN (${pace_trace_fams_sql}) AND json_extract(st.raw_json,'$.distance.data') IS NOT NULL AND json_extract(st.raw_json,'$.time.data') IS NOT NULL THEN 'pace' ELSE '$.heartrate.data' END AS chan, CAST(COALESCE(a.sport_type,'') AS TEXT) AS stype, CAST(${Sports.session_setting_sql("a")} AS TEXT) AS setting FROM activities a JOIN streams st ON st.activity_id = a.id WHERE json_extract(st.raw_json,'$.watts.data') IS NOT NULL OR json_extract(st.raw_json,'$.heartrate.data') IS NOT NULL OR (a.sport_family IN (${pace_trace_fams_sql}) AND json_extract(st.raw_json,'$.distance.data') IS NOT NULL AND json_extract(st.raw_json,'$.time.data') IS NOT NULL)"

	trace_menu_q : Str
	trace_menu_q = "${trace_menu_from} ORDER BY a.start_local DESC LIMIT :lim"

	# one session's picker row, by the menu's own rule, whatever its age
	trace_one_q : Str
	trace_one_q = "SELECT id, day, name, sport, chan, stype, setting FROM (${trace_menu_from}) WHERE id = :id"

	watts_chan : Str
	watts_chan = "$.watts.data"

	hr_chan : Str
	hr_chan = "$.heartrate.data"

	# NOT a json path: the pace channel reads two arrays (time + distance)
	# and differences them, so the loader branches on this sentinel instead
	# of binding it into json_extract.
	pace_chan : Str
	pace_chan = "pace"

	# The y axis names what the chosen channel counts, so the label cannot
	# disagree with the samples underneath it. Pace speaks the sport's own
	# unit - per 100 m for a swim, per 500 m on the erg, the athlete's
	# kilometre or mile on foot - and the samples stay SI m/s, only the label
	# converts.
	trace_unit : Str, [Metric, Imperial], Str -> Str
	trace_unit = |chan, units, sport|
		if (chan == hr_chan) ("bpm")
		else if (chan == pace_chan) (if (fixed_pace_fam(sport)) (Str.concat("min", Sports.pace_unit(Sports.canonical(sport)).label)) else Units.pace_unit(units))
		else "W"

	# a family paced over a fixed distance in every unit culture (Sports
	# pace_label_for): the swim's 100 m and the erg's 500 m
	fixed_pace_fam : Str -> Bool
	fixed_pace_fam = |sport| {
		fam = Sports.canonical(sport)
		fam == "Swim" or fam == "Rowing"
	}

	swim_pace_unit : Str
	swim_pace_unit = Str.concat("min", Sports.pace_unit("Swim").label)

	# a split is one pace unit's distance: 100 m for a swim, 500 m on the
	# erg, the athlete's kilometre or mile on foot
	split_len_for : [Metric, Imperial], Str -> F64
	split_len_for = |units, sport|
		if (fixed_pace_fam(sport)) (I64.to_f64(Sports.pace_unit(Sports.canonical(sport)).dist_m)) else Units.split_len(units)

	expect split_len_for(Imperial, "Swim") == 100.0 and split_len_for(Metric, "VirtualRow") == 500.0 and split_len_for(Imperial, "TrailRun") == 1609.344

	expect trace_unit(watts_chan, Metric, "Ride") == "W"
	expect trace_unit(hr_chan, Imperial, "Run") == "bpm"
	expect trace_unit(pace_chan, Metric, "Run") == Units.pace_unit(Metric)
	expect trace_unit(pace_chan, Imperial, "TrailRun") == Units.pace_unit(Imperial)
	expect trace_unit(pace_chan, Imperial, "OpenWaterSwim") == "min/100m" and trace_unit(pace_chan, Metric, "Swim") == swim_pace_unit
	expect trace_unit(pace_chan, Imperial, "Rowing") == "min/500m"

	# the channel said as a word - for prose (the subtitle, a ghost refusal)
	# where a unit string would beg the units question prose does not have
	chan_name : Str -> Str
	chan_name = |chan|
		if (chan == hr_chan) ("heart rate") else if (chan == pace_chan) ("pace") else "power"

	expect chan_name(watts_chan) == "power"
	expect chan_name(hr_chan) == "heart rate"
	expect chan_name(pace_chan) == "pace"

	load_trace_ids! : Sqlite.Database => List({ id : I64, day : Str, name : Str, sport : Str, chan : Str, word : Str })
	load_trace_ids! = |db|
		match db.query!(trace_menu_q, [{ name: ":lim", value: Integer(trace_menu_limit) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(rows, trace_row)
		}

	trace_row : Sqlite.Row -> Try({ id : I64, day : Str, name : Str, sport : Str, chan : Str, word : Str }, Str)
	trace_row = |r| {
		i = r.i64("id") ? |_| "bad id"
		d = r.str("day") ? |_| "bad day"
		nm = r.str("name") ? |_| "bad name"
		sp = r.str("sport") ? |_| "bad sport"
		ch = r.str("chan") ? |_| "bad chan"
		ty = r.str("stype") ? |_| "bad sport type"
		st = r.str("setting") ? |_| "bad setting"
		# names pass through drawn, THEN the cap, which cuts what is drawn
		Ok({ id: i, day: d, name: DbKit.cap_name(DbKit.named(nm, sp)), sport: sp, chan: ch, word: session_word(ty, st) })
	}

	# A session's sport type in plain words with its setting, as the trace's
	# header names it: the type's own name (core Sports.plain_name: hiking, a
	# workout) at its family's default setting, the other setting named before
	# it (treadmill running, indoor cycling, open water swimming), a row on
	# the water as rowing on water, and a type with a pace population of its
	# own by that type (trail running).
	session_word : Str, Str -> Str
	session_word = |sport_type, setting| {
		own = Str.with_ascii_lowercased(sport_type) == "trailrun" or Str.with_ascii_lowercased(sport_type) == "openwaterswim"
		if (own) Sports.setting_name(sport_type, setting)
		else if (setting == "" or List.first(Sports.settings(sport_type)) == Ok(setting)) Sports.plain_name(sport_type)
		else if (setting == "water") "rowing on water"
		else "${setting} ${Sports.plain_name(sport_type)}"
	}

	expect session_word("Hike", "") == "hiking" and session_word("Workout", "") == "workout" and session_word("WeightTraining", "") == "strength"
	expect session_word("Run", "treadmill") == "treadmill running" and session_word("Run", "outdoor") == "running" and session_word("VirtualRide", "indoor") == "indoor cycling" and session_word("Rowing", "erg") == "rowing" and session_word("Rowing", "water") == "rowing on water"
	expect session_word("TrailRun", "outdoor") == "trail running" and session_word("Swim", "open water") == "open water swimming" and session_word("Walk", "") == "walking"

	# the picker row of one session, for a session the map opens that the
	# picker does not hold; NoTrace when its stream carries nothing the trace
	# can plot, or the read fails
	load_trace_one! : Sqlite.Database, I64 => Try({ id : I64, day : Str, name : Str, sport : Str, chan : Str, word : Str }, [NoTrace])
	load_trace_one! = |db, id|
		match db.query!(trace_one_q, [{ name: ":id", value: Integer(id) }]) {
			Ok(rows) =>
				match List.first(List.keep_oks(rows, trace_row)) {
					Ok(row) => Ok(row)
					Err(_) => Err(NoTrace)
				}
			Err(_) => Err(NoTrace)
		}

	# One session's trace, DOWNSAMPLED in SQL to ~800 points. A 45-minute ride
	# carries ~2700 samples against ~830 pixels of plot, so drawing them all costs
	# three line segments per pixel and shows nothing more. json_each reads the
	# stored stream directly — SQLite has JSON1, and this platform has no JSON
	# decoder. `chan` is one of watts_chan / hr_chan, picked per picker row by
	# trace_menu_q's CASE, and BOUND rather than spliced — json_extract takes
	# its path as an ordinary expression.
	#
	# The sample count is read first, by its own query, and the keep-every-kth
	# step is bound into the second. A single statement that derives the count
	# from the same json_each it filters (a CTE read twice, or a correlated
	# MAX) lets the bundled SQLite re-run json_extract over the whole stream
	# document once per sample, which is quadratic in the session's length:
	# a 4-hour ride then holds the boot task for minutes. Two statements keep
	# both reads linear.
	load_trace! : Sqlite.Database, I64, Str => List(F32)
	load_trace! = |db, aid, chan| {
		if chan == pace_chan {
			load_trace_pace!(db, aid)
		} else {
			count = match db.query!("SELECT COALESCE(json_array_length(raw_json, :chan), 0) AS c FROM streams WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }, { name: ":chan", value: String(chan) }]) {
				Ok(rows) =>
					match List.first(rows) {
						Ok(r) => r.i64("c") ?? 0
						Err(_) => 0
					}
				Err(_) => 0
			}
			q = "SELECT CAST(j.value AS INTEGER) AS v FROM streams, json_each(json_extract(streams.raw_json, :chan)) AS j WHERE streams.activity_id = :aid AND j.key % :k = 0 ORDER BY j.key"
			match db.query!(q, [{ name: ":aid", value: Integer(aid) }, { name: ":chan", value: String(chan) }, { name: ":k", value: Integer(trace_step(count)) }]) {
				Err(_) => []
				Ok(rows) => List.keep_oks(
					rows,
					|r| {
						v = r.i64("v") ? |_| "bad v"
						Ok(I64.to_f32(v))
					},
				)
			}
		}
	}

	# keep every kth sample so a trace draws about trace_points of them; a
	# stream at or under that length keeps every sample
	trace_points : I64
	trace_points = 800

	trace_step : I64 -> I64
	trace_step = |count| if (count <= trace_points) 1 else count // trace_points
	# The pace channel's samples: (time, distance) pairs read together,
	# differenced to per-second SPEED by the same core.Series discipline the
	# engine scores with (a step too long for the recording's own rate,
	# core Series.recording_bound, is a pause and emits nothing), then drawn
	# as pace_line says. One json_each per query,
	# zipped in Roc - the single-table shape load_trace! runs, so the pace
	# channel puts no query shape of its own through the platform.
	# Positional zip is correct because both arrays come from the same
	# stream document: Strava emits them index-aligned, and a length
	# mismatch truncates to the shorter side.
	load_stream_arr! : Sqlite.Database, I64, Str => List(F64)
	load_stream_arr! = |db, aid, path| {
		q = "SELECT CAST(json_each.value AS REAL) AS v FROM streams, json_each(json_extract(streams.raw_json, :p)) WHERE streams.activity_id = :aid ORDER BY json_each.key"
		match db.query!(q, [{ name: ":aid", value: Integer(aid) }, { name: ":p", value: String(path) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					v = r.f64("v") ? |_| "bad v"
					Ok(v)
				},
			)
		}
	}

	# the (elapsed_second, cumulative_metres) pairs both pace consumers read
	load_dist_pairs! : Sqlite.Database, I64 => List({ t : I64, v : F64 })
	load_dist_pairs! = |db, aid| {
		times = load_stream_arr!(db, aid, "$.time.data")
		dists = load_stream_arr!(db, aid, "$.distance.data")
		List.map2(times, dists, |tt, dv| { t: (tt).round_to_i64_try().ok_or(0), v: dv })
	}

	# A swim whose laps mark a rest is drawn from its laps: every second of an
	# interval at that lap's pace and every rest a gap, the intervals and
	# rests as Strava marks them, one second each rather than a window's mean,
	# since a lap's pace is already its mean. Any other session is drawn from
	# its stream.
	load_trace_pace! : Sqlite.Database, I64 => List(F32)
	load_trace_pace! = |db, aid| {
		if draws_laps((load_stored!(db, aid)).rests) {
			pace_line(Laps.speed_1s(load_laps!(db, aid)), 1, 800)
		} else {
			pairs = load_dist_pairs!(db, aid)
			stream_line(pairs, 800)
		}
	}

	# the longest step between two of its samples a session's lines join
	joined_gap : List({ t : I64, v : F64 }) -> I64
	joined_gap = |pairs| Series.recording_bound(List.map(pairs, |p| (p.t).to_f64()))

	# the pace line of a session drawn from its distance stream
	stream_line : List({ t : I64, v : F64 }), U64 -> List(F32)
	stream_line = |pairs, cap| pace_line(Series.speed_1s_within(pairs, joined_gap(pairs)), pace_window(pairs), cap)

	# A phone that records a point every one to twenty seconds draws a run
	# at one pace as one line at that pace, its heart rate beside it whole
	# too; a two-minute pause in it is a gap in both; and a watch that
	# records every second still breaks at a fifteen-second stop.
	expect {
		uneven = [17, 12, 8, 4, 12, 20, 15, 11, 18, 1, 9, 18, 13, 8, 4, 12, 8, 16, 1, 20]
		times = |from, n| List.fold(List.join(List.repeat(uneven, n)), [from], |acc, dt| List.append(acc, (List.last(acc) ?? 0) + dt))
		at_pace = |ts, held| List.map(ts, |t| { t, v: 2.5 * (t - held(t)).to_f64() })
		whole = |line| !(List.is_empty(line)) and List.all(line, |v| v > 0.0)
		phone = times(0, 6)
		end = List.last(phone) ?? 0
		again = times(end + 120, 6)
		paused = List.concat(at_pace(phone, |_| 0), at_pace(again, |_| 120))
		beats = |ts| List.map(ts, |t| { t, v: 140.0 })
		watch = List.concat(at_pace(seconds(0, 100), |_| 0), at_pace(seconds(115, 215), |_| 15))
		run = stream_line(at_pace(phone, |_| 0), 5000)
		whole(run) and List.all(run, |v| (v - 2.5).abs() < 0.01) and whole(hr_line(beats(phone), 5000))
			and List.count_if(stream_line(paused, 5000), |v| v == 0.0) == 120 and List.count_if(hr_line(beats(List.concat(phone, again)), 5000), |v| v == 0.0) >= 119
			and List.count_if(stream_line(watch, 5000), |v| v == 0.0) >= 14
	}

	# a swim's laps as the engine's lap_rows view reads them, in Strava's
	# order; none when the view is absent or the swim has none stored
	load_laps! : Sqlite.Database, I64 => List(Laps.Lap)
	load_laps! = |db, aid|
		match db.query!("SELECT start_s, elapsed_s, CAST(distance_m AS REAL) AS distance_m, start_index, end_index FROM lap_rows WHERE activity_id = :aid ORDER BY ord", [{ name: ":aid", value: Integer(aid) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					s = r.i64("start_s") ? |_| "bad start"
					e = r.i64("elapsed_s") ? |_| "bad elapsed"
					d = r.f64("distance_m") ? |_| "bad distance"
					si = r.i64("start_index") ? |_| "bad start index"
					ei = r.i64("end_index") ? |_| "bad end index"
					Ok({ start_s: s, elapsed_s: e, distance_m: d, start_index: si, end_index: ei })
				},
			)
		}

	# The trace's lap column: a swim's laps when analyze read its rests from
	# them, and the pool's length as a swimmer names it when analyze read one
	# ("" when it did not); no laps for any other session. `rests` is where
	# analyze read the session's rests from, the stored value `stride
	# activity` reports: "laps", "stream" for a swim read from its stream,
	# "" for any other sport. The window decides nothing about the laps
	# itself, so laps stored after the last analyze are not drawn until
	# analyze reads them.
	LapPanel : { pool : Str, laps : List(Laps.Lap), rests : Str }

	no_laps : LapPanel
	no_laps = { pool: "", laps: [], rests: "" }

	load_lap_panel! : Sqlite.Database, I64 => LapPanel
	load_lap_panel! = |db, aid| {
		stored = load_stored!(db, aid)
		lap_panel_of(stored, if (draws_laps(stored.rests)) load_laps!(db, aid) else [])
	}

	# whether the trace is drawn from the laps: only when analyze read the
	# rests from them
	draws_laps : Str -> Bool
	draws_laps = |rests| rests == "laps"

	lap_panel_of : { pool : Str, rests : Str }, List(Laps.Lap) -> LapPanel
	lap_panel_of = |stored, laps| if (draws_laps(stored.rests) and !(List.is_empty(laps))) { pool: stored.pool, laps, rests: stored.rests } else { ..no_laps, rests: stored.rests }

	# a swim whose laps sync stored after the last analyze still reads its
	# stream there, so the window draws no laps for it however they read
	expect {
		laps = [{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 }, { start_s: 80, elapsed_s: 20, distance_m: 0.0, start_index: 4, end_index: 5 }, { start_s: 100, elapsed_s: 80, distance_m: 100.0, start_index: 5, end_index: 9 }]
		Laps.marks_rest(laps) and lap_panel_of({ pool: "", rests: "stream" }, laps) == { pool: "", laps: [], rests: "stream" } and !(draws_laps("stream"))
			and lap_panel_of({ pool: "25 m", rests: "laps" }, laps) == { pool: "25 m", laps, rests: "laps" } and draws_laps("laps")
	}

	# what analyze stored for the session: its pool as a swimmer names it and
	# where its rests were read from
	load_stored! : Sqlite.Database, I64 => { pool : Str, rests : Str }
	load_stored! = |db, aid|
		match db.query!("SELECT COALESCE(CAST(pool_length_m AS REAL), 0.0) AS p, (pool_length_m IS NOT NULL) AS pk, COALESCE(CAST(rests_from AS TEXT), '') AS rf FROM activity_metrics WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }]) {
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) => { pool: if ((r.i64("pk") ?? 0) == 1) Laps.pool_label(r.f64("p") ?? 0.0) else "", rests: r.str("rf") ?? "" }
					Err(_) => { pool: "", rests: "" }
				}
			Err(_) => { pool: "", rests: "" }
		}

	# The heart rate drawn beside a trace's power or pace, on that trace's
	# own time base, so a beat stands under the effort that raised it.
	# Beside power the stream's samples are kept by index, every kth as
	# the watts are (load_trace!). Beside pace they are held to 1 Hz by
	# their own seconds and averaged in the runs pace_line cuts the pace
	# into (hr_line). A trace that is heart rate already, or a stream that
	# carries none, has no second line.
	load_trace_hr! : Sqlite.Database, I64, Str => List(F32)
	load_trace_hr! = |db, aid, chan|
		if chan == hr_chan {
			[]
		} else if chan == pace_chan {
			times = load_stream_arr!(db, aid, "$.time.data")
			beats = load_stream_arr!(db, aid, hr_chan)
			hr_line(List.map2(times, beats, |tt, b| { t: (tt).round_to_i64_try().ok_or(0), v: b }), 800)
		} else {
			load_trace!(db, aid, hr_chan)
		}

	# heart rate as a pace trace's time base draws it: one entry per second
	# from the first, a beat held across a step the recording's own rate
	# explains (core Series.recording_bound) and a pause left out, then cut
	# into at most `cap` runs as pace_line cuts the pace, each the mean of
	# its beats
	hr_line : List({ t : I64, v : F64 }), U64 -> List(F32)
	hr_line = |pairs, cap| bucket_moving(pace_seconds(Series.resample_1s_pairs_within(pairs, Hold, joined_gap(pairs))), cap)

	# beats every two seconds hold through the second between them, so a
	# five-minute stream keeps its level at every point of a line cut to
	# a hundred, and a pause longer than the fill bound is a gap of zeros
	expect {
		pairs = List.map(seconds(0, 150), |k| { t: k * 2, v: if (k < 75) 120.0 else 160.0 })
		line = hr_line(pairs, 100)
		List.len(line) == 100 and List.all(List.take_first(line, 40), |v| (v - 120.0).abs() < 0.01) and List.all(List.drop_first(line, 60), |v| (v - 160.0).abs() < 0.01)
			and List.any(hr_line([{ t: 0, v: 130.0 }, { t: 1, v: 130.0 }, { t: 200, v: 130.0 }, { t: 201, v: 130.0 }], 1000), |v| v == 0.0)
	}

	# The pace line a trace draws, for the drawing alone: the splits and
	# every computed number read the stream itself. A speed read from a
	# distance that advances in steps is only as fine as its steps. A watch's
	# GPS distance moves a few metres at a time, one or two seconds apart,
	# and repeats its last value between moves, so the speed of one second
	# swings between nothing and twice the pace held. An erg's distance moves
	# every second by the stroke. Over a window of ten of the stream's own
	# distance moves, one move more or less shifts the mean by about a tenth,
	# so each second is drawn as the mean speed of the moving seconds within
	# half that window of it: about half a minute on a watch, ten seconds on
	# an erg, bounded by pace_window_least and pace_window_most. A second the
	# stream holds no speed for, a pause, is 0 and draws as a gap.
	pace_line : List({ t : I64, v : F64 }), I64, U64 -> List(F32)
	pace_line = |speeds, window, cap| bucket_moving(rolling_moving(pace_seconds(speeds), window), cap)

	# the window pace_line means over, in seconds: ten of the stream's
	# distance moves, counted over its moving stretches
	pace_window : List({ t : I64, v : F64 }) -> I64
	pace_window = |pairs| {
		joined = joined_gap(pairs)
		steps = List.keep_if(List.map2(pairs, List.drop_first(pairs, 1), |a, b| { dt: b.t - a.t, dd: b.v - a.v }), |st| st.dt >= 1 and st.dt <= joined)
		span = List.fold(steps, 0, |acc, st| acc + st.dt)
		moves = U64.to_i64_wrap(List.count_if(steps, |st| st.dd > 0.0))
		if (moves == 0) pace_window_least
		else I64.min(pace_window_most, I64.max(pace_window_least, (pace_moves * span + moves // 2) // moves))
	}

	pace_moves : I64
	pace_moves = 10

	pace_window_least : I64
	pace_window_least = 5

	pace_window_most : I64
	pace_window_most = 60

	# one entry per second from the first second to the last speed, -1 for
	# a second the stream holds no speed for
	pace_seconds : List({ t : I64, v : F64 }) -> List(F64)
	pace_seconds = |speeds|
		(
			List.fold(
				speeds,
				{ out: [], next: 1 },
				|st, p| {
					gap = if (p.t > st.next) List.repeat(-1.0, I64.to_u64_wrap(p.t - st.next)) else []
					{ out: List.append(List.concat(st.out, gap), p.v), next: p.t + 1 }
				},
			)
		).out

	# Each second the mean of the seconds within half the window of it that
	# hold a speed; a second holding none stays 0.
	rolling_moving : List(F64), I64 -> List(F64)
	rolling_moving = |xs, window| {
		half = I64.to_u64_wrap(I64.max(0, window // 2))
		n = List.len(xs)
		pre = List.fold(
			xs,
			{ sums: [0.0.F64], counts: [0.U64], s: 0.0.F64, c: 0.U64 },
			|st, x| {
				s = if (x >= 0.0) st.s + x else st.s
				c = if (x >= 0.0) st.c + 1 else st.c
				{ sums: List.append(st.sums, s), counts: List.append(st.counts, c), s, c }
			},
		)
		List.map_with_index(
			xs,
			|x, i|
				if x < 0.0 {
					0.0
				} else {
					lo = if (i > half) i - half else 0
					hi = U64.min(n, i + half + 1)
					sum = (List.get(pre.sums, hi) ?? 0.0) - (List.get(pre.sums, lo) ?? 0.0)
					count = (List.get(pre.counts, hi) ?? 0) - (List.get(pre.counts, lo) ?? 0)
					if (count == 0) 0.0 else sum / (count).to_f64()
				},
		)
	}

	# The line cut to at most `cap` points, each the mean of one run of
	# consecutive seconds, so a noisy series keeps its level rather than a
	# sampled second's jitter. A run mostly in a gap is 0, and any other the
	# mean of its moving seconds, so a gap's edge draws no half-speed dip.
	bucket_moving : List(F64), U64 -> List(F32)
	bucket_moving = |xs, cap| {
		n = List.len(xs)
		if n == 0 or cap == 0 {
			[]
		} else {
			size = (n + cap - 1) // cap
			one = |b| {
				moving = List.keep_if(b, |v| v > 0.0)
				m = List.len(moving)
				if (m * 2 < List.len(b) or m == 0) 0.0 else mean_mm(List.fold(moving, 0.0.F64, |a, v| a + v), m)
			}
			List.map(List.chunks_of(xs, size), one)
		}
	}

	# a watch's distance moving 7 m every other second gives a twenty-second
	# window; an erg's moving every second gives ten; a stream that never
	# moves gives the least
	expect pace_window(List.map(seconds(0, 300), |k| { t: k, v: 7.0 * (k // 2).to_f64() })) == 20
		and pace_window(List.map(seconds(0, 300), |k| { t: k, v: 3.3 * k.to_f64() })) == 10
		and pace_window([{ t: 0, v: 0.0 }, { t: 1, v: 0.0 }]) == pace_window_least

	# GPS's alternating nothing and twice the pace draws as the pace held,
	# a pause draws as a gap, and its seconds keep the line on the clock
	expect {
		jitter = List.map(seconds(1, 61), |k| { t: k, v: if (k % 2 == 0) 6.0 else 0.0 })
		after = List.map(seconds(91, 151), |k| { t: k, v: 3.0 })
		line = pace_line(List.concat(jitter, after), 20, 1000)
		List.len(line) == 150
			and List.all(List.sublist(line, { start: 10, len: 40 }), |v| (v - 3.0).abs() < 0.2)
			and List.all(List.sublist(line, { start: 60, len: 30 }), |v| v == 0.0)
			and List.all(List.sublist(line, { start: 100, len: 50 }), |v| (v - 3.0).abs() < 0.01)
	}

	# a minute on and a minute off at 1 Hz keeps both levels through a
	# ten-second window, with only the changeovers softened
	expect {
		reps = List.map(seconds(1, 241), |k| { t: k, v: if ((k - 1) // 60 % 2 == 0) 4.5 else 3.0 })
		line = pace_line(reps, 10, 1000)
		List.all(List.sublist(line, { start: 10, len: 40 }), |v| (v - 4.5).abs() < 0.01)
			and List.all(List.sublist(line, { start: 70, len: 40 }), |v| (v - 3.0).abs() < 0.01)
	}

	expect bucket_moving([2.0, 4.0, 0.0, 0.0, 0.0, 6.0], 3) == [3.0, 0.0, 6.0] and bucket_moving([], 800) == []

	# the whole seconds from a up to b, b left out
	seconds : I64, I64 -> List(I64)
	seconds = |a, b| List.map_with_index(List.repeat({}, I64.to_u64_wrap(I64.max(0, b - a))), |_u, k| a + U64.to_i64_wrap(k))

	load_splits! : Sqlite.Database, I64, F64 => List(Series.Split)
	load_splits! = |db, aid, split_m|
		Series.splits(load_dist_pairs!(db, aid), [], [], split_m)

	# F64 reaches F32 through a millimetre-per-second integer - this
	# toolchain has no direct narrowing, and mm/s sits far beneath what a
	# 1 Hz GPS speed actually carries
	mean_mm : F64, U64 -> F32
	mean_mm = |s, m|
		I64.to_f32(((s / (m).to_f64()) * 1000.0).round_to_i64_try().ok_or(0)) / 1000.0

	# The detector's blocks for the same activity, in seconds from the start.
	load_segs! : Sqlite.Database, I64 => List(Seg)
	load_segs! = |db, aid| {
		q = "SELECT CAST(kind AS TEXT) AS kind, start_s, dur_s FROM activity_segments WHERE activity_id = :aid ORDER BY ordinal"
		match db.query!(q, [{ name: ":aid", value: Integer(aid) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					k = r.str("kind") ? |_| "bad kind"
					s = r.i64("start_s") ? |_| "bad start"
					d = r.i64("dur_s") ? |_| "bad dur"
					Ok({ kind: k, start_s: s, dur_s: d })
				},
			)
		}
	}

	# The session's own duration, from the stream's last timestamp. BOTH axes in the
	# trace view divide by this: the segments are in seconds and the trace is a
	# uniform downsample of the same session, so sharing one denominator is what
	# keeps the shading aligned with the line. Deriving it from the SEGMENTS instead
	# would stretch partial coverage across the full width; on a fully covered
	# session the two agree to within a second, so only partial coverage shows
	# the difference.
	load_dur! : Sqlite.Database, I64 => F32
	load_dur! = |db, aid|
		match db.query!("SELECT CAST(json_extract(raw_json,'$.time.data[#-1]') AS INTEGER) AS t FROM streams WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }]) {
			Err(_) => 1.0
			Ok(rows) => match List.first(rows) {
				Err(_) => 1.0
				Ok(r) => match r.i64("t") {
					Ok(v) => if (v > 0) (I64.to_f32(v)) else 1.0
					Err(_) => 1.0
				}
			}
		}

	# ── cadence ─────────────────────────────────────────────────────────
	# What the trace says of a session's cadence (core Cadence): what it
	# counts, the session's rate while moving, a row's work a stroke and each
	# work block's rate in the blocks' order, read from the stored stream as
	# `stride activity` reads it. A row's work a stroke reads a power
	# meter's watts only, as the engine's does: Strava's estimate is a
	# model's output, not a measurement.
	Cad : { count : Cadence.Count, session : Cadence.Rate, stroke_j : F64, stroke_known : Bool, blocks : List(Cadence.Rate) }

	no_cad : Cad
	no_cad = { count: NotRead, session: Cadence.absent("not_read"), stroke_j: 0.0, stroke_known: Bool.False, blocks: [] }

	load_cad! : Sqlite.Database, I64, Str, List(Seg) => Cad
	load_cad! = |db, aid, sport, segs|
		if Cadence.count_of(sport) == NotRead {
			no_cad
		} else {
			times = load_stream_arr!(db, aid, "$.time.data")
			at = |k| ((List.get(times, I64.to_u64_wrap(k))) ?? 0.0).round_to_i64_try() ?? 0
			keyed! = |path| List.map(load_keyed!(db, aid, path), |p| { t: at(p.k), v: p.v })
			measured = match db.query!("SELECT COALESCE(device_watts, 1) AS dw FROM activities WHERE id = :aid", [{ name: ":aid", value: Integer(aid) }]) {
				Ok(rows) => (List.first(rows)).map_ok(|r| (r.i64("dw") ?? 1) != 0) ?? Bool.True
				Err(_) => Bool.False
			}
			watts = if (Cadence.count_of(sport) == Strokes) keyed!(watts_chan) else []
			cad_of(Cadence.with_watts(Cadence.read(sport, Stored(keyed!("$.cadence.data"))), measured, watts), segs)
		}

	# a read stream as the trace keeps it, each work block's rate in order
	# over the seconds to the next block's start (Cadence.spans)
	cad_of : Cadence.Read, List(Seg) -> Cad
	cad_of = |r, segs| {
		stroke = Cadence.per_stroke_j(r, Whole)
		{ count: r.count, session: r.session, stroke_j: stroke ?? 0.0, stroke_known: stroke.is_ok(), blocks: List.keep_oks(List.map2(segs, Cadence.spans(List.map(segs, |s| s.start_s)), |s, sp| if (s.kind == "work") Ok(Cadence.block(r, sp)) else Err(NotWork)), |x| x) }
	}

	# ── W' balance ──────────────────────────────────────────────────────
	# What the trace's W' balance layer draws: the balance in kJ at each
	# sample the power trace keeps (load_trace!), with the W' it is read
	# against and the engine's lowest balance (`min_j`) in kJ; or, with no
	# line, the engine's reason it has none and whether that is the ride
	# going past its fit (`model_exceeded`). A session whose trace is not
	# power has no line and no reason.
	Wbal : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str }

	no_wbal : Wbal
	no_wbal = { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" }

	# The engine decides whether a session has a W' balance and against
	# which fit (`stride activity`'s `w_prime_balance`, by core WPrime's
	# rule); the window computes the line from the same rule over the
	# session's stored power stream, so the line's lowest and last points
	# are the payload's `min_j` and `end_j`. A `stride` that fails or
	# predates the fields gives no line and says the engine gave none.
	load_wbal! : Cmd.Runner, Sqlite.Database, I64, Str => Wbal
	load_wbal! = |runner, db, aid, chan|
		if chan != watts_chan {
			no_wbal
		} else {
			out = match runner.run_utf8!({ program: "stride", args: ["activity", I64.to_str(aid), "--json"] }) {
				Ok(o) => if (o.status == Exited(0)) o.stdout else ""
				Err(_) => ""
			}
			read = parse_wbal(out)
			if read.known {
				times = load_stream_arr!(db, aid, "$.time.data")
				watts = load_keyed!(db, aid, watts_chan)
				count = match db.query!("SELECT COALESCE(json_array_length(raw_json, :chan), 0) AS c FROM streams WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }, { name: ":chan", value: String(watts_chan) }]) {
					Ok(rows) => (List.first(rows)).map_ok(|r| r.i64("c") ?? 0) ?? 0
					Err(_) => 0
				}
				{ line: wbal_line(times, watts, trace_step(count), { cp: read.cp, w_prime: read.w_prime }), w_prime_kj: F64.to_f32_wrap(read.w_prime / 1000.0), low_kj: F64.to_f32_wrap(read.min_j / 1000.0), past: Bool.False, why: "" }
			} else {
				{ ..no_wbal, past: read.past, why: if (read.why == "") "the engine gave no W′ balance for this session" else read.why }
			}
		}

	# a stream's non-null values with their indices, in stream order
	load_keyed! : Sqlite.Database, I64, Str => List({ k : I64, v : F64 })
	load_keyed! = |db, aid, path|
		match db.query!("SELECT j.key AS k, CAST(j.value AS REAL) AS v FROM streams, json_each(json_extract(streams.raw_json, :p)) AS j WHERE streams.activity_id = :aid AND j.value IS NOT NULL ORDER BY j.key", [{ name: ":aid", value: Integer(aid) }, { name: ":p", value: String(path) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					k = r.i64("k") ? |_| "bad k"
					v = r.f64("v") ? |_| "bad v"
					Ok({ k, v })
				},
			)
		}

	# the engine's verdict on a session's W' balance, read from its
	# `activity` JSON: known, the fit's CP and W' (J), the lowest balance
	# (J), whether the ride went past the fit (`model_exceeded`), and why
	# it is not known
	parse_wbal : Str -> { known : Bool, cp : F64, w_prime : F64, min_j : F64, past : Bool, why : Str }
	parse_wbal = |out| {
		obj = match Str.split_on(out, "\"w_prime_balance\":{") {
			[_, rest, ..] => (List.first(Str.split_on(rest, "}"))) ?? ""
			_ => ""
		}
		num = |key| (F64.from_str(DbKit.json_number(obj, key))) ?? 0.0
		cp = num("cp_used")
		wp = num("w_prime_used")
		{ known: Str.contains(obj, "\"known\":true") and cp > 0.0 and wp > 0.0, cp, w_prime: wp, min_j: num("min_j"), past: Str.contains(obj, "\"model_exceeded\":true"), why: DbKit.json_string(obj, "reason") }
	}

	# The balance, in kJ, at each sample the power trace keeps: the watts
	# samples whose index is a multiple of `step`, each read at its own
	# second. WPrime.series holds the stream to 1 Hz, so a kept sample's
	# balance is the series' last second at or before it, and W' before
	# the first.
	wbal_line : List(F64), List({ k : I64, v : F64 }), I64, { cp : F64, w_prime : F64 } -> List(F32)
	wbal_line = |times, watts, step, fit| {
		at = |k| ((List.get(times, I64.to_u64_wrap(k))) ?? 0.0).round_to_i64_try() ?? 0
		bal = WPrime.series(List.map(watts, |p| { t: at(p.k), v: p.v }), fit)
		kept = List.keep_if(watts, |p| step <= 1 or p.k % step == 0)
		List.map(balance_at(bal, List.map(kept, |p| at(p.k)), fit.w_prime), |j| F64.to_f32_wrap(j / 1000.0))
	}

	# a 1 Hz series read at ascending seconds: the last value at or before
	# each, `full` before the first
	balance_at : List({ t : I64, v : F64 }), List(I64), F64 -> List(F64)
	balance_at = |series, secs, full|
		(
			List.fold(
				secs,
				{ i: 0, cur: full, out: [] },
				|acc, s| {
					moved = advance(series, acc.i, acc.cur, s)
					{ i: moved.i, cur: moved.cur, out: List.append(acc.out, moved.cur) }
				},
			)
		).out

	advance : List({ t : I64, v : F64 }), U64, F64, I64 -> { i : U64, cur : F64 }
	advance = |series, i, cur, s|
		match List.get(series, i) {
			Ok(p) if p.t <= s => advance(series, i + 1, p.v, s)
			_ => { i, cur }
		}
}

expect DbTrace.trace_step(0) == 1 and DbTrace.trace_step(800) == 1 and DbTrace.trace_step(1599) == 1 and DbTrace.trace_step(1600) == 2 and DbTrace.trace_step(14349) == 17

# the engine's W' balance read from its JSON: a known balance with its fit,
# an absent one with its reason, and no answer at all as absent with none
expect {
	known = DbTrace.parse_wbal("{\"data\":{\"w_prime_balance\":{\"cp_used\":252.5,\"fit_reason\":\"\",\"known\":true,\"min_j\":3454.4,\"reason\":\"\",\"w_prime_used\":6965.5},\"x\":{\"known\":false}}}")
	gone = DbTrace.parse_wbal("{\"data\":{\"w_prime_balance\":{\"cp_used\":0,\"fit_reason\":\"the bests fit nothing\",\"known\":false,\"reason\":\"the bests fit nothing\",\"w_prime_used\":0}}}")
	past = DbTrace.parse_wbal("{\"data\":{\"w_prime_balance\":{\"cp_used\":254.2,\"known\":false,\"min_j\":-5733.1,\"model_exceeded\":true,\"reason\":\"this ride did 5.7 kJ more\",\"w_prime_used\":6416.1}}}")
	known == { known: Bool.True, cp: 252.5, w_prime: 6965.5, min_j: 3454.4, past: Bool.False, why: "" }
		and gone == { known: Bool.False, cp: 0.0, w_prime: 0.0, min_j: 0.0, past: Bool.False, why: "the bests fit nothing" }
		and !(past.known) and past.past and past.why == "this ride did 5.7 kJ more"
		and DbTrace.parse_wbal("") == { known: Bool.False, cp: 0.0, w_prime: 0.0, min_j: 0.0, past: Bool.False, why: "" }
}

# a 1 Hz series read at ascending seconds holds its last value through a
# gap, and is full before its first second
expect DbTrace.balance_at([{ t: 2, v: 9.0 }, { t: 3, v: 8.0 }, { t: 7, v: 6.0 }], [0, 2, 5, 7, 9], 10.0) == [10.0, 9.0, 8.0, 6.0, 6.0]

# The line keeps the samples the power trace keeps, every third here, each
# read at its own second: 100 W over CP spends 0.1 kJ a second from 20 kJ.
# A null sample, absent from the keyed watts, moves no kept index.
expect {
	times = List.map(DbTrace.seconds(0, 10), |i| I64.to_f64(i))
	watts = List.keep_if(List.map(DbTrace.seconds(0, 10), |i| { k: i, v: 350.0 }), |p| p.k != 4)
	line = DbTrace.wbal_line(times, watts, 3, { cp: 250.0, w_prime: 20000.0 })
	List.len(line) == 4 and List.all(List.map2(line, [20.0, 19.7, 19.4, 19.1], |a, b| (a - b).abs() < 0.001), |ok| ok)
}

# The trace keeps one rate for each work block, in the blocks' order and
# none for a warm-up or a recovery, and a row's work a stroke from its
# watts.
expect {
	secs = |from, n, v| Iter.fold((0.I64..<n).iter(), [], |acc, i| List.append(acc, { t: from + i, v }))
	strokes = List.join([secs(0, 300, 20.0), secs(300, 240, 28.0), secs(540, 120, 0.0), secs(660, 61, 22.0)])
	row = Cadence.with_watts(Cadence.read("Rowing", Stored(strokes)), Bool.True, secs(0, 721, 200.0))
	c = DbTrace.cad_of(row, [{ kind: "warmup", start_s: 0, dur_s: 300 }, { kind: "work", start_s: 300, dur_s: 240 }, { kind: "recovery", start_s: 540, dur_s: 120 }, { kind: "work", start_s: 660, dur_s: 60 }])
	List.map(c.blocks, |b| b.per_min) == [28.0, 22.0] and c.count == Strokes and c.stroke_known and c.session.known
}
