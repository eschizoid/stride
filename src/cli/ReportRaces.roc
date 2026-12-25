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
import Thresholds
import core.Races
import core.Sports
import pf.Path

ReportRaces :: [].{
	# One distance in the window. `status` is `timed` when a run holds a
	# best over it, `known` true and `secs` its time; otherwise `known` is
	# false, `secs` 0, and the status says why there is no time, the first
	# that holds: `not_scored` (a run long enough that analyze has not read
	# for its race distances yet), `not_timed` (a run recorded the distance
	# and no stretch of it unbroken by a GPS jump), `short` (the longest run
	# recorded a little less, core Races.short_share of it or more) or
	# `not_run`. `activity_id`, `date` and `run_m` name the run the best
	# lies in, or the run the status is about, so a best inside a longer run
	# is read as one; 0, "" and 0 with `not_run`. `hard` is whether the best
	# stood on a hard effort by its own heart rate (Thresholds.race_hard) or
	# lies in a marked test.
	Best : { distance : Str, metres : F64, status : Str, known : Bool, secs : F64, activity_id : I64, date : Str, run_m : F64, hard : Bool }

	# A distance's predicted range, the faster time first, read from the
	# fastest hard best over `from_distance`. `reads_fast` marks the
	# marathon, which Riegel's relation reads too fast.
	Prediction : { distance : Str, metres : F64, from_distance : Str, from_secs : F64, fast_s : F64, slow_s : F64, reads_fast : Bool }

	# The block: every distance in core Races' order, the predictions, and
	# when there are none why (`reason_code`), "" beside any prediction.
	Block : { bests : List(Best), predictions : List(Prediction), reason_code : Str }

	# a row of activity_race_bests: one run over one distance, its status
	# there, whether a timed best stood on a hard effort or a test, and
	# whether heart rate or a test judged it at all
	Row : { distance : Str, status : Str, secs : F64, activity_id : I64, date : Str, run_m : F64, hard : Bool, judged : Bool }

	# no block, for a curve that names no running sport
	none : Str -> Block
	none = |code| { bests: [], predictions: [], reason_code: code }

	# the first row of one distance and status: the fastest of
	# the timed, the longest of the others
	first_of : List(Row), Str, Str -> Try(Row, [NoRow])
	first_of = |rows, key, status|
		List.fold(
			List.keep_if(rows, |r| r.distance == key and r.status == status),
			Err(NoRow),
			|acc, r|
				match acc {
					Ok(b) if (if (status == "timed") b.secs <= r.secs else b.run_m >= r.run_m) => acc
					_ => Ok(r)
				},
		)

	# the fastest hard best over one distance
	fastest_hard : List(Row), Str -> Try(Row, [NoRow])
	fastest_hard = |rows, key| first_of(List.keep_if(rows, |r| r.hard), key, "timed")

	# One distance's entry: its fastest best, else the first status without
	# a time that holds.
	best_of : List(Row), Races.Distance -> Best
	best_of = |rows, d| {
		entry = |r, status| { distance: d.key, metres: d.metres, status, known: status == "timed", secs: if (status == "timed") r.secs else 0.0, activity_id: r.activity_id, date: r.date, run_m: r.run_m, hard: status == "timed" and r.hard }
		found = List.fold(
			["timed", "not_scored", "not_timed", "short"],
			Err(NoRow),
			|acc, status|
				match acc {
					Ok(_) => acc
					Err(_) => first_of(rows, d.key, status).map_ok(|r| entry(r, status))
				},
		)
		found ?? { distance: d.key, metres: d.metres, status: "not_run", known: Bool.False, secs: 0.0, activity_id: 0, date: "", run_m: 0.0, hard: Bool.False }
	}

	# The block a window's rows give. A distance with a hard best is its own
	# measure; every other distance is predicted from the nearest hard best
	# within reach (core Races.source_for), unless the athlete has already
	# run it in a time inside or under the range, which then stands as what
	# the athlete holds. With no prediction the reason is the first that
	# holds: no timed best, with runs not read yet (`not_scored`) or none
	# (`no_best`); no best heart rate or a test judged (`unjudged`); no
	# judged best hard (`no_hard_best`); every distance measured by a hard
	# best of its own (`all_measured`); a time already run at every
	# distance a hard best reaches (`already_run`); or the hard bests too
	# far from every other distance (`out_of_reach`).
	block_of : List(Row) -> Block
	block_of = |rows| {
		timed = List.keep_if(rows, |r| r.status == "timed")
		bests = List.map(Races.distances, |d| best_of(rows, d))
		hard = List.keep_oks(Races.distances, |d| fastest_hard(timed, d.key).map_ok(|r| { key: d.key, metres: d.metres, secs: r.secs }))
		hard_keys = List.map(hard, |h| h.key)
		ranged = List.keep_oks(
			List.keep_if(Races.distances, |d| !(List.contains(hard_keys, d.key))),
			|d| {
				src = Races.source_for(d.key, hard_keys)?
				from = (List.first(List.keep_if(hard, |h| h.key == src.key))).map_err(|_| NoSource)?
				r = Races.riegel_range(from.secs, from.metres, d.metres)
				Ok({ distance: d.key, metres: d.metres, from_distance: from.key, from_secs: from.secs, fast_s: r.fast_s, slow_s: r.slow_s, reads_fast: Races.reads_fast(d.key) })
			},
		)
		run_in = |p| List.any(bests, |b| b.distance == p.distance and b.known and b.secs <= p.slow_s)
		predictions = List.keep_if(ranged, |p| !(run_in(p)))
		reason_code =
			if !(List.is_empty(predictions)) {
				""
			} else if List.is_empty(timed) {
				if (List.any(rows, |r| r.status == "not_scored")) "not_scored" else "no_best"
			} else if !(List.any(timed, |r| r.judged)) {
				"unjudged"
			} else if List.is_empty(hard) {
				"no_hard_best"
			} else if List.len(hard) == List.len(Races.distances) {
				"all_measured"
			} else if !(List.is_empty(ranged)) {
				"already_run"
			} else {
				"out_of_reach"
			}
		{ bests, predictions, reason_code }
	}

	# The window's race-distance block for a run sport at a setting: `view`
	# filters the activity_race_bests rows, aliased `a`, as the pace curve's
	# other blocks are filtered (ReportHealth.pace_filters). A best stood on
	# a hard effort by the heart rate over its own seconds
	# (Thresholds.race_hard_sql), or when its run is a marked test.
	race_block! : Str, Str, Str, { frag : Str, binds : List(Sql.Binding) } => Try(Block, _)
	race_block! = |path, cutoff, sport, view|
		if Str.is_empty(sport) {
			Ok(none("no_sport"))
		} else if Sports.canonical(sport) != Sports.canonical("Run") {
			Ok(none("not_running"))
		} else {
			rows = Sql.query_many!({
				path: Path.utf8(path),
				query: \\SELECT CAST(a.distance AS TEXT) AS d, CAST(a.status AS TEXT) AS st, CAST(COALESCE(a.secs, 0) AS REAL) AS s, a.activity_id AS id, CAST(a.day AS TEXT) AS day, CAST(a.run_m AS REAL) AS run_m,
					\\       CASE WHEN t.activity_id IS NOT NULL OR ${Thresholds.race_hard_sql("a.z4_s", "a.secs")} THEN 1 ELSE 0 END AS hard,
					\\       CASE WHEN a.z4_s IS NOT NULL OR t.activity_id IS NOT NULL THEN 1 ELSE 0 END AS judged
					\\FROM activity_race_bests a
					\\LEFT JOIN threshold_tests t ON t.activity_id = a.activity_id
					\\WHERE a.start_local >= :cutoff${view.frag}
					\\ORDER BY a.start_local, a.activity_id
				,
				bindings: List.concat([{ name: ":cutoff", value: String(cutoff) }], view.binds),
				rows: |cols| |stmt| {
					d = Sql.str("d")(cols)(stmt)?
					st = Sql.str("st")(cols)(stmt)?
					s = Sql.f64("s")(cols)(stmt)?
					id = Sql.i64("id")(cols)(stmt)?
					day = Sql.str("day")(cols)(stmt)?
					run_m = Sql.f64("run_m")(cols)(stmt)?
					hard = Sql.i64("hard")(cols)(stmt)?
					judged = Sql.i64("judged")(cols)(stmt)?
					Ok({ distance: d, status: st, secs: s, activity_id: id, date: day, run_m, hard: hard == 1, judged: judged == 1 })
				},
			})?
			Ok(block_of(rows))
		}
}

# a timed row of the window, for the expects
row = |distance, secs, hard, judged| { distance, status: "timed", secs, activity_id: 1, date: "2026-12-01", run_m: 12000.0, hard, judged }

# a row without a time, of a run of `run_m`
untimed = |distance, status, run_m| { distance, status, secs: 0.0, activity_id: 2, date: "2026-12-02", run_m, hard: Bool.False, judged: Bool.False }

# A beginner who has run 5 km easily, and never 10 km, sees her 1 km and 5
# km bests and no time for the rest, and no prediction, since heart rate
# judged every best easy
expect {
	b = ReportRaces.block_of([row("1k", 400.0, Bool.False, Bool.True), row("mile", 650.0, Bool.False, Bool.True), row("5k", 2000.0, Bool.False, Bool.True), row("5k", 2100.0, Bool.False, Bool.True)])
	List.map(b.bests, |x| x.status) == ["timed", "timed", "timed", "not_run", "not_run", "not_run"]
		and List.map(List.keep_if(b.bests, |x| x.known), |x| x.secs) == [400.0, 650.0, 2000.0]
		and List.is_empty(b.predictions) and b.reason_code == "no_hard_best"
}

# A distance without a time says why: a 5 km race recorded as 4.98 km is
# just short and names its recorded distance, a 10 km whose recording
# jumped is recorded and not timed, and a half the run of which analyze has
# not read yet is not scored; a window whose runs are all unread says that
expect {
	b = ReportRaces.block_of([row("1k", 300.0, Bool.False, Bool.True), untimed("5k", "short", 4980.0), untimed("10k", "not_timed", 10100.0), untimed("half", "not_scored", 21500.0)])
	unread = ReportRaces.block_of([untimed("1k", "not_scored", 6000.0)])
	List.map(b.bests, |x| x.status) == ["timed", "not_run", "short", "not_timed", "not_scored", "not_run"]
		and List.map(List.keep_if(b.bests, |x| x.status == "short"), |x| x.run_m) == [4980.0]
		and unread.reason_code == "not_scored"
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

# A prediction is never slower than a time already run: a hard 5 km of
# 25:00 predicts the 10 km at 51:46 to 52:51, so an easy 10 km of 52:00
# already run stands in its place, and one of 55:00 leaves the range
expect {
	ran = |secs| ReportRaces.block_of([row("5k", 1500.0, Bool.True, Bool.True), row("10k", secs, Bool.False, Bool.True)])
	List.is_empty((ran(3120.0)).predictions) and (ran(3120.0)).reason_code == "already_run"
		and List.map((ran(3300.0)).predictions, |p| p.distance) == ["10k"]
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
