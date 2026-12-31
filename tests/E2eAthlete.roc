# The athlete role (E2E_MODE=athlete): turns a fake athlete's spec
# (tests/athletes/<name>.json, ADR 0028) into the SQL program that writes the
# loopback mock's fixtures, and prints it. E2E_SPEC names the spec and
# E2E_FIXTURE_DIR the folder the program's export writes the mock's files
# into; tools/fake-athletes.sh runs the program with sqlite3 and serves the
# folder.
#
# A spec is an ordered list of steps, each a statement of
# tests/E2eAthleteSql.roc (sessions, streams, recording habits, logs and
# ratings) or a recording of tests/E2eAthleteRecordings.roc, run in the order
# the spec lists them, so a step reads the sessions every step before it
# wrote. schemas/athlete.json declares every key a step may carry.
#
# The harness decodes no JSON in Roc (tests/e2e.roc's header says why): jq
# flattens each step to one line of tab-separated `key=value` fields, an
# object's entries as `key.entry=value`, an array's elements joined by
# commas (a log's sets as `exercise:kg:reps`), a boolean as 1 or 0, and a
# null left out. A value therefore holds no tab, newline or comma where a
# list is read.

import pf.Stdout
import pf.Stderr
import E2eKit exposing [env_or!, sh!]
import E2eAthleteSql exposing [export_strava, gps_runs, gps_streams, hr_gaps, log, logs, modes, one, pastes, plan, prelude, rate, rate_by_kind, series, stream_kinds, streams, two_classes, wprime_table]
import E2eAthleteRecordings exposing [around_break, couch_to_5k, easy_pool, gym_hr, lake_swims, odd_hr, pool_swimmer, ramp, relative_effort, steady_swims, treadmill_weeks, walker_positions, walker_sessions, weekly]

E2eAthlete :: [].{
	run_athlete! : {} => Try({}, [AthleteFailed])
	run_athlete! = |{}| {
		spec = env_or!("E2E_SPEC", "")
		dir = env_or!("E2E_FIXTURE_DIR", "")
		if Str.is_empty(spec) or Str.is_empty(dir) {
			_ = Stderr.line!("the athlete role needs E2E_SPEC, a spec's path, and E2E_FIXTURE_DIR, the folder its fixtures go to")
			Err(AthleteFailed)
		} else {
			flat = sh!("jq -r '${flatten_jq}' '${spec}' && echo '${done_mark}'")
			if !(Str.ends_with(Str.trim(flat), done_mark)) {
				_ = Stderr.line!("jq could not read the spec ${spec}: ${flat}")
				Err(AthleteFailed)
			} else {
				lines = List.drop_if(Str.split_on(flat, "\n"), |l| Str.is_empty(l) or l == done_mark)
				match athlete_program(lines, dir) {
					Ok(sql) => {
						_ = Stdout.write!(sql)
						Ok({})
					}
					Err(why) => {
						_ = Stderr.line!("${spec}: ${why}")
						Err(AthleteFailed)
					}
				}
			}
		}
	}

	done_mark : Str
	done_mark = "-- every step read"

	# one line per step, as the header says
	flatten_jq : Str
	flatten_jq =
		\\def flat: if type == "boolean" then (if . then "1" else "0" end) else tostring end;
		\\.steps[] | [to_entries[] | select(.key != "note") | .key as $k | .value as $v
		\\  | if ($v | type) == "object" then ($v | to_entries[] | $k + "." + .key + "=" + (.value | flat))
		\\    elif ($v | type) == "array" then $k + "=" + ($v | map(if type == "object" then [.exercise, .kg, .reps] | map(tostring) | join(":") else tostring end) | join(","))
		\\    elif $v == null then empty
		\\    else $k + "=" + ($v | flat) end] | join([9] | implode)

	# the whole program: the tables, every step in order, and the export
	athlete_program : List(Str), Str -> Try(Str, Str)
	athlete_program = |lines, dir| {
		steps = List.map(lines, parse_line)
		rendered = List.map_try(
			List.map_with_index(steps, |s, i| (s, i)),
			|(s, i)| step_sql(s).map_err(|why| "step ${U64.to_str(i + 1)}: ${why}"),
		)?
		if List.is_empty(rendered) {
			Err("the spec lists no step")
		} else {
			Ok(Str.join_with(List.concat([prelude, wprime_table], List.append(rendered, export_strava(dir))), "\n").concat("\n"))
		}
	}

	Step : List((Str, Str))

	parse_line : Str -> Step
	parse_line = |line|
		List.map(
			Str.split_on(line, "\t"),
			|field|
				match Str.split_first(field, "=") {
					Ok({ before, after }) => (before, after)
					Err(_) => (field, "")
				},
		)

	get : Step, Str -> Try(Str, Str)
	get = |step, key|
		match List.find_first(step, |(k, _)| k == key) {
			Ok((_, v)) => Ok(v)
			Err(_) => Err("no ${key}")
		}

	opt : Step, Str, Str -> Str
	opt = |step, key, dflt| get(step, key).ok_or(dflt)

	# the entries of an object key, `key.entry=value`, in the spec's order
	entries : Step, Str -> List((Str, Str))
	entries = |step, key|
		List.keep_oks(
			step,
			|(k, v)|
				match Str.split_first(k, ".") {
					Ok({ before, after }) if before == key => Ok((after, v))
					_ => Err(NotThisKey)
				},
		)

	list : Step, Str -> List(Str)
	list = |step, key|
		match get(step, key) {
			Ok(v) => List.drop_if(Str.split_on(v, ","), Str.is_empty)
			Err(_) => []
		}

	# a day as SQL: `ago` days before today, `ahead` days after it, or `plus`
	# days after the start of the month `month_back` months back
	day_sql : Step -> Try(Str, Str)
	day_sql = |step|
		match get(step, "day.ago") {
			Ok(ago) => Ok("date('now', '-${ago} days')")
			Err(_) =>
				match get(step, "day.ahead") {
					Ok(ahead) => Ok("date('now', '+${ahead} days')")
					Err(_) => {
						back = get(step, "day.month_back")?
						plus = get(step, "day.plus")?
						Ok("date(date('now', 'start of month', '-${back} months'), '+${plus} days')")
					}
				}
		}

	# A planned session: done on the day of the session `id` names, linked
	# to it; open or skipped on the step's `day`, a skipped one with its
	# `reason`.
	plan_sql : Step -> Try(Str, Str)
	plan_sql = |step| {
		status = opt(step, "status", "open")
		intent = get(step, "intent")?
		detail = get(step, "detail")?
		on = |day, act| Ok(plan({ day, intent, detail, rationale: opt(step, "rationale", ""), target: opt(step, "target", ""), status, act, reason: opt(step, "reason", "") }))
		match status {
			"done" => {
				id = int(step, "id")?
				on("(SELECT day FROM sess WHERE id = ${I64.to_str(id)})", I64.to_str(id))
			}

			"open" => on(day_sql(step)?, "NULL")
			"skipped" =>
				if Str.is_empty(opt(step, "reason", "")) {
					Err("a skipped session gives its reason")
				} else {
					on(day_sql(step)?, "NULL")
				}

			_ => Err("a planned session is open, done or skipped, not ${status}")
		}
	}

	int : Step, Str -> Try(I64, Str)
	int = |step, key| {
		v = get(step, key)?
		I64.from_str(v).map_err(|_| "${key} is not a whole number: ${v}")
	}

	step_sql : Step -> Try(Str, Str)
	step_sql = |step| {
		what = get(step, "do")?
		match what {
			"series" => {
				mode = get(step, "mode")?
				if List.contains(modes, mode) {
					Ok(
						series({
							id0: get(step, "id0")?,
							sport: get(step, "sport")?,
							n: get(step, "n")?,
							from: get(step, "from")?,
							step: get(step, "step")?,
							cruise: opt(step, "cruise", "NULL"),
							hr: opt(step, "hr", "0"),
							p: opt(step, "p", "NULL"),
							v: opt(step, "v", "NULL"),
							mode,
						}),
					)
				} else {
					Err("no mode ${mode}")
				}
			}

			"one" =>
				Ok(
					one({
						id: get(step, "id")?,
						sport: get(step, "sport")?,
						day: day_sql(step)?,
						secs: get(step, "secs")?,
						cruise: opt(step, "cruise", "NULL"),
						hr: opt(step, "hr", "0"),
						p: opt(step, "p", "NULL"),
						v: opt(step, "v", "NULL"),
						kind: get(step, "kind")?,
						hard_s: opt(step, "hard_s", "0"),
					}),
				)

			"weekly" => {
				mode = get(step, "mode")?
				Ok(
					weekly({
						id0: get(step, "id0")?,
						sport: get(step, "sport")?,
						weeks: get(step, "weeks")?,
						weekdays: Str.join_with(list(step, "weekdays"), ", "),
						secs: get(step, "secs")?,
						hr: opt(step, "hr", "0"),
						mode,
						hro: opt(step, "hro", "0"),
					}),
				)
			}

			"set" => {
				sets = entries(step, "set")
				if List.is_empty(sets) {
					Err("a set step sets nothing")
				} else {
					assigned = Str.join_with(List.map(sets, |(k, v)| "${k} = ${v}"), ", ")
					match get(step, "where") {
						Ok(w) => Ok("UPDATE sess SET ${assigned} WHERE ${w};")
						Err(_) => Ok("UPDATE sess SET ${assigned};")
					}
				}
			}

			"twin" => {
				offset = get(step, "offset")?
				w = get(step, "where")?
				Ok("INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn, hro, c2, twin) SELECT id + ${offset}, sport, day, secs, cruise, hr, NULL, v, kind, hard_s, trn, hro, c2, id FROM sess WHERE ${w};")
			}

			"erg_k" => {
				k = get(step, "k")?
				Ok("INSERT INTO erg_k_fx (k) VALUES (${k});")
			}

			"streams" => {
				kinds = list(step, "kinds")
				match List.find_first(kinds, |k| !(List.contains(stream_kinds, k))) {
					Ok(bad) => Err("no stream kind ${bad}")
					Err(_) => Ok(streams(get(step, "where")?, kinds))
				}
			}

			"gps_streams" => Ok(gps_streams(get(step, "where")?))
			"gps_runs" => Ok(gps_runs(get(step, "where")?))
			"hr_gaps" => Ok(hr_gaps(get(step, "late")?, get(step, "drops")?))
			"two_classes" => Ok(two_classes(get(step, "where")?))
			"log" => Ok(log(get(step, "id")?, list(step, "sets")))
			"logs" => Ok(logs(int(step, "id0")?, int(step, "n")?, int(step, "rise")?))
			"pastes" => Ok(pastes(get(step, "id0")?, get(step, "n")?))
			"rate" => Ok(rate(get(step, "where")?, opt(step, "rpe", rate_by_kind)))

			"strava_rate" => {
				table = opt(step, "table", "sess")
				if table == "sess" or table == "rates_fx" {
					pe = get(step, "pe")?
					prefer = get(step, "prefer")?
					w = get(step, "where")?
					Ok("INSERT OR REPLACE INTO strava_rates_fx (id, pe, prefer) SELECT id, ${pe}, ${prefer} FROM ${table} WHERE ${w};")
				} else {
					Err("a Strava rating reads sess or rates_fx, not ${table}")
				}
			}

			"relative_effort" => Ok(relative_effort)

			"ramp" => {
				build = list(step, "build")
				match build {
					[b7, b6, b5, b4] =>
						Ok(
							ramp({
								weekdays: Str.join_with(list(step, "weekdays"), ", "),
								secs: get(step, "secs")?,
								p: get(step, "p")?,
								spike: get(step, "spike")?,
								b7,
								b6,
								b5,
								b4,
							}),
						)

					_ => Err("a ramp's build is four weeks of seconds")
				}
			}

			"around_break" =>
				Ok(
					around_break({
						id0: get(step, "id0")?,
						after: opt(step, "after", "0") == "1",
						n: opt(step, "n", "0"),
						step: get(step, "step")?,
						p: get(step, "p")?,
						from_months: get(step, "from_months")?,
						to_months: get(step, "to_months")?,
					}),
				)

			"odd_hr" => Ok(odd_hr)
			"steady_swims" => Ok(steady_swims)
			"couch_to_5k" => Ok(couch_to_5k)
			"treadmill_weeks" => Ok(treadmill_weeks(get(step, "from_week")?))
			"pool_swimmer" => Ok(pool_swimmer)
			"easy_pool" => Ok(easy_pool)
			"lake_swims" => Ok(lake_swims)
			"walker_sessions" => Ok(walker_sessions)
			"walker_positions" => Ok(walker_positions)
			"gym_hr" => Ok(gym_hr)
			"plan" => plan_sql(step)
			_ => Err("no step ${what}")
		}
	}
}
