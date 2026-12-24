# stride-core: a session's cadence as both binaries say it: a ride's crank
# revolutions a minute, a row's strokes a minute and a run's steps a
# minute, read from Strava's cadence stream, for the session and for each
# of its detected blocks.
#
# Strava's streams reference names the stream `cadence`, integers in
# rotations per minute (CadenceStream). A ride's counts the crank's
# revolutions and a row's its strokes. A run's counts one foot: Strava's
# API sends a run's cadence as strides a minute (the engine's WorkRest
# names the source), where a watch and Strava's app show steps, two to a
# stride, so a run's reading is doubled to steps.
#
# A zero is a second in which the cranks, the seat or the feet did not
# turn over: coasting, a stop, the rest between pieces. The average is over
# the seconds that read above zero, the rate the athlete moved at while
# moving. Each sample holds until the next within the recording's own bound
# (core Series.recording_bound), so a Smart recording's sparse samples count
# for the seconds they stand for. A block's rate is the same mean over the
# seconds inside it.
#
# A row's work a stroke is the work of its seconds over the strokes in
# them: each second's watts in joules, and each second's rate over sixty
# strokes, summed over the seconds that carry both a meter's watts and a
# stroke.
import Series
import Sports

Cadence :: [].{
	# what a sport's cadence counts; a sport outside the three has none
	Count : [Revolutions, Strokes, Steps, NotRead]

	count_of : Str -> Count
	count_of = |sport| {
		fam = Sports.canonical(sport)
		if (List.contains(Sports.cycling_types, sport)) Revolutions else if (fam == "Rowing") Strokes else if (fam == "Run") Steps else NotRead
	}

	# a reading of the stream in the count shown: a run's strides are two
	# steps each
	per_reading : Count -> F64
	per_reading = |c| if (c == Steps) 2.0 else 1.0

	# the payload's name for the unit, "" for a sport with no cadence
	unit_code : Count -> Str
	unit_code = |c|
		match c {
			Revolutions => "rpm"
			Strokes => "strokes_per_min"
			Steps => "steps_per_min"
			NotRead => ""
		}

	unit_label : Count -> Str
	unit_label = |c|
		match c {
			Revolutions => "rpm"
			Strokes => "strokes/min"
			Steps => "steps/min"
			NotRead => ""
		}

	# what the rate is called
	name : Count -> Str
	name = |c| if (c == Strokes) "stroke rate" else "cadence"

	# the seconds the average reads
	moving_words : Count -> Str
	moving_words = |c|
		match c {
			Revolutions => "while pedalling"
			Strokes => "while rowing"
			Steps => "while moving"
			NotRead => ""
		}

	# A rate a minute with its flag; `reason_code` says why it is absent:
	# "no_stream" when the recording holds no cadence stream, "no_reading"
	# when no second of the stretch reads above zero, "not_read" for a
	# sport with no cadence. "" when known.
	Rate : { known : Bool, per_min : F64, reason_code : Str }

	absent : Str -> Rate
	absent = |code| { known: Bool.False, per_min: 0.0, reason_code: code }

	# A session's stream as the rates read it: what it counts, its held
	# seconds, its own rate and, for a row, its watts at those seconds.
	Read : { count : Count, secs : List({ t : I64, v : F64 }), session : Rate, watts : Dict(I64, F64) }

	read : Str, List({ t : I64, v : F64 }) -> Read
	read = |sport, pairs| {
		count = count_of(sport)
		secs = if (count == NotRead) [] else seconds(pairs)
		session =
			if count == NotRead {
				absent("not_read")
			} else if List.is_empty(pairs) {
				absent("no_stream")
			} else {
				rate_of(count, secs, Whole)
			}
		{ count, secs, session, watts: Dict.empty() }
	}

	# Each second (t - 1, t] of the stream, between two points of its 1 Hz
	# resampling, carrying the reading at its start.
	seconds : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	seconds = |pairs| {
		bound = Series.recording_bound(List.map(pairs, |p| I64.to_f64(p.t)))
		ones = Series.resample_1s_pairs_within(pairs, Hold, bound)
		List.keep_oks(List.map2(List.drop_last(ones, 1), List.drop_first(ones, 1), |a, b| { a, b }), |p| if (p.b.t - p.a.t == 1) Ok({ t: p.b.t, v: p.a.v }) else Err(Gap))
	}

	# whether second t falls inside a stretch
	inside : [Whole, Within(I64, I64)], I64 -> Bool
	inside = |span, t|
		match span {
			Whole => Bool.True
			Within(from, to) => t > from and t <= to
		}

	rate_of : Count, List({ t : I64, v : F64 }), [Whole, Within(I64, I64)] -> Rate
	rate_of = |count, secs, span| {
		sum = List.fold(secs, { n: 0.0, s: 0.0 }, |acc, p| if (p.v > 0.0 and inside(span, p.t)) { n: acc.n + 1.0, s: acc.s + p.v } else acc)
		if (sum.n > 0.0) { known: Bool.True, per_min: sum.s / sum.n * per_reading(count), reason_code: "" } else absent("no_reading")
	}

	# A block's rate, the seconds from `start_s` to `start_s + dur_s`; a
	# session without a rate gives its blocks its own reason.
	block : Read, I64, I64 -> Rate
	block = |r, start_s, dur_s|
		if (r.session.known) rate_of(r.count, r.secs, Within(start_s, start_s + dur_s)) else r.session

	# A row's stream with its meter's watts beside it, held to the same
	# seconds; any other sport's is left without, so it has no work a stroke.
	with_watts : Read, List({ t : I64, v : F64 }) -> Read
	with_watts = |r, watts|
		if (r.count == Strokes) { ..r, watts: Dict.from_list(List.map(seconds(List.keep_if(watts, |p| Series.valid_watts(p.v))), |p| (p.t, p.v))) } else r

	# A row's work a stroke over a stretch, in joules; Err for a stretch
	# with no second carrying both watts and a stroke, and for a stream
	# read without watts.
	per_stroke_j : Read, [Whole, Within(I64, I64)] -> Try(F64, [NoStroke])
	per_stroke_j = |r, span| {
		sums = List.fold(
			r.secs,
			{ j: 0.0, strokes: 0.0 },
			|acc, p|
				if p.v > 0.0 and inside(span, p.t) {
					match Dict.get(r.watts, p.t) {
						Ok(w) => { j: acc.j + w, strokes: acc.strokes + p.v / 60.0 }
						Err(_) => acc
					}
				} else {
					acc
				},
		)
		if (sums.strokes > 0.0 and sums.j > 0.0) Ok(sums.j / sums.strokes) else Err(NoStroke)
	}

	whole : F64 -> Str
	whole = |x| I64.to_str(x.round_to_i64_try().ok_or(0))

	# "88 rpm", "24 strokes/min", "172 steps/min"
	rate_text : Count, F64 -> Str
	rate_text = |c, per_min| "${whole(per_min)} ${unit_label(c)}"

	# "480 J a stroke"
	stroke_text : F64 -> Str
	stroke_text = |j| "${whole(j)} J a stroke"

	# The session's phrase, "cadence 88 rpm while pedalling", or its
	# absence, "cadence not recorded: no cadence stream"; "" for a sport
	# with no cadence.
	session_text : Read -> Str
	session_text = |r| rate_phrase(r.count, r.session)

	# a rate's phrase by what it counts, as session_text says it
	rate_phrase : Count, Rate -> Str
	rate_phrase = |c, s|
		if c == NotRead {
			""
		} else if s.known {
			"${name(c)} ${rate_text(c, s.per_min)} ${moving_words(c)}"
		} else {
			"${name(c)} not recorded: ${reason_text(c, s.reason_code)}"
		}

	# why a rate is absent, in words
	reason_text : Count, Str -> Str
	reason_text = |c, code| {
		stream = if (c == Strokes) "stroke-rate" else "cadence"
		if code == "no_stream" {
			"no ${stream} stream"
		} else if code == "no_reading" {
			"every ${stream} reading is 0"
		} else {
			""
		}
	}

	# The blocks' rates in order, "92 · 94 · 93 rpm"; "" when no block has one.
	blocks_text : Count, List(Rate) -> Str
	blocks_text = |c, rates| {
		known = List.keep_if(rates, |r| r.known)
		if (List.is_empty(known)) "" else "${Str.join_with(List.map(known, |r| whole(r.per_min)), " · ")} ${unit_label(c)}"
	}
}

# `n` samples a second apart from second `from`, each reading `v`
steady : I64, I64, F64 -> List({ t : I64, v : F64 })
steady = |from, n, v| Iter.fold((0.I64..<n).iter(), [], |acc, i| List.append(acc, { t: from + i, v }))

# A ride's rate is over the seconds that turn: ten minutes at 90 rpm and
# five coasting at 0 read 90, not 60; a run's strides read as steps.
expect {
	ride = Cadence.read("Ride", List.concat(steady(0, 600, 90.0), steady(600, 300, 0.0)))
	run = Cadence.read("TrailRun", steady(0, 600, 86.0))
	ride.session == { known: Bool.True, per_min: 90.0, reason_code: "" }
		and run.count == Steps and (run.session.per_min - 172.0).abs() < 0.001
		and Cadence.session_text(ride) == "cadence 90 rpm while pedalling"
		and Cadence.session_text(run) == "cadence 172 steps/min while moving"
}

# A Smart recording's sparse samples count for the seconds they stand for:
# 20 s at 80 held from one sample and one second at 100 read about 81, where
# the two samples alone would read 90.
expect {
	r = Cadence.read("Ride", [{ t: 0, v: 80.0 }, { t: 20, v: 100.0 }, { t: 21, v: 100.0 }])
	(r.session.per_min - 1700.0 / 21.0).abs() < 0.01
}

# No stream, a stream of zeros and a sport with no cadence are each their
# own absence, never a 0, and a session's absence is its blocks'.
expect {
	none = Cadence.read("Ride", [])
	zeros = Cadence.read("Rowing", steady(0, 300, 0.0))
	lift = Cadence.read("WeightTraining", steady(0, 300, 30.0))
	none.session == Cadence.absent("no_stream") and zeros.session == Cadence.absent("no_reading") and lift.session == Cadence.absent("not_read")
		and Cadence.session_text(none) == "cadence not recorded: no cadence stream"
		and Cadence.session_text(zeros) == "stroke rate not recorded: every stroke-rate reading is 0"
		and Cadence.session_text(lift) == ""
		and Cadence.block(none, 0, 60) == Cadence.absent("no_stream")
}

# A block reads the seconds inside it: four minutes at 28 strokes between
# rests at 20 read 28, and a block with nothing above zero has no rate.
expect {
	row = Cadence.read("Rowing", List.join([steady(0, 300, 20.0), steady(300, 240, 28.0), steady(540, 120, 0.0), steady(660, 60, 20.0)]))
	Cadence.block(row, 300, 240) == { known: Bool.True, per_min: 28.0, reason_code: "" }
		and Cadence.block(row, 540, 120) == Cadence.absent("no_reading")
		and Cadence.blocks_text(row.count, [Cadence.block(row, 300, 240), Cadence.block(row, 540, 120)]) == "28 strokes/min"
		and Cadence.blocks_text(row.count, []) == ""
}

# A row's work a stroke is its work over its strokes: 240 W at 24 strokes a
# minute is 600 J a stroke and 300 W is 750, over the seconds that carry
# both; a ride has none.
expect {
	watts = List.concat(steady(0, 300, 240.0), steady(300, 300, 300.0))
	bare = Cadence.read("Rowing", steady(0, 600, 24.0))
	row = Cadence.with_watts(bare, watts)
	ride = Cadence.with_watts(Cadence.read("Ride", steady(0, 600, 90.0)), watts)
	at = |r| match r {
		Ok(j) => j
		Err(_) => 0.0
	}
	(at(Cadence.per_stroke_j(row, Whole)) - 161700.0 / 239.6).abs() < 0.001
		and (at(Cadence.per_stroke_j(row, Within(100, 200))) - 600.0).abs() < 0.001
		and (at(Cadence.per_stroke_j(row, Within(400, 500))) - 750.0).abs() < 0.001
		and Cadence.per_stroke_j(bare, Whole) == Err(NoStroke)
		and Cadence.per_stroke_j(ride, Whole) == Err(NoStroke)
		and Cadence.stroke_text(600.0) == "600 J a stroke"
}
