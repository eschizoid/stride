import core.Bus
import core.ExerciseWords
import core.RepMax
import core.StrengthTrend
import core.Sports
import rr.Sqlite
import DbKit

DbLifts :: [].{
	# The lifts tab's queries, each beside its row decoder: a session's sets,
	# and the lifts, weeks and tonnage the tab draws.

	# the same rows the CLI's activity screen prints, computed by the same
	# core.Series body; the split length comes from the caller, who owns the
	# athlete's units. Altitude and HR pass empty - the panel beside a trace
	# says distance and pace, and the trace itself already tells the effort.
	# A strength session's stored sets, in the order strength_sets keeps them
	# (one row per run of identical sets, as either adapter writes it), and
	# whether its description holds text that yielded no rows: the fact
	# `stride strength` counts as pasted_unparsed, distinct from never pasted.
	# `per_side` marks a set written for each side in turn, whose stored
	# count covers both sides; a row stored before that was kept reads
	# False, and prints as stored until the next analyze rebuilds it.
	SetRow : { exercise : Str, sets : I64, reps : I64, kg : F64, hold_s : I64, per_side : Bool }
	StrengthLog : { rows : List(SetRow), pasted : Bool }
	load_sets! : Sqlite.Database, I64 => StrengthLog
	load_sets! = |db, aid| load_sets_as!(db, aid, |ex| DbKit.named(ex, "lift"))

	# the same with each name as `name` makes it: drawn, for the trace's set
	# line, or as stored, for the lifts page, which holds a lift by its stored
	# name
	load_sets_as! : Sqlite.Database, I64, (Str -> Str) => StrengthLog
	load_sets_as! = |db, aid, name| {
		rows = match db.query!("SELECT CAST(exercise AS TEXT) AS sx, CAST(COALESCE(sets, 0) AS INTEGER) AS sn, CAST(COALESCE(reps, 0) AS INTEGER) AS sr, CAST(COALESCE(weight_kg, 0) AS REAL) AS skg, CAST(COALESCE(hold_s, 0) AS INTEGER) AS shs, CAST(COALESCE(per_side, 0) AS INTEGER) AS sps FROM strength_sets WHERE activity_id = :a ORDER BY ordinal", [{ name: ":a", value: Integer(aid) }]) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("sx") ? |_| "bad sx"
						sn = r.i64("sn") ? |_| "bad sn"
						sr = r.i64("sr") ? |_| "bad sr"
						kg = r.f64("skg") ? |_| "bad skg"
						hs = r.i64("shs") ? |_| "bad shs"
						sps = r.i64("sps") ? |_| "bad sps"
						Ok({ exercise: name(ex), sets: sn, reps: sr, kg, hold_s: hs, per_side: sps == 1 })
					},
				)
		}
		pasted = match db.query!("SELECT (COALESCE(CAST(description AS TEXT), '') <> '') AS pz FROM strength_notes WHERE activity_id = :a", [{ name: ":a", value: Integer(aid) }]) {
			Ok(rs) => match List.first(rs) {
				Ok(r) => (r.i64("pz") ?? 0) == 1
				Err(_) => Bool.False
			}
			Err(_) => Bool.False
		}
		{ rows, pasted }
	}

	# ── the strength view's data. The strength family is Sports' own, under
	# its head sport type, the same head activity_family_month files every
	# strength session under, so Workout and WeightTraining read as one.
	LiftPt : { day : Str, kg : F64 }

	# A lift's latest estimated one-rep max (core.RepMax): the estimate of the
	# newest day that gives one, with the reps it was made from and whether
	# they are past the reliable range. With none: every rep set ran past
	# the rep ceiling, the lift was only held, or a set's sides are unknown
	# because it was stored before that was kept.
	E1rm : [Est({ kg : F64, reps : I64, approx : Bool }), OverCeiling, HoldsOnly, Unread]

	# A lift: its heaviest weight a day, its latest estimated one-rep max,
	# and the trend of its daily estimates (core.StrengthTrend, the rule
	# `stride strength` reads too); the days it was logged on with any set,
	# the newest of them, its sets in the newest session that logged it, and
	# for a lift logged without a weight what there is to chart instead.
	# Every lift ever logged is one, weighted or not: a lift with no weighted
	# set has no points.
	Lift : { exercise : Str, points : List(LiftPt), e1rm : E1rm, trend : StrengthTrend.Trend, days : U64, last_day : Str, last_sets : List(SetRow), body : Body }

	# What a lift logged without a weight can chart: the most reps in one
	# set a day (one side's, for a set done per side), else the longest hold
	# a day in seconds, else nothing. A day with a weighted set adds nothing
	# here; a lift with any weighted point charts its weights.
	BodyPt : { day : Str, n : I64 }
	Body : [Reps(List(BodyPt)), Holds(List(BodyPt)), NoBody]

	# one stored set run with its day and session, as the lift book reads it
	SetLine : { day : Str, aid : I64, row : SetRow }

	# an open strength session the plan holds from today on, its day and
	# the words of its detail
	PlanDay : { day : Str, detail : Str }

	# one loaded rep set of a lift on a day, as the estimate reads it
	RepRow : { exercise : Str, day : Str, set : RepMax.Logged }
	StrengthWeek : { mon : Str, total : I64, with_sets : I64 }
	TonMonth : { month : Str, kg : F64, covered : I64, total : I64, partial : Bool }
	LastLift : { id : I64, day : Str, name : Str, log : StrengthLog }
	Unlogged : { day : Str, name : Str }
	StrengthView : { lifts : List(Lift), ids : List({ lift : Str, id : Str }), last : LastLift, unlogged : List(Unlogged), weeks : List(StrengthWeek), tonnage : List(TonMonth), plan : List(PlanDay), today : Str, mass : [Metric, Imperial] }

	empty_strength_view : StrengthView
	empty_strength_view = { lifts: [], ids: [], last: { id: -1, day: "", name: "", log: { rows: [], pasted: Bool.False } }, unlogged: [], weeks: [], tonnage: [], plan: [], today: "", mass: Metric }

	# Which session the strength view shows: the newest one with sets stored,
	# and every newer session that has none, so a class taken without logging
	# never hides the last lifting the athlete did record. Sessions arrive
	# newest first; with none logged the newest is shown with its absence.
	RecentLift : { id : I64, day : Str, name : Str, has_sets : Bool }
	pick_last : List(RecentLift) -> { shown : [Shown(RecentLift), NoneYet], newer : List(Unlogged) }
	pick_last = |recent| {
		newer = List.map(List.take_first(recent, (List.find_first_index(recent, |r| r.has_sets)).ok_or(0)), |r| { day: r.day, name: r.name })
		shown = match List.find_first(recent, |r| r.has_sets) {
			Ok(r) => Shown(r)
			Err(_) =>
				match List.first(recent) {
					Ok(r) => Shown(r)
					Err(_) => NoneYet
				}
		}
		{ shown, newer }
	}

	strength_head : Str
	strength_head = (List.first(Sports.family("strength"))).ok_or("WeightTraining")

	# rows of (exercise, day, heaviest weight that day), ordered by exercise
	# then day, folded into one Lift per exercise, each with its latest
	# estimated one-rep max from its loaded rep sets (`latest_e1rm`) and the
	# trend of its daily estimates (`daily_e1rm`). Every lift is kept, one
	# logged on a single day among them: it has no trend yet, and the view
	# draws it without one.
	lifts_from_rows : List({ exercise : Str, day : Str, kg : F64 }), List(RepRow), I64 -> List(Lift)
	lifts_from_rows = |rows, reps, today| {
		by_lift = List.fold(
			rows,
			[],
			|acc, r|
				match List.last(acc) {
					Ok(l) if l.exercise == r.exercise => List.append(List.take_first(acc, List.len(acc) - 1), { ..l, points: List.append(l.points, { day: r.day, kg: r.kg }) })
					_ => List.append(acc, { exercise: r.exercise, points: [{ day: r.day, kg: r.kg }], e1rm: HoldsOnly, trend: NoEstimate, days: 0, last_day: "", last_sets: [], body: NoBody })
				},
		)
		keyed = List.map_with_index(by_lift, |l, i| { l, rank: lift_rank(l, i) })
		in_order = List.all(List.map2(keyed, List.drop_first(keyed, 1), |a, b| lift_order(a.rank, b.rank) != After), |ok| ok)
		List.map(
			if (in_order) keyed else List.sort_with(keyed, |a, b| lift_order(a.rank, b.rank)),
			|e| {
				own = List.keep_if(reps, |r| r.exercise == e.l.exercise)
				{ ..e.l, e1rm: latest_e1rm(own), trend: StrengthTrend.trend(daily_e1rm(own), today) }
			},
		)
	}

	# Every lift ever logged, from its stored set runs ordered by exercise,
	# then session start, then the runs' order: one Lift per exercise, its
	# weighted numbers from `weighted` (lifts_from_rows) when it has any,
	# the days it was logged on, the newest of them, its runs in the newest
	# session that logged it, and what a lift with no weight charts. Ordered
	# as the weighted lifts are (lift_order): the newest day first, then the
	# lift logged on more days, then the name.
	lift_book : List(Lift), List({ exercise : Str, line : SetLine }) -> List(Lift)
	lift_book = |weighted, lines| {
		groups = List.fold_with_index(
			lines,
			[],
			|acc, l, i|
				match List.last(acc) {
					Ok(g) if g.exercise == l.exercise => (List.set(acc, List.len(acc) - 1, { ..g, len: g.len + 1 })) ?? acc
					_ => List.append(acc, { exercise: l.exercise, start: i, len: 1 })
				},
		)
		book = List.map(
			groups,
			|g| {
				mine = List.map(List.sublist(lines, { start: g.start, len: g.len }), |x| x.line)
				newest = (List.last(mine)) ?? { day: "", aid: -1, row: { exercise: g.exercise, sets: 0, reps: 0, kg: 0.0, hold_s: 0, per_side: Bool.False } }
				days = List.fold(mine, [], |acc, x| if (((List.last(acc)) ?? "") == x.day) acc else List.append(acc, x.day))
				base = (List.find_first(weighted, |w| w.exercise == g.exercise)) ?? { exercise: g.exercise, points: [], e1rm: HoldsOnly, trend: NoEstimate, days: 0, last_day: "", last_sets: [], body: NoBody }
				{ ..base, days: List.len(days), last_day: newest.day, last_sets: List.map(List.keep_if(mine, |x| x.aid == newest.aid), |x| x.row), body: body_of(mine) }
			},
		)
		keyed = List.map_with_index(book, |l, i| { l, rank: { days: l.days, last: day_key(l.last_day), at: i } })
		in_order = List.all(List.map2(keyed, List.drop_first(keyed, 1), |a, b| lift_order(a.rank, b.rank) != After), |ok| ok)
		List.map(if (in_order) keyed else List.sort_with(keyed, |a, b| lift_order(a.rank, b.rank)), |e| e.l)
	}

	# What a lift's unweighted runs chart, days in order: the most reps in
	# one set a day, one side's for a run done per side, else the longest
	# hold a day, else nothing
	body_of : List(SetLine) -> Body
	body_of = |mine| {
		best = |pick| List.fold(
			mine,
			[],
			|acc, x| {
				n = pick(x.row)
				if (x.row.kg > 0.0 or n <= 0) acc
				else match List.last(acc) {
					Ok(p) if p.day == x.day => (List.set(acc, List.len(acc) - 1, { day: p.day, n: I64.max(p.n, n) })) ?? acc
					_ => List.append(acc, { day: x.day, n })
				}
			},
		)
		reps = best(|r| if (r.hold_s > 0) 0 else if (r.per_side) r.reps // 2 else r.reps)
		holds = best(|r| r.hold_s)
		if (!(List.is_empty(reps))) Reps(reps) else if (!(List.is_empty(holds))) Holds(holds) else NoBody
	}

	# One lift's latest estimated one-rep max from its loaded rep sets, in
	# any order: the newest day whose sets give an estimate (RepMax.best).
	# With none, a set whose sides are unknown makes it Unread, any other
	# rep set means every one ran past the ceiling, and no rep set at all
	# means the lift was only held.
	latest_e1rm : List(RepRow) -> E1rm
	latest_e1rm = |reps| {
		days = List.fold(reps, [], |acc, r| if (List.contains(acc, r.day)) acc else List.append(acc, r.day))
		found = List.fold(
			days,
			Err(NoneYet),
			|acc, d|
				match RepMax.best(List.map(List.keep_if(reps, |r| r.day == d), |r| r.set)) {
					Ok(b) =>
						match acc {
							Ok(prev) if day_key(prev.day) > day_key(d) => acc
							_ => Ok({ day: d, best: b })
						}
					Err(_) => acc
				},
		)
		match found {
			Ok(f) => Est({ kg: f.best.kg, reps: f.best.reps, approx: f.best.approx })
			Err(_) =>
				if List.any(reps, |r| r.set.per_side == Unknown) {
					Unread
				} else if List.is_empty(reps) {
					HoldsOnly
				} else {
					OverCeiling
				}
		}
	}

	# One lift's estimate a day from its loaded rep sets, in any order: each
	# day's RepMax.best, the days that give none left out.
	daily_e1rm : List(RepRow) -> List(StrengthTrend.Day)
	daily_e1rm = |reps| {
		days = List.fold(reps, [], |acc, r| if (List.contains(acc, r.day)) acc else List.append(acc, r.day))
		List.keep_oks(days, |d| RepMax.best(List.map(List.keep_if(reps, |r| r.day == d), |r| r.set)).map_ok(|b| { day: d, kg: b.kg, approx: b.approx }))
	}

	# a YYYY-MM-DD day as the number YYYYMMDD, for ordering
	day_key : Str -> I64
	day_key = |d| I64.from_str(Str.replace_each(d, "-", "")) ?? 0

	# what orders the lifts list: the days a lift was trained, the latest of
	# them as YYYYMMDD, and its place in the rows, which arrive ordered by
	# exercise name, so the place is the name's order
	LiftRank : { days : U64, last : I64, at : U64 }

	lift_rank : Lift, U64 -> LiftRank
	lift_rank = |l, i| {
		last = match List.last(l.points) {
			Ok(p) => I64.from_str(Str.replace_each(p.day, "-", "")) ?? 0
			Err(_) => 0
		}
		{ days: List.len(l.points), last, at: i }
	}

	# the lift trained most recently first, so the latest session's lifts
	# lead; among lifts last trained on the same day, the one trained on
	# more days; then the name's order. Same only for one place, so the
	# order is strict and every input sorts one way.
	lift_order : LiftRank, LiftRank -> [Before, Same, After]
	lift_order = |a, b| {
		r = b.last.order_relative_to(a.last)
		if (r != Same) r else {
			d = b.days.order_relative_to(a.days)
			if (d != Same) d else a.at.order_relative_to(b.at)
		}
	}

	load_strength_view! : Sqlite.Database, Str => StrengthView
	load_strength_view! = |db, today_mod| {
		head = strength_head
		# the athlete's today, which a trend's twelve weeks run up to
		today_day = match db.query!("SELECT CAST(date('now', '${today_mod}') AS TEXT) AS td", []) {
			Ok(rs) =>
				match List.first(rs) {
					Ok(r) => r.str("td") ?? ""
					Err(_) => ""
				}
			Err(_) => ""
		}
		today = StrengthTrend.day_number(today_day) ?? 0
		# a set charts when it moved a weight, for reps or held for a time; a
		# bodyweight set has no weight to chart
		lift_rows = match db.query!("SELECT CAST(s.exercise AS TEXT) AS lx, CAST(substr(a.start_local, 1, 10) AS TEXT) AS ld, CAST(MAX(s.weight_kg) AS REAL) AS lkg FROM strength_sets s JOIN activities a ON a.id = s.activity_id WHERE s.weight_kg > 0 AND (s.reps > 0 OR s.hold_s > 0) GROUP BY s.exercise, substr(a.start_local, 1, 10) ORDER BY s.exercise, substr(a.start_local, 1, 10)", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("lx") ? |_| "bad lx"
						d = r.str("ld") ? |_| "bad ld"
						kg = r.f64("lkg") ? |_| "bad lkg"
						Ok({ exercise: ex, day: d, kg })
					},
				)
		}
		# every loaded rep set, for each lift's estimated one-rep max: a hold
		# has no reps and a bodyweight set no weight to estimate from, and a
		# row stored before per_side was kept reads its sides unknown
		rep_rows = match db.query!("SELECT CAST(s.exercise AS TEXT) AS rx, CAST(substr(a.start_local, 1, 10) AS TEXT) AS rd, CAST(s.reps AS INTEGER) AS rr, CAST(s.weight_kg AS REAL) AS rkg, CAST(COALESCE(s.per_side, -1) AS INTEGER) AS rs FROM strength_sets s JOIN activities a ON a.id = s.activity_id WHERE s.weight_kg > 0 AND s.reps > 0 AND COALESCE(s.hold_s, 0) = 0 ORDER BY s.exercise, substr(a.start_local, 1, 10)", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("rx") ? |_| "bad rx"
						d = r.str("rd") ? |_| "bad rd"
						reps = r.i64("rr") ? |_| "bad rr"
						kg = r.f64("rkg") ? |_| "bad rkg"
						side = r.i64("rs") ? |_| "bad rs"
						Ok({ exercise: ex, day: d, set: { reps, weight_kg: kg, per_side: if (side == 1) Yes else if (side == 0) No else Unknown } })
					},
				)
		}
		# every stored set run, for the lift book: each lift's days, its
		# newest session's runs and what a lift with no weight charts
		set_lines = match db.query!("SELECT CAST(s.exercise AS TEXT) AS bx, CAST(substr(a.start_local, 1, 10) AS TEXT) AS bd, CAST(s.activity_id AS INTEGER) AS ba, CAST(COALESCE(s.sets, 0) AS INTEGER) AS bn, CAST(COALESCE(s.reps, 0) AS INTEGER) AS br, CAST(COALESCE(s.weight_kg, 0) AS REAL) AS bkg, CAST(COALESCE(s.hold_s, 0) AS INTEGER) AS bh, CAST(COALESCE(s.per_side, 0) AS INTEGER) AS bp FROM strength_sets s JOIN activities a ON a.id = s.activity_id ORDER BY s.exercise, a.start_local, s.activity_id, s.ordinal", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("bx") ? |_| "bad bx"
						d = r.str("bd") ? |_| "bad bd"
						aid = r.i64("ba") ? |_| "bad ba"
						sn = r.i64("bn") ? |_| "bad bn"
						sr = r.i64("br") ? |_| "bad br"
						kg = r.f64("bkg") ? |_| "bad bkg"
						hs = r.i64("bh") ? |_| "bad bh"
						ps = r.i64("bp") ? |_| "bad bp"
						Ok({ exercise: ex, line: { day: d, aid, row: { exercise: ex, sets: sn, reps: sr, kg, hold_s: hs, per_side: ps == 1 } } })
					},
				)
		}
		# the open strength sessions the plan holds from today on, for each
		# lift's next day in it
		plan = match db.query!("SELECT CAST(target_date AS TEXT) AS pd, CAST(COALESCE(detail, '') AS TEXT) AS pt FROM plan_current WHERE COALESCE(session_type, '') = 'strength' AND COALESCE(status, 'open') = 'open' AND target_date >= date('now', '${today_mod}') ORDER BY target_date LIMIT 60", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						d = r.str("pd") ? |_| "bad pd"
						t = r.str("pt") ? |_| "bad pt"
						Ok({ day: d, detail: t })
					},
				)
		}
		recent = match db.query!("SELECT a.id AS sid, CAST(substr(a.start_local, 1, 10) AS TEXT) AS sd, CAST(COALESCE(a.name, '') AS TEXT) AS sn, EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id) AS shs FROM activities a JOIN activity_family_month fm ON fm.activity_id = a.id WHERE fm.fam = :h ORDER BY a.start_local DESC LIMIT 30", [{ name: ":h", value: String(head) }]) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						sid = r.i64("sid") ? |_| "bad sid"
						sd = r.str("sd") ? |_| "bad sd"
						sn = r.str("sn") ? |_| "bad sn"
						hs = r.i64("shs") ? |_| "bad shs"
						Ok({ id: sid, day: sd, name: DbKit.named(sn, "WeightTraining"), has_sets: hs == 1 })
					},
				)
		}
		picked = pick_last(recent)
		last = match picked.shown {
			Shown(r) => { id: r.id, day: r.day, name: r.name, log: load_sets_as!(db, r.id, |ex| ex) }
			NoneYet => empty_strength_view.last
		}
		weeks = match db.query!("WITH RECURSIVE w(mon, k) AS (SELECT date(date('now', '${today_mod}'), '-6 days', 'weekday 1'), 0 UNION ALL SELECT date(mon, '-7 days'), k + 1 FROM w WHERE k < 11), s AS (SELECT date(substr(a.start_local, 1, 10), '-6 days', 'weekday 1') AS m, CASE WHEN EXISTS (SELECT 1 FROM strength_sets ss WHERE ss.activity_id = a.id) THEN 1 ELSE 0 END AS ws FROM activities a JOIN activity_family_month fm ON fm.activity_id = a.id WHERE fm.fam = :h) SELECT CAST(w.mon AS TEXT) AS wm, CAST(COUNT(s.m) AS INTEGER) AS wn, CAST(COALESCE(SUM(s.ws), 0) AS INTEGER) AS wws FROM w LEFT JOIN s ON s.m = w.mon GROUP BY w.mon ORDER BY w.mon", [{ name: ":h", value: String(head) }]) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						m = r.str("wm") ? |_| "bad wm"
						n = r.i64("wn") ? |_| "bad wn"
						ws = r.i64("wws") ? |_| "bad wws"
						Ok({ mon: m, total: n, with_sets: ws })
					},
				)
		}
		tonnage = match db.query!("SELECT CAST(c.month AS TEXT) AS tm, CAST(c.covered AS INTEGER) AS tc, CAST(c.total AS INTEGER) AS tt, CAST(COALESCE((SELECT SUM(s.sets * s.reps * s.weight_kg) FROM strength_sets s JOIN activity_family_month f2 ON f2.activity_id = s.activity_id WHERE f2.fam = c.fam AND f2.month = c.month), 0) AS REAL) AS tkg, (c.month = strftime('%Y-%m', date('now', '${today_mod}'))) AS tp FROM strength_coverage c ORDER BY c.month", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						m = r.str("tm") ? |_| "bad tm"
						cv = r.i64("tc") ? |_| "bad tc"
						tt = r.i64("tt") ? |_| "bad tt"
						kg = r.f64("tkg") ? |_| "bad tkg"
						pt = r.i64("tp") ? |_| "bad tp"
						Ok({ month: m, kg, covered: cv, total: tt, partial: pt == 1 })
					},
				)
		}
		book = lift_book(lifts_from_rows(lift_rows, rep_rows, today), set_lines)
		{ lifts: book, ids: named_ids(book), last, unlogged: picked.newer, weeks, tonnage: List.take_last(tonnage, 12), plan, today: today_day, mass: DbKit.units!(db) }
	}

	# Each lift's library exercise by the rule a logged name is read with
	# (core ExerciseWords.catalogue_id), read once with the view: the lifts
	# page asks it of every lift on every frame its picks show. A lift the
	# library holds no exercise for has none.
	named_ids : List(Lift) -> List({ lift : Str, id : Str })
	named_ids = |ls| List.keep_oks(ls, |l| (ExerciseWords.catalogue_id(l.exercise)).map_ok(|id| { lift: l.exercise, id }))

	# The coach's last picks for an ask, as `stride viz picks` stored them
	# (core Bus): the ask's words, the day it was made and what the coach
	# left out, without the words "left out:", and the picks in the coach's
	# order, each a library exercise by its id with the coach's reason. A set
	# may hold no pick, its left-out words saying why. A database no engine
	# has given the tables to holds no set, as one where no ask was made.
	Pick : { id : Str, reason : Str }

	PickSet : [NoSet, Set({ asked : Str, day : Str, left_out : Str, picks : List(Pick) })]

	load_picks! : Sqlite.Database => PickSet
	load_picks! = |db|
		match db.query!(Bus.picks_set_sql, []) {
			Err(_) => NoSet
			Ok(rs) => picks_of_rows(
				List.keep_oks(
					rs,
					|r| {
						a = r.str("set_ask") ? |_| "bad set_ask"
						d = r.str("set_day") ? |_| "bad set_day"
						l = r.str("set_left") ? |_| "bad set_left"
						p = r.str("set_pick") ? |_| "bad set_pick"
						why = r.str("set_reason") ? |_| "bad set_reason"
						Ok({ asked: a, day: d, left_out: l, id: p, reason: why })
					},
				),
			)
		}

	# the set the one statement's rows hold: none without a row, the ask of
	# the first row, and a pick for every row that names one
	picks_of_rows : List({ asked : Str, day : Str, left_out : Str, id : Str, reason : Str }) -> PickSet
	picks_of_rows = |rows|
		match List.first(rows) {
			Err(_) => NoSet
			Ok(r) => Set({ asked: r.asked, day: r.day, left_out: r.left_out, picks: List.keep_oks(rows, |x| if (x.id == "") Err(NoPick) else Ok({ id: x.id, reason: x.reason })) })
		}
}

# lifts fold per exercise in day order and every lift is kept, a lift
# logged on one day among them; the lift trained most recently leads, a
# tie goes to the lift trained on more days, then to the name
expect {
	row = |ex, d, kg| { exercise: ex, day: d, kg }
	ls = DbLifts.lifts_from_rows([row("Curl", "2026-10-01", 9.0), row("Curl", "2026-10-08", 11.0), row("Jerk", "2026-12-08", 13.6), row("Lunge", "2026-12-08", 10.0), row("Press", "2026-10-01", 20.0), row("Row", "2026-09-01", 13.0), row("Row", "2026-09-08", 13.0), row("Row", "2026-10-08", 15.0), row("Squat", "2026-10-01", 40.0), row("Squat", "2026-10-15", 45.0)], [], 0)
	List.map(ls, |l| l.exercise) == ["Jerk", "Lunge", "Squat", "Row", "Curl", "Press"]
		and List.map(ls, |l| List.len(l.points)) == [1, 1, 2, 3, 2, 1]
		and List.map(ls, |l| l.points) == [[{ day: "2026-12-08", kg: 13.6 }], [{ day: "2026-12-08", kg: 10.0 }], [{ day: "2026-10-01", kg: 40.0 }, { day: "2026-10-15", kg: 45.0 }], [{ day: "2026-09-01", kg: 13.0 }, { day: "2026-09-08", kg: 13.0 }, { day: "2026-10-08", kg: 15.0 }], [{ day: "2026-10-01", kg: 9.0 }, { day: "2026-10-08", kg: 11.0 }], [{ day: "2026-10-01", kg: 20.0 }]]
}
expect List.map(DbLifts.lifts_from_rows([{ exercise: "Jerk", day: "2026-12-08", kg: 13.6 }], [], 0), |l| l.exercise) == ["Jerk"]
# a lift's e1RM is the newest day's that gives one, read on one side's reps
# for a per-side set: the newer day's 8 a side at 30 kg (38 kg) stands over
# the older day's 5 at 35 kg, and the newest day, all past 12 reps, gives
# none
expect {
	r = |d, reps, kg, side| { exercise: "Lunge", day: d, set: { reps, weight_kg: kg, per_side: side } }
	match DbLifts.latest_e1rm([r("2026-10-01", 5, 35.0, No), r("2026-10-08", 16, 30.0, Yes), r("2026-10-15", 15, 25.0, No)]) {
		Est(e) => (e.kg - 38.0).abs() < 0.001 and e.reps == 8 and !(e.approx)
		_ => False
	}
}
# with no day giving one: every set past 12 reps, a set whose sides are
# unknown, or no rep set at all, each its own state; a lift's own sets are
# the only ones read
expect {
	r = |ex, reps, side| { exercise: ex, day: "2026-10-01", set: { reps, weight_kg: 20.0, per_side: side } }
	ls = DbLifts.lifts_from_rows([{ exercise: "Curl", day: "2026-10-01", kg: 20.0 }, { exercise: "Hold", day: "2026-10-01", kg: 20.0 }, { exercise: "Lunge", day: "2026-10-01", kg: 20.0 }, { exercise: "Row", day: "2026-10-01", kg: 20.0 }], [r("Curl", 15, No), r("Lunge", 26, Yes), r("Row", 8, Unknown), r("Row", 20, No)], 0)
	List.map(ls, |l| l.e1rm) == [OverCeiling, HoldsOnly, OverCeiling, Unread]
}
# the lifts' order is strict: a rank is Same only to itself, and any two
# ranks, equal latest day and equal days included, order one way each way
expect {
	ranks = [{ days: 1, last: 20261208, at: 2 }, { days: 2, last: 20261015, at: 5 }, { days: 3, last: 20261008, at: 4 }, { days: 2, last: 20261008, at: 0 }, { days: 2, last: 20261008, at: 1 }, { days: 1, last: 20261001, at: 3 }]
	flip = |o|
		match o {
			Before => After
			After => Before
			Same => Same
		}
	List.all(
		List.map_with_index(ranks, |a, i| { a, i }),
		|x| List.all(
			List.map_with_index(ranks, |b, j| { b, j }),
			|y|
				if (x.i == y.j) DbLifts.lift_order(x.a, y.b) == Same
				else DbLifts.lift_order(x.a, y.b) != Same and DbLifts.lift_order(x.a, y.b) == flip(DbLifts.lift_order(y.b, x.a)),
		),
	)
		and List.all(List.map2(ranks, List.drop_first(ranks, 1), |a, b| DbLifts.lift_order(a, b)), |o| o == Before)
}
expect DbLifts.strength_head == "WeightTraining"
# the newest session with sets is shown, and the newer unlogged ones are
# named; with nothing logged the newest is shown as it is
expect {
	r = |id, d, hs| { id, day: d, name: "s${I64.to_str(id)}", has_sets: hs }
	p = DbLifts.pick_last([r(3, "2026-11-07", Bool.False), r(2, "2026-11-04", Bool.False), r(1, "2026-11-01", Bool.True)])
	p.shown == Shown(r(1, "2026-11-01", Bool.True)) and List.map(p.newer, |u| u.day) == ["2026-11-07", "2026-11-04"]
}
expect {
	r = |id, d, hs| { id, day: d, name: "s", has_sets: hs }
	p = DbLifts.pick_last([r(2, "2026-11-07", Bool.True), r(1, "2026-11-01", Bool.True)])
	p.shown == Shown(r(2, "2026-11-07", Bool.True)) and List.is_empty(p.newer)
}
expect {
	p = DbLifts.pick_last([{ id: 5, day: "2026-11-07", name: "s", has_sets: Bool.False }])
	p.shown == Shown({ id: 5, day: "2026-11-07", name: "s", has_sets: Bool.False }) and List.is_empty(p.newer)
}
expect DbLifts.pick_last([]).shown == NoneYet
# a lift's trend reads one estimate a day, its best set's: nine weekly
# days of 5 at a weight rising 2.5 kg a week rise by Epley's 2.5 x 7/6 a
# week, the lighter back-off set each day left out; a lift whose sets all
# ran past the ceiling has no estimate and so no trend
expect {
	dates = ["2026-08-03", "2026-08-10", "2026-08-17", "2026-08-24", "2026-08-31", "2026-09-07", "2026-09-14", "2026-09-21", "2026-09-28"]
	sets = List.join(List.map_with_index(dates, |d, i| [{ exercise: "Squat", day: d, set: { reps: 5, weight_kg: 60.0 + 2.5 * U64.to_f64(i), per_side: No } }, { exercise: "Squat", day: d, set: { reps: 8, weight_kg: 40.0, per_side: No } }]))
	today = StrengthTrend.day_number("2026-09-28") ?? 0
	ls = DbLifts.lifts_from_rows(List.map(dates, |d| { exercise: "Squat", day: d, kg: 60.0 }), sets, today)
	over = DbLifts.lifts_from_rows([{ exercise: "Swing", day: "2026-09-01", kg: 16.0 }], [{ exercise: "Swing", day: "2026-09-01", set: { reps: 15, weight_kg: 16.0, per_side: No } }], today)
	match List.map(ls, |l| l.trend) {
		[Fit(s)] => (s.kg_per_week - 2.5 * 7.0 / 6.0).abs() < 0.0001 and s.days == 9 and s.direction == Rising and List.map(over, |l| l.trend) == [NoEstimate]
		_ => Bool.False
	}
}
# The lift book holds every lift ever logged, weighted or not: a lift with
# no weighted set has no points and charts the most reps in one set a day
# (one side's for a run done per side), or the longest hold; each keeps its
# runs in its newest session and the days it was logged on; the newest day
# leads, a tie going to the lift logged on more days, then to the name
expect {
	row = |ex, kg, reps, hold, side| { exercise: ex, sets: 3, reps, kg, hold_s: hold, per_side: side }
	line = |ex, d, aid, r| { exercise: ex, line: { day: d, aid, row: r } }
	weighted = DbLifts.lifts_from_rows([{ exercise: "Goblet Squat", day: "2026-12-10", kg: 16.0 }, { exercise: "Goblet Squat", day: "2026-12-24", kg: 18.0 }], [], 0)
	lines = [
		line("Glute Bridge", "2026-12-10", 1, row("Glute Bridge", 0.0, 12, 0, Bool.False)),
		line("Glute Bridge", "2026-12-24", 2, row("Glute Bridge", 0.0, 15, 0, Bool.False)),
		line("Goblet Squat", "2026-12-10", 1, row("Goblet Squat", 16.0, 10, 0, Bool.False)),
		line("Goblet Squat", "2026-12-24", 2, row("Goblet Squat", 18.0, 10, 0, Bool.False)),
		line("Goblet Squat", "2026-12-24", 2, row("Goblet Squat", 14.0, 12, 0, Bool.False)),
		line("Plank", "2026-11-02", 0, row("Plank", 0.0, 0, 60, Bool.False)),
		line("Side Lunge", "2026-12-24", 2, row("Side Lunge", 0.0, 20, 0, Bool.True)),
	]
	book = DbLifts.lift_book(weighted, lines)
	List.map(book, |l| l.exercise) == ["Glute Bridge", "Goblet Squat", "Side Lunge", "Plank"]
		and List.map(book, |l| l.days) == [2, 2, 1, 1]
		and List.map(book, |l| l.last_day) == ["2026-12-24", "2026-12-24", "2026-12-24", "2026-11-02"]
		and List.map(book, |l| List.len(l.last_sets)) == [1, 2, 1, 1]
		and List.map(book, |l| List.len(l.points)) == [0, 2, 0, 0]
		and List.map(book, |l| l.body) == [Reps([{ day: "2026-12-10", n: 12 }, { day: "2026-12-24", n: 15 }]), NoBody, Reps([{ day: "2026-12-24", n: 10 }]), Holds([{ day: "2026-11-02", n: 60 }])]
}

# the set the one statement reads: no row is no set, a row with no pick a
# set of none, and every other row a pick in the order the rows come
expect {
	row = |id| { asked: "legs", day: "2026-12-30", left_out: "", id, reason: if (id == "") "" else "r" }
	DbLifts.picks_of_rows([]) == NoSet
		and DbLifts.picks_of_rows([row("")]) == Set({ asked: "legs", day: "2026-12-30", left_out: "", picks: [] })
		and DbLifts.picks_of_rows([row("barbell-squat"), row("glute-bridge")]) == Set({ asked: "legs", day: "2026-12-30", left_out: "", picks: [{ id: "barbell-squat", reason: "r" }, { id: "glute-bridge", reason: "r" }] })
}
