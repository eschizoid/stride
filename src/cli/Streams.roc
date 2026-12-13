# ── decoding of stored Strava stream JSON (pure) ────────────────────
Streams :: [].{

	# A stream's samples, index for index with every other stream of the
	# body. Strava sends a sample the sensor did not record as JSON null,
	# which reads as Err(Null): a missing sample, never a reading.
	Sample : Try(F64, [Null])
	StreamSeq : { data : List(Sample) }
	StreamsResp : { time : Try(StreamSeq, [Missing]), heartrate : Try(StreamSeq, [Missing]), watts : Try(StreamSeq, [Missing]), altitude : Try(StreamSeq, [Missing]), distance : Try(StreamSeq, [Missing]), cadence : Try(StreamSeq, [Missing]) }

	empty_streams : StreamsResp
	empty_streams = { time: Err(Missing), heartrate: Err(Missing), watts: Err(Missing), altitude: Err(Missing), distance: Err(Missing), cadence: Err(Missing) }

	# decode stored stream JSON, distinguishing a genuine "no streams" (Null, or the
	# {} 404-marker which decodes to all-absent) from a real DECODE FAILURE (corrupt /
	# schema-drifted JSON) so callers can surface it instead of silently zeroing.
	# A null sample decodes as Err(Null) and the text is decoded as stored, so a
	# string that spells "null" is read as written. A stream whose value is null
	# rather than an object fails the decode.
	decode_streams : [NotNull(Str), Null] -> { streams : StreamsResp, failed : Bool }
	decode_streams = |raw|
		match raw {
			NotNull(text) => {
				decoded : Try(StreamsResp, [InvalidJson(Str), MissingRequiredField(Str)])
				decoded = Json.parse(text)
				match decoded {
					Ok(s) => { streams: s, failed: False }
					Err(_) => { streams: empty_streams, failed: True }
				}
			}
			Null => { streams: empty_streams, failed: False }
		}

	# a stream's recorded samples, in order, its null samples dropped
	recorded : Try(StreamSeq, [Missing]) -> List(F64)
	recorded = |opt|
		match opt {
			Ok(seq) => List.keep_oks(seq.data, |s| s)
			Err(Missing) => []
		}

	# pair up stream time+value samples by index, dropping a sample whose time
	# or value is null, and a negative value, which no paired signal (heart
	# rate, watts, distance, cadence) records
	stream_pairs : Try(StreamSeq, [Missing]), Try(StreamSeq, [Missing]) -> List({ t : I64, v : F64 })
	stream_pairs = |time_opt, val_opt|
		match (time_opt, val_opt) {
			(Ok(ts), Ok(vs)) =>
				List.keep_oks(
					List.map2(ts.data, vs.data, |t, v| (t, v)),
					|pair|
						match pair {
							(Ok(t), Ok(v)) if v >= 0.0 => Ok({ t: t.round_to_i64_try().ok_or(0), v })
							_ => Err(Dropped)
						},
				)
			_ => []
		}

	# pair cumulative-distance + altitude samples by index, for grade-adjusted pace.
	# A pair drops out only when either sample is null; a negative altitude (below
	# sea level) is a reading and is kept. Feed the aligned {dist, alt} to
	# Pace.grade_adjusted_distance.
	dist_alt_pairs : Try(StreamSeq, [Missing]), Try(StreamSeq, [Missing]) -> { dist : List(F64), alt : List(F64) }
	dist_alt_pairs = |dist_opt, alt_opt|
		match (dist_opt, alt_opt) {
			(Ok(ds), Ok(al)) => {
				kept = List.keep_oks(
					List.map2(ds.data, al.data, |d, a| (d, a)),
					|pair|
						match pair {
							(Ok(d), Ok(a)) => Ok({ d, a })
							_ => Err(Dropped)
						},
				)
				{ dist: List.map(kept, |p| p.d), alt: List.map(kept, |p| p.a) }
			}
			_ => { dist: [], alt: [] }
		}

	# align time+distance+altitude by index into THREE equal-length lists, for the pace
	# engine (grade-adjusted speed stream). This exists because a naive per-stream filter
	# would desync the lists: Pace.grade_adjusted_speeds combines the three with a nested
	# map2 that truncates to the SHORTEST, so its inputs must already be equal-length and
	# index-aligned. Here we zip all three FIRST (one unit), then drop any index where
	# time, distance OR altitude is null, from ALL three lists together. A negative
	# altitude (below sea level) is a reading and is kept. Any missing stream -> three
	# empty lists.
	dist_alt_time : Try(StreamSeq, [Missing]), Try(StreamSeq, [Missing]), Try(StreamSeq, [Missing]) -> { time : List(F64), dist : List(F64), alt : List(F64) }
	dist_alt_time = |time_opt, dist_opt, alt_opt|
		match (time_opt, dist_opt, alt_opt) {
			(Ok(ts), Ok(ds), Ok(al)) => {
				triples = List.map2(ts.data, List.map2(ds.data, al.data, |d, a| { d, a }), |t, da| (t, da.d, da.a))
				kept = List.keep_oks(
					triples,
					|triple|
						match triple {
							(Ok(t), Ok(d), Ok(a)) => Ok({ t, d, a })
							_ => Err(Dropped)
						},
				)
				{ time: List.map(kept, |p| p.t), dist: List.map(kept, |p| p.d), alt: List.map(kept, |p| p.a) }
			}
			_ => { time: [], dist: [], alt: [] }
		}

	# time+distance aligned WITH a synthetic FLAT altitude, for pace sports that have distance
	# but NO altitude stream — pool/open-water swim, and indoor rows/rides on a trainer. Flat
	# altitude means grade_adjusted_speeds returns raw speed (grade 0), which is exactly right
	# for a pool. Same null-drop + alignment as dist_alt_time; the alt list is all zeros so
	# the whole downstream graded-speed / NGP / threshold machinery is reused unchanged.
	dist_time : Try(StreamSeq, [Missing]), Try(StreamSeq, [Missing]) -> { time : List(F64), dist : List(F64), alt : List(F64) }
	dist_time = |time_opt, dist_opt|
		match (time_opt, dist_opt) {
			(Ok(ts), Ok(ds)) => {
				kept = List.keep_oks(
					List.map2(ts.data, ds.data, |t, d| (t, d)),
					|pair|
						match pair {
							(Ok(t), Ok(d)) => Ok({ t, d })
							_ => Err(Dropped)
						},
				)
				{ time: List.map(kept, |p| p.t), dist: List.map(kept, |p| p.d), alt: List.map(kept, |_| 0.0) }
			}
			_ => { time: [], dist: [], alt: [] }
		}
}

# the {} 404-marker decodes cleanly to "no streams", NOT a failure
expect {
	d = Streams.decode_streams(NotNull("{}"))
	d.failed == False and List.is_empty(Streams.stream_pairs(d.streams.time, d.streams.heartrate))
}

# corrupt JSON is a FAILURE (so analyze can say "unreadable"), not silent zeros
expect Streams.decode_streams(NotNull("not json at all")).failed == True

# absent row (Null) is genuine no-data, not a failure
expect Streams.decode_streams(Null).failed == False

# real payload: pairs join on index, null samples dropped
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"heartrate\":{\"data\":[100,null,120]}}"))
	pairs = Streams.stream_pairs(d.streams.time, d.streams.heartrate)
	!(d.failed) and List.len(pairs) == 2 and (
		match List.last(pairs) {
			Ok(p) => p.t == 2
			Err(_) => False
		}
	)
}

# distance + altitude decode and pair by index for grade-adjusted pace
expect {
	d = Streams.decode_streams(NotNull("{\"distance\":{\"data\":[0,100,200]},\"altitude\":{\"data\":[0,10,20]}}"))
	p = Streams.dist_alt_pairs(d.streams.distance, d.streams.altitude)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	!(d.failed) and near(p.dist, [0.0, 100.0, 200.0]) and near(p.alt, [0.0, 10.0, 20.0])
}

# altitude below sea level is KEPT: a negative altitude is a reading
expect {
	d = Streams.decode_streams(NotNull("{\"distance\":{\"data\":[0,50]},\"altitude\":{\"data\":[-30,-25]}}"))
	p = Streams.dist_alt_pairs(d.streams.distance, d.streams.altitude)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	near(p.alt, [-30.0, -25.0])
}

# time+dist+alt align into three equal-length lists by index (the pace-engine triple)
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"distance\":{\"data\":[0,100,200]},\"altitude\":{\"data\":[0,10,20]}}"))
	t = Streams.dist_alt_time(d.streams.time, d.streams.distance, d.streams.altitude)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	near(t.time, [0.0, 1.0, 2.0]) and near(t.dist, [0.0, 100.0, 200.0]) and near(t.alt, [0.0, 10.0, 20.0])
}

# a null distance drops that index from ALL three lists — they stay aligned
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"distance\":{\"data\":[0,null,200]},\"altitude\":{\"data\":[0,10,20]}}"))
	t = Streams.dist_alt_time(d.streams.time, d.streams.distance, d.streams.altitude)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	near(t.time, [0.0, 2.0]) and near(t.dist, [0.0, 200.0]) and near(t.alt, [0.0, 20.0])
}

# a null in the TIME stream drops that index too, like a null in any other
# stream, so the triple stays aligned and no index carries an unrecorded time
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,null,2]},\"distance\":{\"data\":[0,100,200]},\"altitude\":{\"data\":[0,10,20]}}"))
	t = Streams.dist_alt_time(d.streams.time, d.streams.distance, d.streams.altitude)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	near(t.time, [0.0, 2.0]) and near(t.dist, [0.0, 200.0]) and near(t.alt, [0.0, 20.0])
}

# unequal-length streams truncate to the SHORTEST, all three still aligned
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2,3]},\"distance\":{\"data\":[0,100]},\"altitude\":{\"data\":[0,10,20]}}"))
	t = Streams.dist_alt_time(d.streams.time, d.streams.distance, d.streams.altitude)
	List.len(t.time) == 2 and List.len(t.dist) == 2 and List.len(t.alt) == 2
}

# a missing stream gives three empty lists and is genuine no-data, not a decode
# failure; a failure would give the same empty lists, so only `failed` tells them apart
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1]},\"distance\":{\"data\":[0,100]}}"))
	t = Streams.dist_alt_time(d.streams.time, d.streams.distance, d.streams.altitude)
	!(d.failed) and List.is_empty(t.time) and List.is_empty(t.dist) and List.is_empty(t.alt)
}

# absent distance/altitude -> empty pairing, no failure
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1]}}"))
	p = Streams.dist_alt_pairs(d.streams.distance, d.streams.altitude)
	!(d.failed) and List.is_empty(p.dist) and List.is_empty(p.alt)
}

# a null altitude drops out; a real negative altitude is KEPT
expect {
	d = Streams.decode_streams(NotNull("{\"distance\":{\"data\":[0,100,200]},\"altitude\":{\"data\":[-30,null,-25]}}"))
	p = Streams.dist_alt_pairs(d.streams.distance, d.streams.altitude)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	List.len(p.dist) == 2 and near(p.alt, [-30.0, -25.0])
}

# dist_time (swim/indoor: distance but NO altitude) aligns time+dist and synthesizes flat alt
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"distance\":{\"data\":[0,1.5,3.0]}}"))
	t = Streams.dist_time(d.streams.time, d.streams.distance)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	near(t.time, [0.0, 1.0, 2.0]) and near(t.dist, [0.0, 1.5, 3.0]) and near(t.alt, [0.0, 0.0, 0.0])
}

# an altitude stream of nothing but nulls makes dist_alt_time drop every sample, and
# dist_time still yields a usable time and distance pair from the same body: the
# flat path compute_one! falls back to, which keeps such an activity pace-scored
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"distance\":{\"data\":[0,1.5,3.0]},\"altitude\":{\"data\":[null,null,null]}}"))
	graded = Streams.dist_alt_time(d.streams.time, d.streams.distance, d.streams.altitude)
	flat = Streams.dist_time(d.streams.time, d.streams.distance)
	List.is_empty(graded.time) and List.len(flat.time) == 3
}

# a null distance drops that index from both time and dist (and the flat alt stays aligned)
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"distance\":{\"data\":[0,null,3.0]}}"))
	t = Streams.dist_time(d.streams.time, d.streams.distance)
	near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
	near(t.time, [0.0, 2.0]) and near(t.dist, [0.0, 3.0]) and near(t.alt, [0.0, 0.0])
}

# a body carrying the moving, grade and cadence streams decodes: heart rate
# and cadence pair with time, a cadence of 0 kept as a reading, and the
# moving and grade streams stay in the stored body
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2],\"series_type\":\"distance\",\"original_size\":3,\"resolution\":\"high\"},\"heartrate\":{\"data\":[120,121,122]},\"moving\":{\"data\":[true,false,true]},\"grade_smooth\":{\"data\":[0.5,-1.2,null]},\"cadence\":{\"data\":[80,0,82]}}"))
	!(d.failed) and List.len(Streams.stream_pairs(d.streams.time, d.streams.heartrate)) == 3 and List.map(Streams.stream_pairs(d.streams.time, d.streams.cadence), |p| p.v) == [80.0, 0.0, 82.0]
}

# a cadence null is dropped like any other stream's
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"cadence\":{\"data\":[80,null,82]}}"))
	List.map(Streams.stream_pairs(d.streams.time, d.streams.cadence), |p| p.t) == [0, 2]
}

# a null sample decodes as Err(Null), never as a number, so a recorded value
# that equals any number is read as it was sent
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1,2]},\"altitude\":{\"data\":[-99999,null,-25]}}"))
	match d.streams.altitude {
		Ok(seq) => !(d.failed) and seq.data == [Ok(-99999.0), Err(Null), Ok(-25.0)]
		Err(_) => False
	}
}

# a null time drops its sample from a signal's pairs: no pair carries a time
# the recording never had
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,null,2]},\"heartrate\":{\"data\":[100,110,120]}}"))
	List.map(Streams.stream_pairs(d.streams.time, d.streams.heartrate), |p| p.t) == [0, 2]
}

# a stream's recorded samples leave its nulls out, and a stream the body does
# not carry has none
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,null,2]}}"))
	Streams.recorded(d.streams.time) == [0.0, 2.0] and Streams.recorded(d.streams.watts) == []
}

# a stream whose value is null rather than an object is not a streams answer
expect Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1]},\"heartrate\":null}")).failed

# a string in the body is decoded as written: a newline followed by "ull"
# spells "null" in the JSON text without being a null
expect {
	d = Streams.decode_streams(NotNull("{\"time\":{\"data\":[0,1],\"series_type\":\"Nullarbor\\nullage\"},\"heartrate\":{\"data\":[100,null]}}"))
	!(d.failed) and List.len(Streams.stream_pairs(d.streams.time, d.streams.heartrate)) == 1
}
