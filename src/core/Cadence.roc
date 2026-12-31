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
# stride, so a run's reading is doubled to steps; a run whose readings are
# already steps is told apart by how fast they are (steps_already).
#
# A reading past what a body can do is the sensor, not the athlete, and is
# dropped as an impossible watt is (most). A zero is a second in which the
# cranks, the seat or the feet did not turn over: coasting, a stop, the
# rest between pieces. The average is over the seconds that read above
# zero, the rate the athlete moved at while moving. Each sample holds
# until the next within the recording's own bound (core
# Series.recording_bound), so a Smart recording's sparse samples count for
# the seconds they stand for and a pause counts for none.
#
# A block's rate is the same mean over the seconds from its start to the
# next block's start (spans): a session's segments meet, each starting
# where the one before it ends, so this reads every second of a block with
# a pause inside it, where the block's stored duration counts a pause as
# at most the 30 s a training-time sum bridges.
#
# A row's work a stroke is the work of its seconds over the strokes in
# them: each second's watts in joules, and each second's rate over sixty
# strokes, summed over the seconds that carry both a power meter's watts
# and a stroke.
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

	# The most a reading can be, in the count shown, each a labelled best
	# approximation (ADR 0026):
	#   revolutions  260 a minute. Pedalling torque falls about linearly
	#                with cadence, so power peaks at half the cadence of
	#                zero torque, and world-class track sprinters peak near
	#                130 rpm (Dorel et al. 2005, Int J Sports Med 26,
	#                "Torque and power-velocity relationships in cycling"),
	#                putting zero torque near 260.
	#   strokes      60 a minute. A stroke is a drive and a recovery, a
	#                racing start's drive lasts about half a second and its
	#                recovery no less, so no stroke is shorter than a second.
	#   steps        300 a minute. Elite sprinters' step rate tops out near
	#                five a second (Salo et al. 2011, Med Sci Sports Exerc
	#                43(6), "Elite sprinting: are athletes individually
	#                step-frequency or step-length reliant?").
	most : Count -> F64
	most = |c|
		match c {
			Revolutions => 260.0
			Strokes => 60.0
			Steps => 300.0
			NotRead => 0.0
		}

	# A run's readings are steps already when most of its positive readings
	# lie above 120 a minute: 120 strides is 240 steps, a rate no distance
	# runner holds for most of a session, where a run read in steps holds it
	# for most of one.
	steps_already : List({ t : I64, v : F64 }) -> Bool
	steps_already = |pairs| {
		tally = List.fold(pairs, { pos: 0, high: 0 }, |acc, p| if (p.v > 0.0) { pos: acc.pos + 1, high: if (p.v > 120.0) acc.high + 1 else acc.high } else acc)
		tally.pos > 0 and 2 * tally.high > tally.pos
	}

	# the readings in the count shown, the impossible ones dropped
	shown : Count, List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	shown = |c, pairs| {
		scale = if (c == Steps and !(steps_already(pairs))) 2.0 else 1.0
		List.keep_if(List.map(pairs, |p| { t: p.t, v: p.v * scale }), |p| p.v >= 0.0 and p.v <= most(c))
	}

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

	# A rate a minute with its flag; `reason_code` says why it is absent,
	# each as far as stride's copy of the recording can tell:
	#   no_streams         stride holds no stream for the session: not
	#                      fetched yet, or a summary-only import
	#   unreadable         its stored streams do not decode
	#   no_cadence_stored  its stored streams hold no cadence: the device
	#                      recorded none, or they were fetched before stride
	#                      asked Strava for cadence
	#   no_reading         no second of the stretch reads above zero
	#   not_read           a sport whose cadence stride does not read
	# "" when known.
	Rate : { known : Bool, per_min : F64, reason_code : Str }

	absent : Str -> Rate
	absent = |code| { known: Bool.False, per_min: 0.0, reason_code: code }

	# what stride holds of a session's streams
	Source : [Stored(List({ t : I64, v : F64 })), Unreadable, NoStreams]

	# A session's stream as the rates read it: what it counts, its held
	# seconds, its own rate and, for a row, its meter's watts at those
	# seconds.
	Read : { count : Count, secs : List({ t : I64, v : F64 }), session : Rate, watts : Dict(I64, F64) }

	read : Str, Source -> Read
	read = |sport, source| {
		count = count_of(sport)
		of = |secs, session| { count, secs, session, watts: Dict.empty() }
		if count == NotRead {
			of([], absent("not_read"))
		} else {
			match source {
				NoStreams => of([], absent("no_streams"))
				Unreadable => of([], absent("unreadable"))
				Stored(pairs) =>
					if List.is_empty(pairs) {
						of([], absent("no_cadence_stored"))
					} else {
						secs = seconds(shown(count, pairs))
						of(secs, rate_of(secs, Whole))
					}
			}
		}
	}

	# Each second (t - 1, t] of the stream, between two points of its 1 Hz
	# resampling, carrying the reading at its start; a step longer than the
	# recording's bound is a pause and carries none.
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

	rate_of : List({ t : I64, v : F64 }), [Whole, Within(I64, I64)] -> Rate
	rate_of = |secs, span| {
		sum = List.fold(secs, { n: 0.0, s: 0.0 }, |acc, p| if (p.v > 0.0 and inside(span, p.t)) { n: acc.n + 1.0, s: acc.s + p.v } else acc)
		if (sum.n > 0.0) { known: Bool.True, per_min: sum.s / sum.n, reason_code: "" } else absent("no_reading")
	}

	# The stretches a session's blocks cover, from their starts in order:
	# each from its start to the next block's start, the last to the end
	# of the recording.
	# a second past any recording's end
	recording_end : I64
	recording_end = 4_000_000_000

	spans : List(I64) -> List([Whole, Within(I64, I64)])
	spans = |starts| List.map_with_index(starts, |s, i| Within(s, (List.get(starts, i + 1)) ?? recording_end))

	# A block's rate over its stretch; a session without a rate gives its
	# blocks its own reason.
	block : Read, [Whole, Within(I64, I64)] -> Rate
	block = |r, span| if (r.session.known) rate_of(r.secs, span) else r.session

	# A row's stream with its watts beside it, held to the same seconds,
	# when they are a power meter's; any other sport, and watts that are
	# Strava's estimate, are left without, so they have no work a stroke.
	with_watts : Read, Bool, List({ t : I64, v : F64 }) -> Read
	with_watts = |r, measured, watts|
		if (r.count == Strokes and measured) { ..r, watts: Dict.from_list(List.map(seconds(List.keep_if(watts, |p| Series.valid_watts(p.v))), |p| (p.t, p.v))) } else r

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

	# "480 J of work a stroke"
	stroke_text : F64 -> Str
	stroke_text = |j| "${whole(j)} J of work a stroke"

	session_text : Read -> Str
	session_text = |r| rate_phrase(r.count, r.session)

	# The session's phrase, "cadence 88 rpm while pedalling", or what is
	# known of its absence, "cadence: none in stride's copy of this
	# recording"; "" for a sport with no cadence and for a session whose
	# streams stride does not hold.
	rate_phrase : Count, Rate -> Str
	rate_phrase = |c, s|
		if c == NotRead or s.reason_code == "no_streams" {
			""
		} else if s.known {
			"${name(c)} ${rate_text(c, s.per_min)} ${moving_words(c)}"
		} else {
			"${name(c)}: ${reason_text(c, s.reason_code)}"
		}

	# what is known of an absent rate, in words
	reason_text : Count, Str -> Str
	reason_text = |c, code| {
		stream = if (c == Strokes) "stroke-rate" else "cadence"
		if code == "no_cadence_stored" {
			"none in stride's copy of this recording"
		} else if code == "no_reading" {
			"every ${stream} reading is 0"
		} else if code == "unreadable" {
			"stride's copy of this recording does not decode"
		} else {
			""
		}
	}

	# the most blocks the trace lists one by one
	blocks_listed : U64
	blocks_listed = 6

	# The work blocks' rates: up to blocks_listed in order, a block without
	# a rate keeping its place as "-", "work blocks 92 · - · 94 rpm"; more
	# than that as their count and the range of those with a rate, "12 work
	# blocks, 158 to 164 steps/min"; "" when no block has a rate.
	blocks_text : Count, List(Rate) -> Str
	blocks_text = |c, rates| {
		known = List.keep_if(rates, |r| r.known)
		n = List.len(rates)
		if List.is_empty(known) {
			""
		} else if n <= blocks_listed {
			"work blocks ${Str.join_with(List.map(rates, |r| if (r.known) whole(r.per_min) else "-"), " · ")} ${unit_label(c)}"
		} else {
			first = (List.first(known)).map_ok(|r| r.per_min) ?? 0.0
			lo = List.fold(known, first, |m, r| F64.min(m, r.per_min))
			hi = List.fold(known, first, |m, r| F64.max(m, r.per_min))
			range = if (whole(lo) == whole(hi)) "all ${whole(lo)}" else "${whole(lo)} to ${whole(hi)}"
			"${U64.to_str(n)} work blocks, ${range} ${unit_label(c)}"
		}
	}
}

# `n` samples a second apart from second `from`, each reading `v`
steady : I64, I64, F64 -> List({ t : I64, v : F64 })
steady = |from, n, v| Iter.fold((0.I64..<n).iter(), [], |acc, i| List.append(acc, { t: from + i, v }))

at : Try(F64, [NoStroke]) -> F64
at = |r|
	match r {
		Ok(j) => j
		Err(_) => 0.0
	}

# Every cycling type reads revolutions, an indoor row strokes, every run
# steps, and a walk, an elliptical or a swim nothing.
expect
	List.map(["Ride", "VirtualRide", "EBikeRide", "GravelRide", "Handcycle"], Cadence.count_of) == [Revolutions, Revolutions, Revolutions, Revolutions, Revolutions]
		and List.map(["Rowing", "VirtualRow"], Cadence.count_of) == [Strokes, Strokes]
		and List.map(["Run", "TrailRun", "VirtualRun"], Cadence.count_of) == [Steps, Steps, Steps]
		and List.map(["Walk", "Hike", "Elliptical", "Swim", "WeightTraining"], Cadence.count_of) == [NotRead, NotRead, NotRead, NotRead, NotRead]

# A ride's rate is over the seconds that turn: ten minutes at 90 rpm and
# five coasting at 0 read 90, not 60; a run's strides read as steps.
expect {
	ride = Cadence.read("Ride", Stored(List.concat(steady(0, 600, 90.0), steady(600, 300, 0.0))))
	run = Cadence.read("TrailRun", Stored(steady(0, 600, 86.0)))
	ride.session == { known: Bool.True, per_min: 90.0, reason_code: "" }
		and run.count == Steps and (run.session.per_min - 172.0).abs() < 0.001
		and Cadence.session_text(ride) == "cadence 90 rpm while pedalling"
		and Cadence.session_text(run) == "cadence 172 steps/min while moving"
}

# A run recorded in steps is not doubled: 168 steps a minute running and
# 110 walking read as steps, where the same run in strides doubles.
expect {
	in_steps = Cadence.read("Run", Stored(List.concat(steady(0, 600, 168.0), steady(600, 300, 110.0))))
	in_strides = Cadence.read("Run", Stored(List.concat(steady(0, 600, 84.0), steady(600, 300, 55.0))))
	(in_steps.session.per_min - in_strides.session.per_min).abs() < 0.01 and (in_steps.session.per_min - (600.0 * 168.0 + 299.0 * 110.0) / 899.0).abs() < 0.01
}

# A reading past what a body can do is dropped and the reading before it
# holds through its second: a ride at 90 with a 255 glitch, a row at 24
# with a 120, a run at 170 steps with a 400, each still reads its rate.
expect {
	glitch = |v, bad| List.map_with_index(steady(0, 600, v), |p, i| if (i == 300) { ..p, v: bad } else p)
	ride = Cadence.read("Ride", Stored(glitch(90.0, 255.0)))
	bad_ride = Cadence.read("Ride", Stored(glitch(90.0, 300.0)))
	row = Cadence.read("Rowing", Stored(glitch(24.0, 120.0)))
	run = Cadence.read("Run", Stored(glitch(170.0, 400.0)))
	ride.session.per_min > 90.1 and bad_ride.session.per_min == 90.0 and row.session.per_min == 24.0 and run.session.per_min == 170.0
}

# A Smart recording's sparse samples count for the seconds they stand for:
# 20 s at 80 held from one sample and one second at 100 read about 81, where
# the two samples alone would read 90.
expect {
	r = Cadence.read("Ride", Stored([{ t: 0, v: 80.0 }, { t: 20, v: 100.0 }, { t: 21, v: 100.0 }]))
	(r.session.per_min - 1700.0 / 21.0).abs() < 0.01
}

# A pause counts for no seconds: five minutes at 80, two minutes with no
# sample, three at 100 read about 87 over the seconds recorded, where
# holding 80 through the pause would read about 86.
expect {
	r = Cadence.read("Ride", Stored(List.concat(steady(0, 300, 80.0), steady(420, 180, 100.0))))
	(r.session.per_min - (299.0 * 80.0 + 179.0 * 100.0) / 478.0).abs() < 0.01
}

# Each absence is its own code, never a 0, and the screen says only what is
# known: nothing for a session whose streams stride does not hold, and a
# session's absence is its blocks'.
expect {
	gone = Cadence.read("Ride", NoStreams)
	bad = Cadence.read("Ride", Unreadable)
	none = Cadence.read("Ride", Stored([]))
	zeros = Cadence.read("Rowing", Stored(steady(0, 300, 0.0)))
	lift = Cadence.read("WeightTraining", Stored(steady(0, 300, 30.0)))
	gone.session == Cadence.absent("no_streams") and bad.session == Cadence.absent("unreadable") and none.session == Cadence.absent("no_cadence_stored")
		and zeros.session == Cadence.absent("no_reading") and lift.session == Cadence.absent("not_read")
		and Cadence.session_text(gone) == ""
		and Cadence.session_text(bad) == "cadence: stride's copy of this recording does not decode"
		and Cadence.session_text(none) == "cadence: none in stride's copy of this recording"
		and Cadence.session_text(zeros) == "stroke rate: every stroke-rate reading is 0"
		and Cadence.session_text(lift) == ""
		and Cadence.block(none, Within(0, 60)) == Cadence.absent("no_cadence_stored")
}

# A block reads the seconds from its start to the next block's: four
# minutes at 28 strokes between rests at 20 read 28, and a block with
# nothing above zero has no rate.
expect {
	row = Cadence.read("Rowing", Stored(List.join([steady(0, 300, 20.0), steady(300, 240, 28.0), steady(540, 120, 0.0), steady(660, 60, 20.0)])))
	sp = Cadence.spans([0, 300, 540, 660])
	rates = List.map(sp, |s| Cadence.block(row, s))
	sp == [Within(0, 300), Within(300, 540), Within(540, 660), Within(660, Cadence.recording_end)]
		and List.map(rates, |r| r.per_min) == [20.0, 28.0, 0.0, 20.0]
		and !((List.get(rates, 2) ?? Cadence.absent("")).known)
}

# A block with a pause inside it reads both its sides: ten minutes at 90,
# five paused and ten at 95 are one block to the next block's start, where
# its stored duration, the pause counted as 30 s, would end it at 90.
expect {
	ride = Cadence.read("Ride", Stored(List.join([steady(0, 600, 90.0), steady(900, 600, 95.0), steady(1500, 300, 70.0)])))
	b = Cadence.block(ride, (List.first(Cadence.spans([0, 1500]))) ?? Whole)
	(b.per_min - (599.0 * 90.0 + 600.0 * 95.0) / 1199.0).abs() < 0.01 and (Cadence.block(ride, Within(0, 630))).per_min == 90.0
}

# The blocks keep their places: a block without a rate is a dash; past six
# blocks the line is their count and range.
expect {
	k = |v| { known: Bool.True, per_min: v, reason_code: "" }
	gap = Cadence.absent("no_reading")
	many = List.map(steady(0, 12, 0.0), |p| k(158.0 + I64.to_f64(p.t % 7)))
	Cadence.blocks_text(Revolutions, [k(92.0), gap, k(94.0)]) == "work blocks 92 · - · 94 rpm"
		and Cadence.blocks_text(Steps, many) == "12 work blocks, 158 to 164 steps/min"
		and Cadence.blocks_text(Strokes, List.repeat(k(28.0), 8)) == "8 work blocks, all 28 strokes/min"
		and Cadence.blocks_text(Revolutions, [gap, gap]) == ""
}

# A row's work a stroke is its work over its strokes: 240 W at 24 strokes a
# minute is 600 J a stroke and 300 W is 750, over the seconds that carry
# both; Strava's estimated watts, a glitch past 2,500 W and a ride give
# none of their own.
expect {
	watts = List.concat(steady(0, 300, 240.0), steady(300, 300, 300.0))
	bare = Cadence.read("Rowing", Stored(steady(0, 600, 24.0)))
	row = Cadence.with_watts(bare, Bool.True, watts)
	spiked = Cadence.with_watts(bare, Bool.True, List.map_with_index(watts, |p, i| if (i == 100) { ..p, v: 9999.0 } else p))
	ride = Cadence.with_watts(Cadence.read("Ride", Stored(steady(0, 600, 90.0))), Bool.True, watts)
	(at(Cadence.per_stroke_j(row, Whole)) - 161700.0 / 239.6).abs() < 0.001
		and (at(Cadence.per_stroke_j(row, Within(100, 200))) - 600.0).abs() < 0.001
		and (at(Cadence.per_stroke_j(row, Within(400, 500))) - 750.0).abs() < 0.001
		and (at(Cadence.per_stroke_j(spiked, Within(0, 300))) - 600.0).abs() < 0.001
		and Cadence.per_stroke_j(bare, Whole) == Err(NoStroke)
		and Cadence.per_stroke_j(Cadence.with_watts(bare, Bool.False, watts), Whole) == Err(NoStroke)
		and Cadence.per_stroke_j(ride, Whole) == Err(NoStroke)
		and Cadence.stroke_text(600.0) == "600 J of work a stroke"
}
