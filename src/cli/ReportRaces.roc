# ── a runner's race distances: the bests and what they predict ──────
#
# A read block beside Report.roc under ADR 0001, which `pace-curve` carries
# for a run: the fastest time over each race distance in the window (core
# Races.distances, stored by analyze through Curves.race_best and read off
# the activity_race_bests view), and a range for each distance without a
# hard best of its own, predicted from the nearest hard one (core
# Races.riegel_range), or why none is.
import Report
import Sql
import core.Races
import core.Sports
import pf.Path

ReportRaces :: [].{
	# One distance's best in the window: `known` is false, and its time,
	# activity and date are 0 and "", when no run in the window covered it.
	# `run_m` is the distance of the whole run the best lies in, so a best
	# inside a longer run is read as one. `hard` is whether that run stands
	# on a hard effort (ADR 0024) or a marked test.
	Best : { distance : Str, metres : F64, known : Bool, secs : F64, activity_id : I64, date : Str, run_m : F64, hard : Bool }

	# A distance's predicted range, the faster time first, read from the
	# fastest hard best over `from_distance`. `reads_fast` marks the
	# marathon, which Riegel's relation reads too fast.
	Prediction : { distance : Str, metres : F64, from_distance : Str, from_secs : F64, fast_s : F64, slow_s : F64, reads_fast : Bool }

	# The block: every distance's best in core Races' order, the
	# predictions, and when there are none why (`reason_code`), "" beside
	# any prediction.
	Block : { bests : List(Best), predictions : List(Prediction), reason_code : Str }

	# a best on record: one run's time over one distance, whether its run
	# stands on a hard effort or a test, and whether heart rate or a test
	# judged it at all
	Row : { distance : Str, secs : F64, activity_id : I64, date : Str, run_m : F64, hard : Bool, judged : Bool }

	# no block, for a curve that names no running sport
	none : Str -> Block
	none = |code| { bests: [], predictions: [], reason_code: code }

	# The block a window's rows give. Each distance's best is its fastest
	# row; its prediction source is its fastest hard row. A distance with a
	# hard best is its own measure; every other distance is predicted from
	# the nearest hard best within reach (core Races.source_for). With no
	# prediction the reason is the first that holds: no best at all
	# (`no_best`), no best heart rate or a test judged (`unjudged`), no
	# judged best hard (`no_hard_best`), every distance measured by a hard
	# best of its own (`all_measured`), or the hard bests too far from every
	# other distance (`out_of_reach`).
	block_of : List(Row) -> Block
	block_of = |rows| {
		any_row = |d| fastest(rows, d.key, |_| Bool.True)
		hard_row = |d| fastest(rows, d.key, |r| r.hard)
		bests = List.map(
			Races.distances,
			|d|
				match any_row(d) {
					Ok(r) => { distance: d.key, metres: d.metres, known: Bool.True, secs: r.secs, activity_id: r.activity_id, date: r.date, run_m: r.run_m, hard: r.hard }
					Err(_) => { distance: d.key, metres: d.metres, known: Bool.False, secs: 0.0, activity_id: 0, date: "", run_m: 0.0, hard: Bool.False }
				},
		)
		hard = List.keep_oks(Races.distances, |d| hard_row(d).map_ok(|r| { key: d.key, metres: d.metres, secs: r.secs }))
		hard_keys = List.map(hard, |h| h.key)
		predictions = List.keep_oks(
			List.keep_if(Races.distances, |d| !(List.contains(hard_keys, d.key))),
			|d| {
				src = Races.source_for(d.key, hard_keys)?
				from = (List.first(List.keep_if(hard, |h| h.key == src.key))).map_err(|_| NoSource)?
				r = Races.riegel_range(from.secs, from.metres, d.metres)
				Ok({ distance: d.key, metres: d.metres, from_distance: from.key, from_secs: from.secs, fast_s: r.fast_s, slow_s: r.slow_s, reads_fast: Races.reads_fast(d.key) })
			},
		)
		reason_code =
			if !(List.is_empty(predictions)) {
				""
			} else if List.is_empty(rows) {
				"no_best"
			} else if !(List.any(rows, |r| r.judged)) {
				"unjudged"
			} else if List.is_empty(hard) {
				"no_hard_best"
			} else if List.len(hard) == List.len(Races.distances) {
				"all_measured"
			} else {
				"out_of_reach"
			}
		{ bests, predictions, reason_code }
	}

	# the fastest of the rows over one distance that `pick` keeps
	fastest : List(Row), Str, (Row -> Bool) -> Try(Row, [NoRow])
	fastest = |rows, key, pick|
		List.fold(
			List.keep_if(rows, |r| r.distance == key and pick(r)),
			Err(NoRow),
			|acc, r|
				match acc {
					Ok(b) if b.secs <= r.secs => acc
					_ => Ok(r)
				},
		)

	# The window's race-distance block for a run sport at a setting: `view`
	# filters the activity_race_bests rows, aliased `a`, as the pace curve's
	# other blocks are filtered (ReportHealth.pace_filters). A run's hard
	# effort is ADR 0024's judgement of its best 20 minutes, or a marked
	# test (Report.fit_hard_at_sql at the 20-minute rung); heart rate judged
	# it when its best 20 minutes carry a judgement at all.
	race_block! : Str, Str, Str, { frag : Str, binds : List(Sql.Binding) } => Try(Block, _)
	race_block! = |path, cutoff, sport, view|
		if Str.is_empty(sport) {
			Ok(none("no_sport"))
		} else if Sports.canonical(sport) != Sports.canonical("Run") {
			Ok(none("not_running"))
		} else {
			rows = Sql.query_many!({
				path: Path.utf8(path),
				query: \\SELECT CAST(a.distance AS TEXT) AS d, CAST(a.secs AS REAL) AS s, a.activity_id AS id, CAST(a.day AS TEXT) AS day, CAST(a.run_m AS REAL) AS run_m,
					\\       CASE WHEN ${Report.fit_hard_at_sql(1200, Speed)} THEN 1 ELSE 0 END AS hard,
					\\       CASE WHEN m.best_20min_z4_s IS NOT NULL OR t.activity_id IS NOT NULL THEN 1 ELSE 0 END AS judged
					\\FROM activity_race_bests a
					\\JOIN activity_metrics m ON m.activity_id = a.activity_id
					\\LEFT JOIN threshold_tests t ON t.activity_id = a.activity_id
					\\WHERE a.start_local >= :cutoff${view.frag}
					\\ORDER BY a.start_local, a.activity_id
				,
				bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], view.binds),
				rows: |cols| |stmt| {
					d = Sql.str("d")(cols)(stmt)?
					s = Sql.f64("s")(cols)(stmt)?
					id = Sql.i64("id")(cols)(stmt)?
					day = Sql.str("day")(cols)(stmt)?
					run_m = Sql.f64("run_m")(cols)(stmt)?
					hard = Sql.i64("hard")(cols)(stmt)?
					judged = Sql.i64("judged")(cols)(stmt)?
					Ok({ distance: d, secs: s, activity_id: id, date: day, run_m, hard: hard == 1, judged: judged == 1 })
				},
			})?
			Ok(block_of(rows))
		}
}

# a row of the window, for the expects
row = |distance, secs, hard, judged| { distance, secs, activity_id: 1, date: "2026-12-01", run_m: 12000.0, hard, judged }

# A beginner who has run 5 km easily, and never 10 km, sees her 1 km and 5
# km bests and no time for the rest, and no prediction, since heart rate
# judged every run easy
expect {
	b = ReportRaces.block_of([row("1k", 400.0, Bool.False, Bool.True), row("mile", 650.0, Bool.False, Bool.True), row("5k", 2000.0, Bool.False, Bool.True), row("5k", 2100.0, Bool.False, Bool.True)])
	List.map(b.bests, |x| x.known) == [Bool.True, Bool.True, Bool.True, Bool.False, Bool.False, Bool.False]
		and List.map(List.keep_if(b.bests, |x| x.known), |x| x.secs) == [400.0, 650.0, 2000.0]
		and List.is_empty(b.predictions) and b.reason_code == "no_hard_best"
}

# The same bests with no heart rate and no test say so, and no run at all
# says that
expect ReportRaces.block_of([row("5k", 2000.0, Bool.False, Bool.False)]).reason_code == "unjudged"
expect ReportRaces.block_of([]).reason_code == "no_best" and List.len(ReportRaces.block_of([]).bests) == 6

# A hard 5 km of 25:00 predicts the 10 km and nothing two races up; the
# fastest 5 km, an easy one, is the best shown, and the hard one predicts
expect {
	b = ReportRaces.block_of([row("5k", 1500.0, Bool.True, Bool.True), row("5k", 1490.0, Bool.False, Bool.True), row("1k", 270.0, Bool.False, Bool.True)])
	five = List.first(List.keep_if(b.bests, |x| x.distance == "5k"))
	match (five, b.predictions) {
		(Ok(f), [p]) => f.secs == 1490.0 and !(f.hard) and p.distance == "10k" and p.from_distance == "5k" and p.from_secs == 1500.0 and p.fast_s < p.slow_s and !(p.reads_fast) and b.reason_code == ""
		_ => Bool.False
	}
}

# A hard half marathon predicts the marathon, with the caveat, and the 10
# km below it; a hard best at every distance leaves nothing to predict, and
# a hard 1 km alone predicts the mile and nothing else
expect {
	half = ReportRaces.block_of([row("half", 6000.0, Bool.True, Bool.True)])
	every = ReportRaces.block_of(List.map(["1k", "mile", "5k", "10k", "half", "marathon"], |k| row(k, 1000.0, Bool.True, Bool.True)))
	one = ReportRaces.block_of([row("1k", 300.0, Bool.True, Bool.True)])
	List.map(half.predictions, |p| (p.distance, p.reads_fast)) == [("10k", Bool.False), ("marathon", Bool.True)]
		and every.reason_code == "all_measured"
		and List.map(one.predictions, |p| p.distance) == ["mile"]
}

# A hard 1 km beside an easy 5 km and an easy 10 km predicts only the mile;
# hard bests at the marathon and up to 5 km predict the 10 km from the 5 km
# and the half from the marathon; a hard 1 km and a hard mile reach no
# road race, and say so
expect {
	b = ReportRaces.block_of([row("1k", 300.0, Bool.True, Bool.True), row("5k", 2000.0, Bool.False, Bool.True), row("10k", 4100.0, Bool.False, Bool.True)])
	far = ReportRaces.block_of([row("marathon", 14000.0, Bool.True, Bool.True), row("1k", 300.0, Bool.True, Bool.True), row("mile", 500.0, Bool.True, Bool.True), row("5k", 1500.0, Bool.True, Bool.True)])
	List.map(b.predictions, |p| p.distance) == ["mile"] and List.map(far.predictions, |p| p.distance) == ["10k", "half"]
		and ReportRaces.block_of([row("1k", 300.0, Bool.True, Bool.True), row("mile", 500.0, Bool.True, Bool.True)]).reason_code == "out_of_reach"
}
