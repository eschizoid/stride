import Db
import Output
import Strava
import OpenMeteo
import Analyze
import Plan
import ThresholdTest
import Told
import ReportHealth
import Config
import Render
import RenderSync
import RenderWeather
import Sql
import Drain
import Dates
import Platform
import core.Sports
import core.Units
import pf.Stdin
import pf.Env
import pf.OsStr
import pf.Cmd
import pf.Path
import pf.Tcp
import pf.Duration

# ── `stride setup` (#644): the first run, one step at a time ─────────────
#
# Walks Config.setup_steps and stops at the first one the database does not
# already satisfy, so a rerun resumes and repeats nothing. Two ways to drive it:
#
#   human   bare `stride setup` prompts for each value, receives the Strava
#           code on a loopback listener (falling back to a paste), lists the
#           activities, proposes heart-rate zones from them, and runs the first
#           sync to its end, waiting for Strava's read windows (ADR 0021).
#   machine `stride setup --json` never reads stdin and never waits. Each call
#           answers with the next step and the values it needs; `stride setup
#           key=value` supplies one (client_id, client_secret, code, timezone,
#           threshold_hr or max_hr). A call with no value runs a step that needs
#           none: the activity list, or one read window of the first sync,
#           answered with what is still owed and when the next call can continue.
Setup :: [].{
	SetupInput : [None, Pair(Str, Str)]

	# analyze as sync runs it, with the plan's stored target results refreshed after
	settle! : Str => Try(Strava.Settled, _)
	settle! = |path| Analyze.settle!(path, Plan.refresh_all_target_results!)

	setup! : SetupInput => Try({}, _)
	setup! = |input| {
		# before anything is created, so an empty database never hides the old one
		Db.refuse_if_elsewhere!({})?
		dir = Db.stride_dir!({})?
		db_existed = ((Path.is_file!(Path.utf8(Db.db_path!({})?))) ?? False)
		_ = Path.create_dir!(Path.utf8(dir))
		path = Db.open_db!({})?
		# credentials supplied through the environment are stored like `key=`
		# ones, so the next call (with or without them) sees the same app
		stored = store_env_creds!(path)?
		ran0 = List.concat(if (db_existed) [] else ["init"], stored)
		applied =
			match input {
				None => Ok("")
				Pair(key, val) => apply!(path, key, val).map_ok(|_| key)
			}
		match applied {
			Err(BadInput(code, msg)) => Output.err_out!(code, msg)
			Err(other) => Err(other)
			Ok(key) => {
				ran = if (key == "") ran0 else List.append(ran0, key)
				human = !(Output.json_mode!({}))
				when_bare = match input {
					None => True
					Pair(_, _) => False
				}
				if human and when_bare {
					# Ctrl-C anywhere in the walk names `stride setup`, which resumes it
					match Strava.interruptible!(True, "stride setup", |{}| walk!(path)) {
						Err(NoTerminal) => {
							# the prompt was written without a newline; end its row first
							Output.human_line!("")?
							Output.err_out!("stdin_closed", no_terminal_msg)
						}
						Err(e) => Err(e)
						Ok(_) => report!(path, ran, 0)
					}
				} else if when_bare {
					# a step with nothing to supply runs in this call, without waiting
					next = Config.setup_next(state!(path)?)
					if next == "activities" {
						at = match list_step!(path, False)? {
							Listed => 0
							Stopped(t) => t
						}
						report!(path, List.append(ran, "activities"), at)
					} else if next == "sync" {
						r = sync_step!(path, False)?
						report!(path, List.append(ran, "sync"), r.resume_epoch)
					} else {
						report!(path, ran, 0)
					}
				} else {
					report!(path, ran, 0)
				}
			}
		}
	}

	# ── state ──────────────────────────────────────────────────────────
	state! : Str => Try(Config.SetupState, _)
	state! = |path| {
		has! = |key|
			match Db.config_opt!(path, key)? {
				Found(v) => Ok(Str.trim(v) != "")
				NotFound => Ok(False)
			}
		cred! = |env_name, key|
			match Env.var_str!(OsStr.from_str(env_name)) {
				Ok(v) if Str.trim(v) != "" => Ok(True)
				_ => has!(key)
			}
		client_id = cred!("STRAVA_CLIENT_ID", "strava_client_id")?
		client_secret = cred!("STRAVA_CLIENT_SECRET", "strava_client_secret")?
		token = has!("strava_refresh_token")?
		# done only when the engine resolves it, the same test doctor reports;
		# resolved per state read, since a setup run can store the zone between reads
		timezone = Db.timezone_known(Db.resolve_time_mode!(path))
		z1 = has!("hr_z1_max")?
		z2 = has!("hr_z2_max")?
		z3 = has!("hr_z3_max")?
		z4 = has!("hr_z4_max")?
		listed = has!("last_sync_epoch")?
		owed = owed!(path)?
		efforts = List.is_empty(efforts_owed!(path)?)
		Ok({ db: True, client: client_id and client_secret, token, timezone, listed, zones: z1 and z2 and z3 and z4, efforts, synced: listed and owed == 0 })
	}

	# The sports among Told.sports the activity list holds that stride has
	# neither a told effort nor a declination for, nor a session scored
	# against a threshold it measured (a test or a hard effort, which a told
	# effort never outranks, ADR 0032), in Told.sports order: road or any
	# runs, rides, rows on an erg and swims. Only these are asked.
	efforts_owed! : Str => Try(List(Str), _)
	efforts_owed! = |path| {
		held = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT s FROM (SELECT CAST(CASE a.sport_family WHEN 'Run' THEN 'run' WHEN 'Ride' THEN 'ride' WHEN 'Swim' THEN 'swim' WHEN 'Rowing' THEN (CASE WHEN ${Sports.on_water_sql("a")} THEN '' ELSE 'row' END) ELSE '' END AS TEXT) AS s, MAX(COALESCE(m.ftp_source_used IN ('test', 'derived'), 0) OR COALESCE(m.pace_source_used IN ('test', 'derived'), 0)) AS measured FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id GROUP BY 1) WHERE measured = 0",
			bindings: [],
			rows: Sql.str("s"),
		})?
		kept = List.map(Db.told_rows!(path)?, |w| w.sport)
		Ok(List.keep_if(Told.sports, |s| List.contains(held, s) and !(List.contains(kept, s))))
	}

	# the fetches the first sync still owes: streams, descriptions and routes
	owed! : Str => Try(I64, _)
	owed! = |path| Ok(Strava.pending_streams!(path)? + Strava.pending_notes!(path)? + Strava.pending_routes!(path)? + Strava.pending_laps!(path)?)

	# ── one supplied value ─────────────────────────────────────────────
	apply! : Str, Str, Str => Try({}, _)
	apply! = |path, key, raw| {
		val = Str.trim(raw)
		if val == "" {
			Err(BadInput("bad_value", "${key}= needs a value"))
		} else if key == "client_id" {
			set_cred!(path, "strava_client_id", val)
		} else if key == "client_secret" {
			set_cred!(path, "strava_client_secret", val)
		} else if key == "code" {
			match Config.oauth_code(val) {
				Err(NoCode) => Err(BadInput("bad_value", "code= takes the code, or the whole address the browser landed on; that one carries no code (an error=access_denied address means Authorize was not clicked)"))
				Ok(code) =>
					match (Strava.client_cred!(path, "STRAVA_CLIENT_ID", "strava_client_id"), Strava.client_cred!(path, "STRAVA_CLIENT_SECRET", "strava_client_secret")) {
						(Ok(id), Ok(secret)) => Strava.exchange_code!(path, id, secret, code).map_ok(|_| {})
						(Err(MissingEnv(_)), _) | (_, Err(MissingEnv(_))) => Err(BadInput("missing_client_creds", "supply client_id= and client_secret= before code="))
						(Err(other), _) | (_, Err(other)) => Err(other)
					}
			}
		} else if key == "timezone" {
			if Platform.zone_known!(val) {
				Db.config_set!(path, "timezone", val)
			} else {
				Err(BadInput("bad_value", "timezone= takes an IANA zone name such as America/Chicago; '${val}' is not a zone this system can place"))
			}
		} else if List.contains(List.map(Told.sports, effort_key), key) {
			sport = Str.drop_suffix(key, "_effort")
			match ThresholdTest.keep!(path, sport, val, "", Bool.False)? {
				Refused(code, message) => Err(BadInput(code, message))
				Kept(_) => Ok({})
			}
		} else if key == "threshold_hr" or key == "max_hr" {
			match I64.from_str(val) {
				Ok(bpm) if Config.plausible_hr(bpm) => {
					bounds = Config.zone_bounds(if (key == "threshold_hr") Threshold(bpm) else Max(bpm))
					store_zones!(path, bounds)
				}
				_ => Err(BadInput("bad_value", "${key}= takes a heart rate in whole beats per minute between 35 and 220; got '${val}'"))
			}
		} else {
			Err(BadInput("unknown_key", "setup takes client_id=, client_secret=, code=, timezone=, threshold_hr=, max_hr=, run_effort=, ride_effort=, row_effort= or swim_effort=; got '${key}='"))
		}
	}

	# a changed client id or secret belongs to a different app, so the tokens
	# the old one earned are cleared and authorize runs again
	set_cred! : Str, Str, Str => Try({}, _)
	set_cred! = |path, key, val| {
		before = match Db.config_opt!(path, key)? {
			Found(v) => Str.trim(v)
			NotFound => ""
		}
		Db.config_set!(path, key, val)?
		if before != "" and before != val {
			Db.config_delete!(path, "strava_access_token")?
			Db.config_delete!(path, "strava_refresh_token")?
			Db.config_delete!(path, "strava_expires_at")
		} else {
			Ok({})
		}
	}

	# STRAVA_CLIENT_ID / STRAVA_CLIENT_SECRET in the environment are stored, through
	# set_cred! so a changed credential still clears the old app's tokens; the
	# keys stored are named in the run's `ran` list
	store_env_creds! : Str => Try(List(Str), _)
	store_env_creds! = |path| {
		one! = |env_name, key, label|
			match Env.var_str!(OsStr.from_str(env_name)) {
				Ok(v) if Str.trim(v) != "" => set_cred!(path, key, Str.trim(v)).map_ok(|_| [label])
				_ => Ok([])
			}
		id = one!("STRAVA_CLIENT_ID", "strava_client_id", "client_id")?
		secret = one!("STRAVA_CLIENT_SECRET", "strava_client_secret", "client_secret")?
		Ok(List.concat(id, secret))
	}

	# an empty answer keeps the stored value
	keep_or_set! : Str, Str, Str => Try({}, _)
	keep_or_set! = |path, key, val| if (val == "") Ok({}) else set_cred!(path, key, val)

	store_zones! : Str, List(I64) => Try({}, _)
	store_zones! = |path, bounds|
		List.map_try!(
			List.map_with_index(bounds, |b, i| { b, i }),
			|z| Db.config_set!(path, "hr_z${(z.i + 1).to_str()}_max", b_str(z.b)),
		).map_ok(|_| {})

	b_str : I64 -> Str
	b_str = |b| b.to_str()

	# ── the machine answer ─────────────────────────────────────────────
	# `resume_epoch` is when the sync step this call ran can continue, 0 when it
	# owes nothing or ran no sync
	report! : Str, List(Str), I64 => Try({}, _)
	report! = |path, ran, resume_epoch| {
		s = state!(path)?
		next = Config.setup_next(s)
		client_id = (Strava.client_cred!(path, "STRAVA_CLIENT_ID", "strava_client_id")) ?? ""
		proposed = if (next == "zones") Config.max_hr_estimate(session_maxima!(path)?) else NoEstimate
		guide = step_guide(next, client_id, proposed, if (next == "efforts") efforts_owed!(path)? else [])
		detected = if (next == "timezone") Platform.system_zone!({}) else ""
		complete : Bool
		complete = next == "done"
		interactive : Bool
		interactive = next == "strava_app" or next == "authorize"
		max_hr_proposed =
			match proposed {
				Estimate(e) => e.max
				NoEstimate => 0
			}
		Output.out!(
			{
				complete,
				next_step: next,
				interactive,
				needs: guide.needs,
				instruction: guide.instruction,
				authorize_url: guide.url,
				timezone_detected: detected,
				max_hr_proposed,
				zone_bounds_proposed: if (max_hr_proposed == 0) [] else Config.zone_bounds(Max(max_hr_proposed)),
				owed: owed!(path)?,
				resume_at: if (resume_epoch == 0) "" else Dates.epoch_to_iso(resume_epoch),
				ran,
				steps: List.map(Config.setup_steps, |step| { step, done: Config.setup_done(s, step) }),
			},
			|p| render(p),
		)
	}

	# every session's maximum heart rate the activity list carried
	session_maxima! : Str => Try(List(F64), _)
	session_maxima! = |path|
		Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(max_hr AS REAL) AS m FROM activities WHERE max_hr IS NOT NULL",
			bindings: [],
			rows: Sql.f64("m"),
		})

	# the key a told effort for `sport` is supplied by
	effort_key : Str -> Str
	effort_key = |sport| "${sport}_effort"

	step_guide : Str, Str, [Estimate({ max : I64, set_aside : I64 }), NoEstimate], List(Str) -> { needs : List(Str), instruction : Str, url : Str }
	step_guide = |next, client_id, proposed, owed|
		match next {
			"strava_app" => {
				needs: ["client_id", "client_secret"],
				instruction: "Create a Strava API app at https://www.strava.com/settings/api: any Application Name, Category \"Training\", Website http://localhost, Authorization Callback Domain localhost. Then pass its Client ID with `stride setup client_id=<id>`, and its Client Secret through the environment so it stays out of shell history: `STRAVA_CLIENT_SECRET=<secret> stride setup`.",
				url: "https://www.strava.com/settings/api",
			}
			"authorize" => {
				needs: ["code"],
				instruction: "Open authorize_url and click Authorize. The browser lands on a localhost address that fails to load; pass that whole address, quoted: `stride setup 'code=<address>'`.",
				url: Strava.authorize_url(client_id, "http://localhost"),
			}
			"timezone" => {
				needs: ["timezone"],
				instruction: "Confirm the athlete's timezone as an IANA name (timezone_detected is the system's): `stride setup timezone=<Area/City>`.",
				url: "",
			}
			"activities" => {
				needs: [],
				instruction: "Run `stride setup` with no value: it fetches the athlete's activity list from Strava, then proposes heart-rate zones from it.",
				url: "",
			}
			"zones" =>
				match proposed {
					Estimate(e) => {
						needs: ["threshold_hr", "max_hr"],
						instruction: "The activity list puts maximum heart rate at ${e.max.to_str()} bpm (${Config.estimate_basis(e)}), giving a threshold heart rate of ${(Config.threshold_from_max(e.max)).to_str()} bpm and the zone upper bounds in zone_bounds_proposed. Accept it with `stride setup max_hr=${e.max.to_str()}`, or give the threshold HR (the average of an all-out 30 to 60 minute effort) with `stride setup threshold_hr=<bpm>` or a known maximum with `stride setup max_hr=<bpm>`.",
						url: "",
					}
					NoEstimate => {
						needs: ["threshold_hr", "max_hr"],
						instruction: "Give one heart rate and the four zone bounds are derived from it: threshold HR (the average of an all-out 30 to 60 minute effort) with `stride setup threshold_hr=<bpm>`, or failing that maximum HR with `stride setup max_hr=<bpm>`.",
						url: "",
					}
				}
			"efforts" => {
				needs: List.map(owed, effort_key),
				instruction: "Ask the athlete, in conversation, for one recent best effort in each sport needs names, and pass each answer as it was given with `stride setup <sport>_effort=<effort>`: a run's distance and time without walking breaks (run_effort=5k/25:00), a ride's 20-minute or hour's average power from a power meter (ride_effort=20m/210W), an erg piece of 20 minutes or more by distance and time or by the monitor's average watts (row_effort=5000m/21:40 or row_effort=20m/180W), a swim's all-out 400 and 200 (swim_effort=400m/8:10,200m/3:50, or in yards). Never invent one or press for one: when the athlete has none or would rather not say, pass `<sport>_effort=none`, which setup keeps so it asks no more.",
				url: "",
			}
			"sync" => {
				needs: [],
				instruction: "Run `stride setup` with no value: each call fetches what Strava's read window allows and analyzes it, and answers with owed, the fetches still owed, and resume_at, the time the next call can continue. Do not call it again before resume_at: a call sooner finds the window spent and makes no progress.",
				url: "",
			}
			_ => { needs: [], instruction: "Setup is complete. `stride doctor` shows the database's health.", url: "" }
		}

	render = |p| {
		marks = List.map(p.steps, |s| "  ${if (s.done) "[x]" else "[ ]"} ${s.step}")
		head = if (p.complete) "setup complete" else "next: ${p.next_step}"
		url = if (p.authorize_url == "") [] else ["", p.authorize_url]
		Str.join_with(List.join([["setup"], marks, ["", head, Config.setup_human(p.next_step, p.timezone_detected, p.max_hr_proposed, p.zone_bounds_proposed)], url]), "\n")
	}

	# ── the steps that fetch ───────────────────────────────────────────
	# the activity list alone: setup proposes zones from it before any stream
	list_step! : Str, Bool => Try([Listed, Stopped(I64)], _)
	list_step! = |path, waits| {
		token = Strava.get_valid_token!(path)?
		match Strava.list_phase!(path, token, "", False, waits)? {
			Listed(_) => Ok(Listed)
			DaySpent(_) => Ok(Stopped(Strava.resume_for!(path, FromDrain(DailyCapReached), True, Db.now_secs!({}))?))
			Refused(r) => Ok(Stopped(Strava.resume_for!(path, r.stop, True, Db.now_secs!({}))?))
		}
	}

	# the first sync: to its end for a human, one read window for `--json`
	sync_step! : Str, Bool => Try(Strava.SyncResult, _)
	sync_step! = |path, waits| {
		token = Strava.get_valid_token!(path)?
		# the activities step listed them, so the sync step only fetches: one list
		# a setup. It is a sync like any other, so it runs only as the one sync
		# on this database (Strava.one_sync!)
		Strava.one_sync!(path, |claim| Strava.sync_run!(path, token, claim, { all: False, relist: False }, settle!, waits))
	}

	# ── the human walk ─────────────────────────────────────────────────
	# One prompt reader: stdin is read here and nowhere else in this module.
	# Input that has ended (or a stream that was never opened) is NoTerminal:
	# nobody is there to answer, so the walk stops with a way to run it.
	ask! : Str => Try(Str, _)
	ask! = |prompt| {
		Output.human_write!(prompt)?
		match Stdin.line!() {
			Ok(line) => Ok(Str.trim(line))
			Err(EndOfInput) => Err(NoTerminal)
			Err(StdinErr(_)) => Err(NoTerminal)
			Err(other) => Err(other)
		}
	}

	no_terminal_msg : Str
	no_terminal_msg = "`stride setup` asks its questions in a terminal, and there is none here to answer them. Run it in a terminal window, or answer one step at a time with `stride setup --json` and `stride setup key=value`, the way an agent drives it."

	# a secret read with terminal echo off, restored afterwards; with no
	# terminal to switch, it is read as typed
	ask_secret! : Str => Try(Str, _)
	ask_secret! = |prompt| {
		_ = Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", "stty -echo < /dev/tty", "sh"], OsStr.from_str)).capture!()
		got = ask!(prompt)
		_ = Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", "stty echo < /dev/tty", "sh"], OsStr.from_str)).capture!()
		Output.human_line!("")?
		got
	}

	walk! : Str => Try({}, _)
	walk! = |path| {
		s = state!(path)?
		next = Config.setup_next(s)
		if next == "done" {
			Ok({})
		} else {
			step!(path, next)?
			after = state!(path)?
			# a step that the athlete left unsatisfied ends the walk rather than
			# asking again forever; a rerun resumes there
			if (Config.setup_next(after) == next) Ok({}) else walk!(path)
		}
	}

	step! : Str, Str => Try({}, _)
	step! = |path, next|
		if next == "strava_app" {
			guide = step_guide("strava_app", "", NoEstimate, [])
			Output.human_line!(guide.instruction)?
			id = ask!("Client ID: ")?
			secret = ask_secret!("Client Secret (not shown): ")?
			if id == "" or secret == "" {
				Output.human_line!("Both are needed; run `stride setup` again when you have them.")
			} else {
				set_cred!(path, "strava_client_id", id)?
				set_cred!(path, "strava_client_secret", secret)
			}
		} else if next == "authorize" and !(terminal!({})) {
			# checked before the browser opens and the listener waits for it:
			# with nobody at a terminal, no one clicks Authorize
			Err(NoTerminal)
		} else if next == "authorize" {
			id = Strava.client_cred!(path, "STRAVA_CLIENT_ID", "strava_client_id")?
			secret = Strava.client_cred!(path, "STRAVA_CLIENT_SECRET", "strava_client_secret")?
			code = if (Platform.headless!({})) "" else (listen_code!(id)) ?? ""
			got = if (code != "") code else paste_code!(id)?
			if got == "" {
				Output.human_line!("No code arrived; run `stride setup` again to retry.")
			} else {
				match Strava.exchange_code!(path, id, secret, got) {
					Ok(_) => Output.human_line!("Authorized.")
					Err(e) => {
						Output.human_line!("Strava refused the code. If the Client ID or Secret was mistyped, enter them again; Enter keeps them.")?
						new_id = ask!("Client ID: ")?
						new_secret = ask_secret!("Client Secret (not shown): ")?
						if new_id == "" and new_secret == "" {
							Err(e)
						} else {
							keep_or_set!(path, "strava_client_id", new_id)?
							keep_or_set!(path, "strava_client_secret", new_secret)?
							Output.human_line!("Saved; run `stride setup` again to authorize with them.")
						}
					}
				}
			}
		} else if next == "timezone" {
			found = Platform.system_zone!({})
			prompt = if (found == "") "Timezone (IANA name, e.g. America/Chicago): " else "Timezone [${found}]: "
			typed = ask!(prompt)?
			zone = if (typed == "") found else typed
			if Platform.zone_known!(zone) {
				Db.config_set!(path, "timezone", zone)?
				units_step!(path)?
				place_step!(path)
			} else {
				Output.human_line!("'${zone}' is not a zone this system knows; run `stride setup` again with a name like America/Chicago.")
			}
		} else if next == "activities" {
			Output.human_line!("Listing your activities, so the zones can be proposed from them.")?
			match list_step!(path, True)? {
				Listed => Ok({})
				Stopped(at) => Output.human_line!("The read limits stopped the activity list; run `stride setup` again after ${local!(path, at)} and it carries on.")
			}
		} else if next == "zones" {
			match Config.max_hr_estimate(session_maxima!(path)?) {
				Estimate(e) => {
					bounds = Config.zone_bounds(Max(e.max))
					Output.human_line!("Your activities put your maximum heart rate at ${e.max.to_str()} bpm: ${Config.estimate_basis(e)}. That gives a threshold heart rate of ${(Config.threshold_from_max(e.max)).to_str()} bpm and zone upper bounds (z1..z4) of ${Str.join_with(List.map(bounds, b_str), " / ")} bpm.")?
					answer = ask!("Use these zones? [Y/n], or type your threshold HR, or max <bpm>: ")?
					match Config.zone_answer(answer) {
						Accept => {
							store_zones!(path, bounds)?
							Output.human_line!("Zones saved. Adjust any with `stride config set hr_z<N>_max <bpm>`.")
						}
						Threshold(b) => keep_zones!(path, Config.zone_bounds(Threshold(b)))
						Max(b) => keep_zones!(path, Config.zone_bounds(Max(b)))
						Decline => ask_zones!(path)
						Unreadable => Output.human_line!("A heart rate is a whole number of beats per minute between 35 and 220; run `stride setup` again.")
					}
				}
				NoEstimate => ask_zones!(path)
			}
		} else if next == "efforts" {
			Output.human_line!("One recent best effort per sport lets stride score your history from today, until your first hard session or a test replaces it. Enter skips a sport, and stride will not ask again.")?
			List.map_try!(efforts_owed!(path)?, |sport| ask_effort!(path, sport)).map_ok(|_| {})
		} else if next == "sync" {
			Output.human_line!("First sync. Ctrl-C stops it, and `stride setup` carries on from there.")?
			r = sync_step!(path, True)?
			Output.human_line!(RenderSync.sync_screen(r.payload, r.stop, Strava.sync_note!(path, r)))?
			if r.resume_epoch == 0 {
				ReportHealth.doctor!({})
			} else {
				Output.human_line!("Run `stride setup` again after ${local!(path, r.resume_epoch)} and it carries on.")
			}
		} else {
			Ok({})
		}

	# what the efforts step asks for each sport, in plain words
	effort_prompt : Str -> Str
	effort_prompt = |sport|
		if (sport == "run") "Running: a recent run without walking breaks, as hard as you could keep up, as distance and time (e.g. 5k 32:00), or Enter to skip: "
		else if (sport == "ride") "Cycling: your best recent 20-minute (or 60-minute) average power from a power meter, e.g. 20m 210W, or Enter to skip (also if you ride without one): "
		else if (sport == "row") "Rowing (erg): a recent hard piece of 20 minutes or more, as distance and time (e.g. 5000m 21:40) or average watts (e.g. 20m 180W), or Enter to skip: "
		else "Swimming: your recent all-out 400 and 200 front crawl times, e.g. 400m 8:10 200m 3:50 (or 400yd ... 200yd ...), or Enter to skip: "

	# Asks one sport's effort until it is kept or skipped: Enter keeps the
	# sport as declined, and an answer its relation refuses says why and asks
	# again.
	ask_effort! : Str, Str => Try({}, _)
	ask_effort! = |path, sport| {
		typed = ask!(effort_prompt(sport))?
		match ThresholdTest.keep!(path, sport, if (typed == "") "none" else typed, "", Bool.False)? {
			Kept(k) => if (k.words.relation == Told.declined) Ok({}) else Output.human_line!(List.first(Str.split_on(ThresholdTest.report_screen(k.words, k.value), "\n")).ok_or(""))
			Refused(_, message) => {
				Output.human_line!(message)?
				ask_effort!(path, sport)
			}
		}
	}

	# The unit system, asked once the timezone is set and only while no `units`
	# row reads as metric or imperial. When the stored lifting weights decide
	# (core Units.resolve), their unit is offered and Enter stores it as the
	# setting. When they decide nothing, as on a first run before any set is
	# stored, Enter stores nothing, so the screens keep following the weights as
	# they are logged, metric until they decide. Only metric or imperial,
	# in any case, is stored.
	units_step! : Str => Try({}, _)
	units_step! = |path| {
		r = Db.units_resolved!(path)?
		later = "`stride config set units` sets them any time."
		match r.source {
			Config => Ok({})
			InferredFromWeights => {
				offered = Units.name(r.units)
				typed = ask!("Units for distances, paces, weights and weather, metric or imperial [${offered}, from your logged lifting weights]: ")?
				chosen = if (typed == "") offered else typed
				match Units.parse(chosen) {
					Known(u) => {
						Db.config_set!(path, "units", Units.name(u))?
						Output.human_line!("Units: ${Units.name(u)}. ${later}")
					}
					Unread => Output.human_line!("'${typed}' is neither metric nor imperial; screens read in ${offered}, from your logged lifting weights. ${later}")
				}
			}
			Default(_) => {
				typed = ask!("Units for distances, paces, weights and weather, metric or imperial (Enter follows your logged lifting weights, metric until they show which): ")?
				if typed == "" {
					Output.human_line!("Units: following your logged lifting weights, metric until they show which. ${later}")
				} else {
					match Units.parse(typed) {
						Known(u) => {
							Db.config_set!(path, "units", Units.name(u))?
							Output.human_line!("Units: ${Units.name(u)}. ${later}")
						}
						Unread => Output.human_line!("'${typed}' is neither metric nor imperial; screens follow your logged lifting weights, metric until they show which. ${later}")
					}
				}
			}
		}
	}

	# The weather place, offered once the timezone is set: a town name looked
	# up through Open-Meteo's geocoding, the first match stored. Enter skips it,
	# and a failed search or no match leaves it for `stride weather place`.
	place_step! : Str => Try({}, _)
	place_step! = |path| {
		place = OpenMeteo.place!(path)?
		if place.known {
			Ok({})
		} else {
			typed = ask!("Weather place for the forecast beside your plan (a town name; Enter skips): ")?
			later = "`stride weather place <name>` sets one any time."
			if typed == "" {
				Output.human_line!("No weather place set; ${later}")
			} else {
				match OpenMeteo.set_place!(path, typed, 1)? {
					Stored(p) => Output.human_line!("Weather place: ${p.place} (${RenderWeather.coord(p.lat)}, ${RenderWeather.coord(p.lon)}).")
					Unreachable(why) => Output.human_line!("The place search failed (${why}); ${later}")
					_ => Output.human_line!("No place matches '${typed}'; ${later}")
				}
			}
		}
	}

	# an epoch second on the athlete's clock
	local! : Str, I64 => Str
	local! = |path, at| Render.local_time(at, Db.time_mode_offset(Db.resolve_time_mode!(path)), Db.now_secs!({}))

	keep_zones! : Str, List(I64) => Try({}, _)
	keep_zones! = |path, bounds| {
		store_zones!(path, bounds)?
		Output.human_line!("Zone upper bounds (z1..z4): ${Str.join_with(List.map(bounds, b_str), " / ")} bpm; zone 5 is above the last. Adjust any with `stride config set hr_z<N>_max <bpm>`.")
	}

	# the zones from a number the athlete types, as setup asks without data
	ask_zones! : Str => Try({}, _)
	ask_zones! = |path| {
		thr = ask!("Threshold heart rate (average of an all-out 30-60 min effort), or Enter to give max HR instead: ")?
		typed = if (thr == "") ask!("Maximum heart rate: ")? else thr
		match I64.from_str(typed) {
			Ok(bpm) if Config.plausible_hr(bpm) => keep_zones!(path, Config.zone_bounds(if (thr == "") Max(bpm) else Threshold(bpm)))
			_ => Output.human_line!("A heart rate is a whole number of beats per minute between 35 and 220; run `stride setup` again.")
		}
	}

	paste_code! : Str => Try(Str, _)
	paste_code! = |client_id| {
		url = Strava.authorize_url(client_id, "http://localhost")
		Output.human_line!("Open this address and click Authorize:")?
		Output.human_line!("   ${url}")?
		Strava.open_browser!(url)
		Output.human_line!("The browser lands on a localhost page that fails to load. Copy that whole address and paste it here.")?
		raw = ask!("address: ")?
		Ok((Config.oauth_code(raw)) ?? "")
	}

	# Receive the code on a loopback port: Strava redirects the browser to
	# http://127.0.0.1:<port>/, which the API app's `localhost` callback domain
	# covers. Waits five minutes for the redirect; any failure to listen or to
	# hear one answers Err, and the caller falls back to the paste.
	listen_code! : Str => Try(Str, _)
	listen_code! = |client_id| {
		state = Platform.random_hex!({})?
		listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5))?
		port = listener.local_port!()?
		url = Strava.authorize_url_state(client_id, "http://127.0.0.1:${port.to_str()}/", state)
		Output.human_line!("Click Authorize in the browser tab that just opened (address below if it did not):")?
		Output.human_line!("   ${url}")?
		Strava.open_browser!(url)
		accept_code!(listener, state, 6)
	}

	# stdin is a terminal, asked of `test -t 0` in a child that inherits it.
	# With no `sh` to ask, as on Windows, the walk carries on, and a prompt
	# that meets the end of input stops it the same way
	terminal! : {} => Bool
	terminal! = |{}|
		match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", "test -t 0"], OsStr.from_str)).capture!() {
			Ok(_) => Bool.True
			Err(BadExitStatus(_)) => Bool.False
			Err(_) => Bool.True
		}

	# a browser can open a connection it never writes to, so a silent one is
	# dropped and the next accepted, a few times over
	accept_code! : Tcp.Listener, Str, U64 => Try(Str, _)
	accept_code! = |listener, state, tries|
		if tries == 0 {
			Err(NoCallback)
		} else {
			conn = listener.accept!({ accept_timeout: After(Duration.minutes(5)), io_timeout: Duration.seconds(10) })?
			match conn.read_line!() {
				Ok(line) => {
					target = (List.get(Str.split_on(line, " "), 1)) ?? ""
					state_ok = Config.oauth_param(target, "state") == Ok(state)
					match (if (state_ok) Config.oauth_code(target) else Err(NoCode)) {
						Ok(code) => {
							_ = conn.write_utf8!("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<html><body style=\"font-family:sans-serif\"><h2>Stride is authorized.</h2><p>You can close this tab and return to the terminal.</p></body></html>")
							Ok(code)
						}
						Err(_) => {
							_ = conn.write_utf8!("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<html><body style=\"font-family:sans-serif\"><h2>No authorization code arrived.</h2><p>Return to the terminal.</p></body></html>")
							if (Str.starts_with(target, "/favicon") or !(state_ok)) accept_code!(listener, state, tries - 1) else Err(NoCallback)
						}
					}
				}
				Err(_) => accept_code!(listener, state, tries - 1)
			}
		}
}
