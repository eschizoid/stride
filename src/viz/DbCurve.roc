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

	# the curve the window opens on: the most-trained family's power curve
	# when it has one, else its most-used pace sport, else the first curve
	# on record of either kind, else the ride power curve (which draws its
	# own empty note)
	default_curve : CurveKeys, Str -> Str
	default_curve = |keys, top|
		if (List.contains(keys.power, top)) top
		else match List.first(List.keep_if(keys.pace, |k| Sports.canonical(Str.drop_prefix(k, Bus.pace_prefix)) == top)) {
			Ok(k) => k
			Err(_) => match List.first(keys.power) {
				Ok(k) => k
				Err(_) => (List.first(keys.pace)).ok_or("Ride")
			}
		}

	expect default_curve({ power: ["Ride", "Rowing"], pace: ["pace:Rowing", "pace:Run"] }, "Rowing") == "Rowing"
	expect default_curve({ power: ["Ride"], pace: ["pace:TrailRun", "pace:Run"] }, "Run") == "pace:TrailRun"
	expect default_curve({ power: [], pace: ["pace:Swim"] }, "WeightTraining") == "pace:Swim"
	expect default_curve({ power: ["Ride"], pace: [] }, "Swim") == "Ride"
	expect default_curve({ power: [], pace: [] }, "") == "Ride"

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
		out = match runner.run_utf8!({ program: "stride", args }) {
			Ok(o) => if (o.status == Exited(0)) o.stdout else ""
			Err(_) => ""
		}
		parse_fit(out, Str.starts_with(curve, Bus.pace_prefix))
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
	FitRead : { fit : Fit, test : TestAnchor, thr : F32, thr_known : Bool, from_test : Bool, why : Str, eff : CurveEff, bests : Str, easy_only : Bool, span_note : Str }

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
			# read as they are when the engine gave no reading
			bests: if (Str.is_empty(DbKit.json_string(out, "bests_reading"))) "compare" else DbKit.json_string(out, "bests_reading"),
			easy_only: DbKit.json_string(out, "fit_status") == "no_hard_effort",
			# the engine's sentence naming each best that covers more moving
			# time than its rung, read between a sparse recording's samples
			# (`bests_span_note`); "" from a power curve and from a `stride`
			# that predates the field
			span_note: DbKit.json_string(out, "bests_span_note"),
		}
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
