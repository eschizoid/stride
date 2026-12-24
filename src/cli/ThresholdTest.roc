import Analyze
import Db
import Output
import Sql
import Streams
import pf.Path
import Dates
import Intensity
import Metrics
import Pace
import Thresholds
import Told
import Scoring
import Render
import core.Sports

# ── threshold tests (ADR 0020) ───────────────────────────────────────
#
# `stride mark <activity_id> <kind>` marks a session as a test the athlete rode,
# ran or swam all-out, and stores the threshold it yields; `stride unmark`
# unmarks it. Analyze reads the stored thresholds through period_ftp_sql and
# period_threshold_sql, so the next analyze rescores exactly the sessions a mark
# or an unmark moves. The threshold is computed here, once, from the session's
# stored streams, and kept as the athlete accepted it.
ThresholdTest :: [].{

	mark! : Str, Str, Bool => Try({}, _)
	mark! = |id_str, kind, apply_zones| {
		path = Db.open_db!({})?
		match (Dates.arg_i64(id_str), Thresholds.test_signal(kind)) {
			(Err(_), _) => Output.err_out!("bad_id", "mark needs an activity id: mark <activity_id> <${Str.join_with(Thresholds.test_kinds, "|")}> [--apply-zones]")
			(_, Err(_)) => Output.err_out!("bad_test_kind", "'${kind}' is not a test kind — one of ${Str.join_with(Thresholds.test_kinds, ", ")}")
			(Ok(activity_id), Ok(signal)) =>
				if apply_zones and signal != "hr" {
					Output.err_out!("zones_need_lthr", "--apply-zones sets heart-rate zones from a lactate-threshold heart rate, which only a tt30 test measures; ${kind} sets a ${signal} threshold")
				} else {
					match session!(path, activity_id)? {
						Err(NotFound) => Output.err_out!("activity_not_found", "no activity ${I64.to_str(activity_id)} in the db — `stride sync` first?")
						Ok(s) => mark_session!(path, s, kind, signal, apply_zones)
					}
				}
		}
	}

	unmark! : Str => Try({}, _)
	unmark! = |id_str| {
		path = Db.open_db!({})?
		match Dates.arg_i64(id_str) {
			Err(_) => Output.err_out!("bad_id", "unmark needs an activity id: unmark <activity_id>")
			Ok(activity_id) =>
				if !(is_marked!(path, activity_id)?) {
					Output.err_out!("test_not_found", "activity ${I64.to_str(activity_id)} is not marked as a test")
				} else {
					Sql.execute!({
						path: Path.utf8(path),
						query: "DELETE FROM threshold_tests WHERE activity_id = :id",
						bindings: [{ name: ":id", value: Integer(activity_id) }],
					})?
					Output.out!({ activity_id, unmarked: Bool.True }, |p| "activity ${I64.to_str(p.activity_id)} is unmarked and no longer a threshold test — run `stride analyze` to rescore")
				}
		}
	}

	is_marked! : Str, I64 => Try(Bool, _)
	is_marked! = |path, activity_id| {
		n = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM threshold_tests WHERE activity_id = :id",
			bindings: [{ name: ":id", value: Integer(activity_id) }],
			row: Sql.i64("n"),
		})?
		Ok(n > 0)
	}

	Session : { id : I64, sport : Str, day : Str, dw : Bool, raw : Str, trn : I64, rgps : I64 }

	session! : Str, I64 => Try(Try(Session, [NotFound]), _)
	session! = |path, activity_id| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT a.id AS id, COALESCE(CAST(a.sport_type AS TEXT), '') AS sport,
				\\       COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS day,
				\\       COALESCE(a.device_watts, 1) AS dw, COALESCE(CAST(s.raw_json AS TEXT), '') AS raw,
				\\       COALESCE(a.trainer, -1) AS trn, ${Analyze.e_rgps} AS rgps
				\\FROM activities a LEFT JOIN streams s ON s.activity_id = a.id
				\\WHERE a.id = :id
			,
			bindings: [{ name: ":id", value: Integer(activity_id) }],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				sport = Sql.str("sport")(cols)(stmt)?
				day = Sql.str("day")(cols)(stmt)?
				dw = Sql.i64("dw")(cols)(stmt)?
				raw = Sql.str("raw")(cols)(stmt)?
				trn = Sql.i64("trn")(cols)(stmt)?
				rgps = Sql.i64("rgps")(cols)(stmt)?
				Ok({ id, sport, day, dw: dw != 0, raw, trn, rgps })
			},
		})?
		Ok(List.first(rows).map_err(|_| NotFound))
	}

	mark_session! : Str, Session, Str, Str, Bool => Try({}, _)
	mark_session! = |path, s, kind, signal, apply_zones| {
		family = Sports.canonical(s.sport)
		wanted = Thresholds.test_family(kind)
		# where the session was recorded (Sports.setting): a pace test reads the
		# session's speed, and sets the threshold of the speed population it
		# stores its bests for (Sports.speed_stored): a treadmill run's sets the
		# treadmill runs', while a boat on the water or an indoor ride stores none
		place = Sports.setting(s.sport, if (s.trn == 1) Ok(Bool.True) else if (s.trn == 0) Ok(Bool.False) else Err(Missing))
		if wanted != "" and wanted != family {
			Output.err_out!("test_wrong_sport", "a ${kind} test is a ${wanted} protocol; activity ${I64.to_str(s.id)} is ${s.sport}")
		} else if signal == "pace" and !(Sports.speed_stored(s.sport, place)) {
			Output.err_out!("test_speed_not_counted", "activity ${I64.to_str(s.id)} was ${if (Sports.on_water(s.sport, place)) "rowed on the water, where a boat's speed follows wind and stream" else "recorded on a training machine (Strava's indoor flag), whose belt does not measure the speed an outdoor session does"}, so its speed sets no threshold pace; mark a ${kind} test on a session recorded ${if (Sports.on_water(s.sport, place)) "on an erg" else "outdoors"}")
		} else {
			streams = if (s.raw == "") Streams.empty_streams else (Streams.decode_streams(NotNull(s.raw))).streams
			# the filters analyze scores with: estimated watts are a model, not a
			# measurement, and out-of-band samples are sensor junk
			watts = if (s.dw) List.keep_if(Streams.stream_pairs(streams.time, streams.watts), |p| Metrics.valid_watts(p.v)) else []
			hr = List.keep_if(Streams.stream_pairs(streams.time, streams.heartrate), |p| Metrics.valid_hr(p.v))
			td = Streams.dist_time(streams.time, streams.distance)
			# a css test times its swims over the series analyze reads the swim
			# by, its laps when they mark a rest, so a rest is inside neither
			laps = if (kind == "css") Analyze.load_laps!(path, s.id)? else []
			swim = (Analyze.pace_input(streams, Sports.on_water(s.sport, place), laps, s.sport, Pace.recorded(s.sport, Analyze.route_of(s.rgps)))).swim
			match Thresholds.test_threshold(kind, swim, watts, hr, td.time, td.dist) {
				Err(NeedsPower) => Output.err_out!("test_needs_power", "activity ${I64.to_str(s.id)} has no measured power stream long enough for a ${kind} test")
				Err(NeedsHr) => Output.err_out!("test_needs_hr", "activity ${I64.to_str(s.id)} has no heart-rate stream holding 20 unbroken minutes, which a tt30 test reads")
				Err(NeedsDistance) => Output.err_out!("test_needs_distance", "activity ${I64.to_str(s.id)} has no distance stream covering the ${kind} distance")
				Err(NotCovered) => Output.err_out!("test_distance_not_covered", "activity ${I64.to_str(s.id)} has a distance stream, but no 400 m and separate 200 m swum between rests, which a ${kind} test times; a 400 yd swim is 365.76 m and covers no 400 m")
				Err(Implausible) => Output.err_out!("test_implausible", "activity ${I64.to_str(s.id)}'s efforts do not fit a ${kind} test: its longer best is not below its shorter one")
				Err(UnknownKind) => Output.err_out!("bad_test_kind", "'${kind}' is not a test kind — one of ${Str.join_with(Thresholds.test_kinds, ", ")}")
				Ok(value) => {
					Sql.execute!({
						path: Path.utf8(path),
						query: "INSERT OR REPLACE INTO threshold_tests (activity_id, kind, signal, value, marked_at) VALUES (:id, :kind, :sig, :v, :at)",
						bindings: [
							{ name: ":id", value: Integer(s.id) },
							{ name: ":kind", value: String(kind) },
							{ name: ":sig", value: String(signal) },
							{ name: ":v", value: Real(value) },
							{ name: ":at", value: String(Dates.epoch_to_iso(Db.now_secs!({}))) },
						],
					})?
					zones = if (apply_zones) Intensity.lthr_zone_bounds(value) else { z1_max: 0.0, z2_max: 0.0, z3_max: 0.0, z4_max: 0.0 }
					zone_sports = if (apply_zones) Sports.members(s.sport) else []
					_ = if apply_zones {
						write_zones!(path, zone_sports, zones)?
					} else {}
					until =
						match Dates.date_str_to_days(s.day) {
							Ok(d) => Dates.days_to_date_str(d + Thresholds.test_in_force_days)
							Err(_) => s.day
						}
					payload = {
						activity_id: s.id,
						date: s.day,
						sport: s.sport,
						kind,
						signal,
						value,
						unit: unit_of(signal),
						in_force_until: until,
						zones_applied: apply_zones,
						zones,
						zone_sports,
					}
					Output.out!(payload, render)
				}
			}
		}
	}

	# the per-sport zone keys for every sport in the test's family, so an indoor or
	# trail session of that family reads the zones its own test set
	write_zones! : Str, List(Str), { z1_max : F64, z2_max : F64, z3_max : F64, z4_max : F64 } => Try({}, _)
	write_zones! = |path, sports, z| {
		_ = List.map_try!(
			sports,
			|sport| {
				Db.config_set!(path, Intensity.hr_zone_key(1, sport), Render.fmt0(z.z1_max))?
				Db.config_set!(path, Intensity.hr_zone_key(2, sport), Render.fmt0(z.z2_max))?
				Db.config_set!(path, Intensity.hr_zone_key(3, sport), Render.fmt0(z.z3_max))?
				Db.config_set!(path, Intensity.hr_zone_key(4, sport), Render.fmt0(z.z4_max))
			},
		)?
		Ok({})
	}

	unit_of : Str -> Str
	unit_of = |signal| if (signal == "power") "W" else if (signal == "pace") "m/s" else "bpm"

	render = |p| {
		shown = if (p.signal == "power") "${Render.fmt0(p.value)} W" else if (p.signal == "pace") "${Render.fmt2(p.value)} m/s" else "${Render.fmt0(p.value)} bpm"
		head = "activity ${I64.to_str(p.activity_id)} (${p.date}, ${p.sport}) marked as a ${p.kind} test: ${p.signal} threshold ${shown}, in force through ${p.in_force_until}"
		tail = "\nrun `stride analyze` to rescore"
		if (p.zones_applied) Str.concat(head, Str.concat("\n${p.sport} family HR zones set from it: z1 max ${Render.fmt0(p.zones.z1_max)} z2 max ${Render.fmt0(p.zones.z2_max)} z3 max ${Render.fmt0(p.zones.z3_max)} z4 max ${Render.fmt0(p.zones.z4_max)}", tail)) else Str.concat(head, tail)
	}

	# ── told efforts (ADR 0032) ─────────────────────────────────────────
	# `stride tell <sport> <effort>` keeps one recent best effort an
	# athlete tells stride, in their own words, for the next analyze to
	# score; `none` keeps that they declined, so setup asks no more; `stride
	# untell <sport>` forgets it. The words are checked against
	# their sport's relation here, so a refused effort is never stored.

	tell! : Str, Str, Str, Bool => Try({}, _)
	tell! = |sport, effort, date, open_water| {
		path = Db.open_db!({})?
		match keep!(path, sport, effort, date, open_water)? {
			Refused(code, message) => refuse!(code, message)
			Kept(k) => {
				w = k.words
				declined = w.relation == Told.declined
				reach = Told.span(w.effort_date)
				sig = Told.signal(w.sport)
				payload = {
					sport: w.sport,
					declined,
					relation: w.relation,
					setting: w.setting,
					distance_m: w.metres,
					seconds: w.seconds,
					watts: w.watts,
					distance2_m: w.metres2,
					seconds2: w.seconds2,
					effort: Told.describe(w),
					effort_date: w.effort_date,
					told_on: w.told_on,
					signal: sig,
					threshold: k.value,
					unit: if (declined) "" else if (sig == "power") "W" else "m/s",
					scores_from: reach.from,
					scores_until: reach.until,
					replaced: k.replaced,
				}
				Output.out!(payload, |p| tell_screen(w, p.threshold))
			}
		}
	}

	# A refused effort's envelope, each code named at its emit, where the
	# error-code contract is read from.
	refuse! : Str, Str => Try({}, _)
	refuse! = |code, message|
		if (code == "bad_sport") Output.err_out!("bad_sport", message)
		else if (code == "bad_effort") Output.err_out!("bad_effort", message)
		else if (code == "bad_date") Output.err_out!("bad_date", message)
		else if (code == "effort_implausible") Output.err_out!("effort_implausible", message)
		else Output.err_out!("effort_out_of_range", message)

	# Reads an athlete's answer for a sport against its relation and keeps it,
	# replacing the sport's earlier one: Kept with the words, the threshold
	# (0 when declined) and whether one was kept before, or Refused with the
	# error code and the plain sentence, storing nothing. `date` is the day
	# the effort was made, empty for today. `stride setup` keeps its answers
	# through it too.
	keep! : Str, Str, Str, Str, Bool => Try([Kept({ words : Told.Words, value : F64, replaced : Bool }), Refused(Str, Str)], _)
	keep! = |path, sport, effort, date, open_water| {
		today = Db.today_days!(Db.resolve_time_mode!(path))
		day =
			if Str.is_empty(date) {
				Ok(today)
			} else if Dates.is_usable_date(date) {
				Dates.date_str_to_days(date)
			} else {
				Err(BadDate)
			}
		match (Told.parse(sport, effort, if (open_water) "open water" else ""), day) {
			(Err(BadSport), _) => Ok(Refused("bad_sport", "'${sport}' is not a sport stride takes a told effort for: one of ${Str.join_with(Told.sports, ", ")}"))
			(Err(BadEffort), _) => Ok(Refused("bad_effort", "'${effort}' is not a ${Told.sport_name(sport)} effort stride reads: give it as ${Told.example(sport)}, or `none` to say there is none"))
			(Err(SwimDistances), _) => Ok(Refused("effort_out_of_range", "stride reads critical swim speed from a 400 and a 200, the distances the published method uses; '${effort}' gives other distances, so it sets none"))
			(Ok(_), Err(_)) => Ok(Refused("bad_date", "--date needs a calendar date written YYYY-MM-DD, the day the effort was made — got '${date}'"))
			(Ok(_), Ok(d)) if d > today => Ok(Refused("bad_date", "${Dates.days_to_date_str(d)} is after today; a told effort is one already made"))
			(Ok(parsed), Ok(d)) => {
				words = { ..parsed, effort_date: if (parsed.relation == Told.declined) "" else Dates.days_to_date_str(d), told_on: Dates.days_to_date_str(today) }
				ratios = Db.erg_ratio_rows!(path)?
				at = Scoring.erg_scale_at(ratios, d * 86400 + 43200)
				match Told.value(words, if (at > 0.0) at else 1.0) {
					Err(Declined) => store_told!(path, words, 0.0)
					Err(r) => {
						refused = Told.refusal(words, r)
						Ok(Refused(refused.code, refused.message))
					}
					Ok(v) => store_told!(path, words, v)
				}
			}
		}
	}

	# stores a told effort's words, replacing the sport's earlier ones
	store_told! : Str, Told.Words, F64 => Try([Kept({ words : Told.Words, value : F64, replaced : Bool }), Refused(Str, Str)], _)
	store_told! = |path, w, value| {
		replaced = has_told!(path, w.sport)?
		null_if_zero = |v| if (v > 0.0) Real(v) else Null
		Sql.execute!({
			path: Path.utf8(path),
			query: "INSERT OR REPLACE INTO told_efforts (sport, relation, setting, metres, seconds, watts, metres2, seconds2, effort_date, told_on) VALUES (:sport, :rel, :setting, :m, :s, :w, :m2, :s2, :eff, :told)",
			bindings: [
				{ name: ":sport", value: String(w.sport) },
				{ name: ":rel", value: String(w.relation) },
				{ name: ":setting", value: String(w.setting) },
				{ name: ":m", value: null_if_zero(w.metres) },
				{ name: ":s", value: null_if_zero(w.seconds) },
				{ name: ":w", value: null_if_zero(w.watts) },
				{ name: ":m2", value: null_if_zero(w.metres2) },
				{ name: ":s2", value: null_if_zero(w.seconds2) },
				{ name: ":eff", value: if (Str.is_empty(w.effort_date)) Null else String(w.effort_date) },
				{ name: ":told", value: String(w.told_on) },
			],
		})?
		Ok(Kept({ words: w, value, replaced }))
	}

	# the human answer to a told effort
	tell_screen : Told.Words, F64 -> Str
	tell_screen = |w, value| {
		name = Told.sport_name(w.sport)
		if w.relation == Told.declined {
			"${name}: you told stride there is none, so it will not ask again. Your ${Told.scores_words(w)} score from heart rate or from how hard you say they felt; `stride tell ${w.sport} <effort>` sets one any time."
		} else {
			reach = Told.span(w.effort_date)
			"${name}: you told stride ${Told.describe(w)} on ${w.effort_date}, which sets a threshold of ${Told.threshold_words(w.sport, value)}, through ${Told.relation_words(w.relation)}.\nIt scores your ${Told.scores_words(w)} from ${reach.from} until ${Told.replaced_by(w.sport)} sets one, and no later than ${reach.until}.\nrun `stride analyze` to rescore"
		}
	}

	has_told! : Str, Str => Try(Bool, _)
	has_told! = |path, sport| {
		n = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM told_efforts WHERE sport = :sport",
			bindings: [{ name: ":sport", value: String(sport) }],
			row: Sql.i64("n"),
		})?
		Ok(n > 0)
	}

	untell! : Str => Try({}, _)
	untell! = |sport| {
		path = Db.open_db!({})?
		if !(List.contains(Told.sports, sport)) {
			Output.err_out!("bad_sport", "'${sport}' is not a sport stride takes a told effort for: one of ${Str.join_with(Told.sports, ", ")}")
		} else if !(has_told!(path, sport)?) {
			Output.err_out!("told_effort_not_found", "no told ${Told.sport_name(sport)} effort is kept")
		} else {
			Sql.execute!({
				path: Path.utf8(path),
				query: "DELETE FROM told_efforts WHERE sport = :sport",
				bindings: [{ name: ":sport", value: String(sport) }],
			})?
			Output.out!({ sport, untold: Bool.True }, |p| "stride forgot the ${Told.sport_name(p.sport)} effort you told it: it sets nothing now — run `stride analyze` to rescore")
		}
	}
}
