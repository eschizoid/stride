import core.Bus
import core.Sports
import rr.Sqlite
import rr.Cmd
import DbKit

DbCurve :: [].{
	# The power view's queries, each beside its row decoder: the curves and
	# their ladders, the bests, and the fit the engine computes.

	CurvePt : { dur_s : I64, watts : F32 }

	Fit : { cp : F32, w_prime : F32, r2 : F32, points : F32, ok : Bool }
	# a marked test in force for the curve's family (ADR 0020): its threshold
	# in the fit's own units (watts, or a speed in m/s), 0 when none is
	TestAnchor : { value : F32, kind : Str, date : Str }

	# what the power tab's top line reads: the engine's answer for the curve
	# (parse_fit)
	CurveInfo : FitRead

	# The ladder a curve key reads. A family head reads the power ladder by
	# family, in watts; a pace key reads the speed ladder by exact sport
	# type, in millimetres per second, so both curves travel through the
	# same integer rungs. The view and column names are this module's own
	# literals, so splicing them is safe; the key itself is always bound.
	Ladder : { view : Str, rungs : Str, val : Str, keycol : Str, key : Str }

	ladder_of : Str -> Ladder
	ladder_of = |curve|
		match Bus.curve_key(curve) {
			Pace(sp) => { view: "activity_pace_ladder", rungs: "pace_ladder_rungs", val: "speed * 1000.0", keycol: "sport_type", key: sp }
			Power(fam) => { view: "activity_power_ladder", rungs: "power_ladder_rungs", val: "watts", keycol: "sport_family", key: fam }
		}

	expect ladder_of("pace:Run").view == "activity_pace_ladder" and ladder_of("pace:Run").key == "Run" and ladder_of("pace:Run").keycol == "sport_type"
	expect ladder_of("Rowing").view == "activity_power_ladder" and ladder_of("Rowing").keycol == "sport_family"

	# The curve: the window's best per rung off the key's ladder view, and
	# the same over the window before it, [2N days ago, N days ago), which
	# each row's change is measured from. CAST(ROUND(..)) because a bare CAST
	# truncates and would print the whole row a unit low. A rung with no
	# effort in a window emits no row there, which the view reads as no
	# best. today_mod is the athlete's today as a sqlite modifier
	# (today_mod!), which the windows' days count back from.
	load_curve! : Sqlite.Database, I64, Str, Str => List(CurvePt)
	load_curve! = |db, days, today_mod, curve| {
		lad = ladder_of(curve)
		q = "SELECT secs AS d, CAST(ROUND(MAX(${lad.val})) AS INTEGER) AS p FROM ${lad.view} WHERE ${lad.keycol} = :fam AND start_local >= date('now', '${today_mod}', '-' || :d || ' days') GROUP BY secs ORDER BY secs"
		curve_rows(db.query!(q, [{ name: ":d", value: Integer(days) }, { name: ":fam", value: String(lad.key) }]))
	}

	load_curve_prev! : Sqlite.Database, I64, Str, Str => List(CurvePt)
	load_curve_prev! = |db, days, today_mod, curve| {
		lad = ladder_of(curve)
		q = "SELECT secs AS d, CAST(ROUND(MAX(${lad.val})) AS INTEGER) AS p FROM ${lad.view} WHERE ${lad.keycol} = :fam AND start_local >= date('now', '${today_mod}', '-' || :d2 || ' days') AND start_local < date('now', '${today_mod}', '-' || :d || ' days') GROUP BY secs ORDER BY secs"
		curve_rows(db.query!(q, [{ name: ":d", value: Integer(days) }, { name: ":d2", value: Integer(days * 2) }, { name: ":fam", value: String(lad.key) }]))
	}

	# a curve query's rows as points, the rows it cannot read left out
	curve_rows = |res|
		match res {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						d = r.i64("d") ? |_| BadRow
						p = r.i64("p") ? |_| BadRow
						Ok({ dur_s: d, watts: I64.to_f32(p) })
					},
				)
		}

	# The curves the athlete has data for, most-used first: every family
	# with measured power on record, then every family whose only watts are
	# Strava's estimate (its page says so rather than leaving the athlete's
	# sport out of the chips), then every pace sport with speed on record. A
	# family's or sport's place in its list is its count of ladder rows, so
	# the one trained most leads. Rides are absent from the pace list: a
	# ride's speed follows the terrain, not the effort.
	CurveKeys : { power : List(Str), pace : List(Str) }
	load_curve_keys! : Sqlite.Database => CurveKeys
	load_curve_keys! = |db| {
		read! = |q|
			match db.query!(q, []) {
				Err(_) => []
				Ok(rows) => List.keep_oks(rows, |r| r.str("k"))
			}
		power = read!("SELECT CAST(sport_family AS TEXT) AS k FROM activity_power_ladder WHERE sport_family IS NOT NULL GROUP BY sport_family ORDER BY COUNT(*) DESC, sport_family")
		pace = List.keep_if(read!("SELECT CAST(sport_type AS TEXT) AS k FROM activity_pace_ladder WHERE sport_type IS NOT NULL GROUP BY sport_type ORDER BY COUNT(*) DESC, sport_type"), |s| List.contains(Bus.pace_sport_types, s))
		estimated = List.keep_if(load_estimated_power!(db), |f| !(List.contains(power, f)))
		{ power: List.concat(power, estimated), pace: List.map(pace, Bus.pace_key) }
	}

	# The power families whose sessions carry watts only Strava estimated:
	# the curve's empty note names that state, in the words `doctor` and
	# `power-curve` use, instead of saying the family has no power at all.
	load_estimated_power! : Sqlite.Database => List(Str)
	load_estimated_power! = |db|
		match db.query!("SELECT CAST(COALESCE(sport_family, sport_type) AS TEXT) AS k FROM activities WHERE COALESCE(avg_watts, weighted_avg_watts, 0) > 0 AND NOT (${Sports.measured_watts_sql("device_watts")}) AND COALESCE(sport_family, sport_type) IS NOT NULL GROUP BY k", []) {
			Err(_) => []
			Ok(rows) => List.keep_oks(rows, |r| r.str("k"))
		}

	# the family the athlete trained most in the last 90 days, by moving
	# time, among every activity; '' when there is none
	load_top_family! : Sqlite.Database, Str => Str
	load_top_family! = |db, today_mod|
		match db.query!("SELECT CAST(COALESCE(sport_family, sport_type, '') AS TEXT) AS f FROM activities WHERE start_local >= date('now', '${today_mod}', '-90 days') GROUP BY COALESCE(sport_family, sport_type) ORDER BY SUM(COALESCE(moving_time, 0)) DESC LIMIT 1", []) {
			Err(_) => ""
			Ok(rows) => match List.first(rows) {
				Ok(r) => r.str("f") ?? ""
				Err(_) => ""
			}
		}

	# the key the power view holds while it shows no curve: no family or
	# pace sport has this name, so the bus refuses it as a directive's
	# family, and the focus row reports it as it is
	no_curve : Str
	no_curve = "none"

	# the curve the window opens on: the most-trained family's power curve
	# when it has one, else its most-used pace sport, else the first curve
	# on record of either kind; with none on record, the most-trained
	# family's own curve, its pace when its speed is a pace sport's and its
	# power when it is cycling, each drawing its own empty note; else no
	# curve (no_curve), an athlete who trains no sport this view reads
	default_curve : CurveKeys, Str -> Str
	default_curve = |keys, top|
		if (List.contains(keys.power, top)) top
		else match List.first(List.keep_if(keys.pace, |k| Sports.canonical(Sports.population_family(Str.drop_prefix(k, Bus.pace_prefix))) == top)) {
			Ok(k) => k
			Err(_) => match List.first(keys.power) {
				Ok(k) => k
				Err(_) => match List.first(keys.pace) {
					Ok(k) => k
					Err(_) => if (List.contains(Bus.pace_sport_types, top)) Bus.pace_key(top) else if (top == "Ride") top else no_curve
				}
			}
		}

	expect default_curve({ power: ["Ride", "Rowing"], pace: ["pace:Rowing", "pace:Run"] }, "Rowing") == "Rowing"
	expect default_curve({ power: ["Ride"], pace: ["pace:TrailRun", "pace:Run"] }, "Run") == "pace:TrailRun"
	expect default_curve({ power: [], pace: ["pace:Swim"] }, "WeightTraining") == "pace:Swim"
	expect default_curve({ power: ["Ride"], pace: ["pace:IndoorRun"] }, "Run") == "pace:IndoorRun"
	expect default_curve({ power: ["Ride"], pace: [] }, "Swim") == "Ride"
	# with nothing on record, a swimmer whose swims hold no best opens on
	# her swim pace, a cyclist without a power meter on her ride power, and
	# an athlete who trains only in the gym, or not at all, on no curve
	expect default_curve({ power: [], pace: [] }, "Swim") == "pace:Swim" and default_curve({ power: [], pace: [] }, "Walk") == "pace:Walk"
	expect default_curve({ power: [], pace: [] }, "Ride") == "Ride"
	expect default_curve({ power: [], pace: [] }, "WeightTraining") == no_curve and default_curve({ power: [], pace: [] }, "Elliptical") == no_curve and default_curve({ power: [], pace: [] }, "") == no_curve and Bus.family_refusal(no_curve) != ""

	# every record on the key's ladder: the best-ever value per duration
	# rung. The rung list is the ladder's own rungs view - every rung the
	# ladder has, whether or not any session recorded one - and the record
	# per rung joins onto it from the unpivot, so a rung added to the schema
	# reaches the record book with no edit in this file. A rung no session
	# has recorded keeps its row at w 0, which tells the view which rows a
	# curve has and whether a row has ever had a best. The query runs once
	# per load (launch, R and a chip), never per frame.
	PrRung : { secs : I64, w : I64 }
	load_prs! : Sqlite.Database, Str => List(PrRung)
	load_prs! = |db, curve| {
		lad = ladder_of(curve)
		match db.query!("WITH best AS (SELECT rung, MAX(${lad.val}) AS v FROM ${lad.view} WHERE ${lad.keycol} = :fam GROUP BY rung) SELECT CAST(r.secs AS INTEGER) AS secs, CAST(COALESCE(ROUND(b.v), 0) AS INTEGER) AS w FROM ${lad.rungs} r LEFT JOIN best b ON b.rung = r.rung ORDER BY r.secs ASC", [{ name: ":fam", value: String(lad.key) }]) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						sc = r.i64("secs") ? |_| "bad"
						w9 = r.i64("w") ? |_| "bad"
						Ok({ secs: sc, w: w9 })
					},
				)
		}
	}

	# the engine's fit for a curve key: CP and W' from `stride power-curve`
	# for a family, critical speed (m/s) and D' (m) from `stride pace-curve`
	# for a pace sport, carried in the same four fields; the test in force;
	# and the family's threshold today as the engine scores with it (FTP in
	# watts, or a threshold speed in m/s), with whether the test set it
	load_fit! : Cmd.Runner, I64, Str => FitRead
	load_fit! = |runner, days, curve| {
		args = match Bus.curve_key(curve) {
			Pace(sp) => ["pace-curve", I64.to_str(days), sp, "--json"]
			Power(fam) => ["power-curve", I64.to_str(days), fam, "--json"]
		}
		# no curve on screen asks the engine nothing
		out =
			if (curve == no_curve) ""
			else match runner.run_utf8!({ program: "stride", args }) {
				Ok(o) => if (o.status == Exited(0)) o.stdout else ""
				Err(_) => ""
			}
		parse_fit(out, Str.starts_with(curve, Bus.pace_prefix))
	}

	# The sessions of a pace curve's sport type that hold a recording and
	# none of its ladder's bests: analyze read each one's stream and found
	# no continuous stretch as long as the ladder's shortest rung, which a
	# pool swim's rests at the wall end. 0 for a power curve and for no
	# curve, and when the count cannot be read.
	load_unbested! : Sqlite.Database, Str => I64
	load_unbested! = |db, curve|
		match Bus.curve_key(curve) {
			Pace(sp) if curve != "" =>
				match db.query!("SELECT CAST(COUNT(*) AS INTEGER) AS n FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = :sp AND COALESCE(a.distance, 0) > 0 AND EXISTS (SELECT 1 FROM streams s WHERE s.activity_id = a.id) AND NOT EXISTS (SELECT 1 FROM activity_pace_ladder l WHERE l.activity_id = a.id)", [{ name: ":sp", value: String(sp) }]) {
					Ok(rows) =>
						match List.first(rows) {
							Ok(r) => r.i64("n") ?? 0
							Err(_) => 0
						}
					Err(_) => 0
				}
			_ => 0
		}

	# what a curve command's JSON says, or what is missing from it. A failed
	# call leaves the text empty, and a `stride` that predates the threshold
	# fields answers without them: either way the threshold is not known,
	# which is its own state, never a threshold of 0. A threshold the engine
	# answered with 0 is known: the family has none, and `why` is the
	# engine's reason for that and what sets one, "" when it gave none.
	# `eff` is the engine's efficiency across the two windows (parse_eff)
	# and `bests` its reading of how hard the sessions behind each window's
	# bests were: "easy", "hard_now_only", "hard_before_only" or "compare".
	# `easy_only` is the engine saying its fit is absent because too few
	# of the window's 5- to 20-minute bests came from a hard effort (its
	# `fit_status` `no_hard_effort`); a `stride` that predates the field
	# never says so.
	# `other_place` is the engine's count of runs across the treadmill split
	# that hold a pace best in the window (`other_place_sessions`), 0 from a
	# power curve and from a `stride` that predates the field.
	FitRead : { fit : Fit, test : TestAnchor, thr : F32, thr_known : Bool, from_test : Bool, why : Str, eff : CurveEff, bests : Str, easy_only : Bool, span_note : Str, other_place : I64 }

	parse_fit : Str, Bool -> FitRead
	parse_fit = |out, pace| {
		num = |key| match F32.from_str(DbKit.json_number(out, key)) {
			Ok(v) => v
			Err(_) => -1.0
		}
		cp = num(if (pace) "cs" else "cp")
		wp = num(if (pace) "d_prime" else "w_prime")
		r2 = num("fit_r2")
		fp = num("fit_points")
		tv = num("test_value")
		thr = num(if (pace) "threshold_speed" else "ftp_w")
		{
			fit: { cp, w_prime: wp, r2, points: fp, ok: cp >= 0.0 and wp >= 0.0 and r2 >= 0.0 and fp >= 0.0 },
			test: { value: if (tv > 0.0) tv else 0.0, kind: DbKit.json_string(out, "test_kind"), date: DbKit.json_string(out, "test_date") },
			thr: if (thr > 0.0) thr else 0.0,
			thr_known: thr >= 0.0,
			from_test: DbKit.json_string(out, if (pace) "threshold_source" else "ftp_source") == "test",
			why: DbKit.engine_why(out, if (pace) "threshold" else "ftp"),
			eff: parse_eff(out),
			# what the two windows' bests can say (the engine's `bests_reading`),
			# read as they are when the engine gave no reading (bests_read)
			bests: bests_read(DbKit.json_string(out, "bests_reading"), out),
			easy_only: DbKit.json_string(out, "fit_status") == "no_hard_effort",
			# the engine's sentence naming each best that covers more moving
			# time than its rung, read between a sparse recording's samples
			# (`bests_span_note`); "" from a power curve and from a `stride`
			# that predates the field
			span_note: DbKit.json_string(out, "bests_span_note"),
			other_place: if (num("other_place_sessions") > 0.0) (F32.round_to_i64_try(num("other_place_sessions")) ?? 0) else 0,
		}
	}

	# The two windows' bests as the headline reads them: the engine's
	# `bests_reading`, "compare" when it gave none, and "easy_untold" where
	# the engine compares only because some sessions behind the bests carry
	# no heart rate to split: both windows hold sessions, neither holds a
	# session the activity_intensity view calls hard, and some went unsplit.
	# The engine counts such a session toward no threshold unless it is
	# marked as a test, so its bests are no more a limit than an easy one's.
	# A window whose sessions heart rate split, none of them hard, beside a
	# window before that holds none reads "easy": its bests are easy efforts
	# whether or not there is anything to compare them with.
	bests_read : Str, Str -> Str
	bests_read = |reading, out| {
		e = bests_effort(out)
		untold = e.now.sessions > 0 and e.before.sessions > 0 and e.now.hard == 0 and e.before.hard == 0 and e.now.unsplit + e.before.unsplit > 0
		first_easy = e.now.sessions > 0 and e.now.hard == 0 and e.now.unsplit == 0 and e.before.sessions == 0
		if (reading == "compare" and untold) "easy_untold"
		else if (reading == "compare" and first_easy) "easy"
		else if (Str.is_empty(reading)) "compare"
		else reading
	}

	# each window's sessions behind the bests, those left unsplit and those
	# hard, off the engine's `bests_effort`; a window it does not give reads
	# as no session, -1 where a count cannot be read
	WindowEffort : { sessions : I64, unsplit : I64, hard : I64 }

	bests_effort : Str -> { now : WindowEffort, before : WindowEffort }
	bests_effort = |out| {
		none = { sessions: 0, unsplit: 0, hard: 0 }
		count = |body, key| I64.from_str(DbKit.json_number(body, key)) ?? -1
		window = |body| { sessions: count(body, "sessions"), unsplit: count(body, "unsplit"), hard: count(body, "hard") }
		obj = |s, key|
			match Str.split_on(s, "\"${key}\":{") {
				[_, rest, ..] => window((List.first(Str.split_on(rest, "}"))) ?? "")
				_ => none
			}
		match Str.split_on(out, "\"bests_effort\":{") {
			[_, rest, ..] => {
				body = "{${rest}"
				{
					now: obj(body, "now"),
					before: obj(body, "before"),
				}
			}
			_ => { now: none, before: none }
		}
	}

	# a walker whose walks behind both windows' bests were easy where heart
	# rate could tell, and many strapless, reads them as easy efforts, and so
	# does a window of split sessions, none hard, beside an empty window
	# before; one hard session, an empty window beside unsplit sessions, or
	# no unsplit session in two windows leaves the engine's reading as it is
	expect {
		of = |now, before| "{\"data\":{\"bests_effort\":{\"before\":${before},\"now\":${now}},\"bests_reading\":\"compare\",\"cs\":0}}"
		walker = of("{\"hard\":0,\"sessions\":51,\"unsplit\":38}", "{\"hard\":0,\"sessions\":52,\"unsplit\":39}")
		(parse_fit(walker, Bool.True)).bests == "easy_untold"
			and bests_effort(walker) == { now: { sessions: 51, unsplit: 38, hard: 0 }, before: { sessions: 52, unsplit: 39, hard: 0 } }
			and (parse_fit(of("{\"hard\":1,\"sessions\":51,\"unsplit\":38}", "{\"hard\":0,\"sessions\":52,\"unsplit\":39}"), Bool.True)).bests == "compare"
			and (parse_fit(of("{\"hard\":0,\"sessions\":51,\"unsplit\":38}", "{\"hard\":0,\"sessions\":0,\"unsplit\":0}"), Bool.True)).bests == "compare"
			and (parse_fit(of("{\"hard\":0,\"sessions\":8,\"unsplit\":0}", "{\"hard\":0,\"sessions\":0,\"unsplit\":0}"), Bool.True)).bests == "easy"
			and (parse_fit(of("{\"hard\":1,\"sessions\":8,\"unsplit\":0}", "{\"hard\":0,\"sessions\":0,\"unsplit\":0}"), Bool.True)).bests == "compare"
			and (parse_fit(of("{\"hard\":0,\"sessions\":5,\"unsplit\":0}", "{\"hard\":0,\"sessions\":5,\"unsplit\":0}"), Bool.True)).bests == "compare"
			and (parse_fit(Str.replace_each(walker, "\"compare\"", "\"easy\""), Bool.True)).bests == "easy"
			and (parse_fit("{\"data\":{\"cs\":0}}", Bool.True)).bests == "compare"
	}

	# What the engine's curve command says easy training changed: power or
	# speed per heartbeat on steady sessions of the sport, its window against
	# the window before (its `efficiency`), with the sport and place it read
	# in words. Not known when the command failed, predates the field, or had
	# too few steady sessions to compare.
	CurveEff : { known : Bool, delta_pct : F32, name : Str, lens : Str }

	no_eff : CurveEff
	no_eff = { known: Bool.False, delta_pct: 0.0, name: "", lens: "" }

	parse_eff : Str -> CurveEff
	parse_eff = |out|
		match Str.split_on(out, "\"efficiency\":{") {
			[_, rest, ..] => {
				body = (List.first(Str.split_on(rest, "}"))) ?? ""
				match F32.from_str(DbKit.json_number(body, "delta_pct")) {
					Ok(d) if Str.contains(body, "\"known\":true") => { known: Bool.True, delta_pct: d, name: DbKit.json_string(body, "name"), lens: DbKit.json_string(body, "lens") }
					_ => no_eff
				}
			}
			_ => no_eff
		}

	expect parse_eff("{\"data\":{\"cp\":96.0,\"efficiency\":{\"delta_pct\":6.2,\"early\":0.7,\"known\":true,\"lens\":\"power\",\"name\":\"indoor cycling\",\"since\":\"2026-09-14\"},\"fit_points\":3}}") == { known: Bool.True, delta_pct: 6.2, name: "indoor cycling", lens: "power" }
	expect parse_eff("{\"data\":{\"efficiency\":{\"delta_pct\":0,\"known\":false,\"lens\":\"\",\"name\":\"\"},\"ftp_w\":0}}") == no_eff and parse_eff("{\"data\":{\"ftp_w\":0}}") == no_eff and parse_eff("") == no_eff
}
