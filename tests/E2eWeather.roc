# The weather driver: the forecast fetch, the place search and their failure
# shapes, against mocked Open-Meteo instances, one per answer shape.

import pf.Stdout
import E2eKit exposing [check!, env_or!, from_harness!, need, reset_sqlite_errors!, sh!, sql!, sqlite_errors!]
import E2eSync exposing [mock_up!, sync_stride!, wait_ready!]

E2eWeather :: [].{
	# ── weather (ADR 0023) ─────────────────────────────────────────────────
	# The forecast fetch, the place search and every failure shape, against the
	# mocked Open-Meteo instances `just e2e-sync` starts: STRIDE_WEATHER_BASE is the
	# good one (which also serves Strava's endpoints, so sync and setup run against
	# it), and E2E_WX_*_BASE name the instance per failure shape and a loopback
	# port nothing listens on. No request leaves loopback.
	run_weather! : () => Try({}, _)
	run_weather! = || {
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_WEATHER_BASE")?
		b400 = from_harness!("E2E_WX_400_BASE")?
		b500 = from_harness!("E2E_WX_500_BASE")?
		bbad = from_harness!("E2E_WX_BAD_BASE")?
		bslow = from_harness!("E2E_WX_SLOW_BASE")?
		dead = env_or!("E2E_WX_DEAD_BASE", "http://127.0.0.1:9")
		wx_port = from_harness!("E2E_WX_PORT")?
		reqlog = ".e2e-wx-requests.${wx_port}"
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"
		_ = wait_ready!(base, 50)
		check!("weather mock came up on ${base}", mock_up!(base))?
		_ = sh!("rm -f '${reqlog}'")
		requests! = |{}| Str.trim(sh!("if [ -f '${reqlog}' ]; then wc -l < '${reqlog}' | tr -d ' '; else echo 0; fi"))
		last_request! = |{}| Str.trim(sh!("tail -1 '${reqlog}' 2>/dev/null"))
		_ = sync_stride!(bin, home, base, ["init"])
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('timezone','America/Chicago');")
		out = "${home}/wx.out"
		err = "${home}/wx.err"
		# one invocation against a weather base: its exit status, with stdout and
		# stderr kept for the checks after it
		wx! = |b, args| Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' STRIDE_WEATHER_BASE='${b}' '${bin}' ${args} >'${out}' 2>'${err}'; echo $?"))
		wq! = |filter| Str.trim(sh!("jq -r '${filter}' '${out}' 2>&1"))
		human! = |b, args| sh!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' STRIDE_WEATHER_BASE='${b}' '${bin}' ${args} 2>&1")
		conforms! = |schema| Str.trim(sh!("jq '.data' '${out}' 2>&1 | jq -r --slurpfile schema schemas/v4/${schema}.json -f tools/validate.jq 2>&1")) == ""
		# moves the stored forecast's fetch time `secs` into the past
		age! = |secs| sql!(db, "UPDATE weather_fetch SET fetched_at = CAST(strftime('%s','now') AS INTEGER) - ${secs};")

		# ── no place: nothing is fetched and every day says why ──
		check!("weather with no place set answers and exits 0", wx!(base, "weather") == "0")?
		check!("...fetching nothing, and saying so", wq!("[.data.fetched, .data.fetch_reason_code, .data.place_known] | @tsv") == "false\tno_place\tfalse" and requests!({}) == "0")?
		check!("...with today's row absent for want of a place", wq!("[(.data.days | length), .data.days[0].forecast_known, .data.days[0].absent_reason_code] | @tsv") == "1\tfalse\tno_place")?
		check!("...recording no attempt", Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_fetch;")) == "0")?
		check!("the no-place payload conforms to its schema", conforms!("weather"))?

		# ── the place, by name ──
		check!("a stray word after weather is a usage error naming the command it meant", wx!(base, "weather Chicago") == "1" and wq!(".error.code") == "usage" and wq!(".error.message") == "did you mean `stride weather place Chicago`?" and requests!({}) == "0")?
		check!("a name that matches nothing is refused and exits 1", wx!(base, "weather place Nowhere") == "1" and wq!(".error.code") == "no_place_match")?
		check!("...storing nothing", Str.trim(sql!(db, "SELECT COUNT(*) FROM config WHERE key LIKE 'weather_%';")) == "0")?
		check!("a pick past the matches is refused", wx!(base, "weather place Chicago --pick 3") == "1" and wq!(".error.code") == "bad_pick" and Str.contains(wq!(".error.message"), "from 1 to 2"))?
		check!("a place search Open-Meteo refuses is an error naming the reason", wx!(b400, "weather place Chicago") == "1" and wq!(".error.code") == "weather_unreachable" and Str.contains(wq!(".error.message"), "HTTP 400"))?
		check!("the first match is stored, rounded to two decimals", wx!(base, "weather place Chicago") == "0" and Str.trim(sql!(db, "SELECT group_concat(value, '|') FROM (SELECT value FROM config WHERE key IN ('weather_lat','weather_lon','weather_place') ORDER BY key);")) == "41.85|-87.65|Chicago, Illinois, United States")?
		check!("...the payload listing every match and the one picked", wq!("[(.data.matches | length), .data.picked, .data.place, .data.lat, .data.lon, (.data | has(\"attribution\"))] | @tsv") == "2\t1\tChicago, Illinois, United States\t41.85\t-87.65\tfalse")?
		check!("...asking the search API for at most five places", Str.contains(last_request!({}), "/v1/search?name=Chicago&count=5"))?
		check!("the weather place payload conforms to its schema", conforms!("weather_place"))?
		check!("--pick before the name stores that match", wx!(base, "weather place --pick 2 Chicago") == "0" and Str.trim(sql!(db, "SELECT value FROM config WHERE key = 'weather_place';")) == "Chicago Heights, Illinois, United States")?
		place_human = human!(base, "weather place Chicago")
		check!("the human answer marks the stored match and prints no credit line", !(Str.contains(place_human, "GeoNames")) and Str.contains(place_human, "1. Chicago, Illinois, United States  41.85, -87.65  (stored)"))?

		# ── coordinates set directly ──
		check!("a latitude outside -90..90 is refused", wx!(base, "config set weather_lat 91") == "1" and wq!(".error.code") == "bad_value")?
		check!("a longitude outside -180..180 is refused", wx!(base, "config set weather_lon -180.5") == "1" and wq!(".error.code") == "bad_value")?
		check!("a latitude is stored to two decimals, and the write echoes it", wx!(base, "config set weather_lat 41.8781") == "0" and wq!(".data.value") == "41.88")?
		check!("...a longitude the same", wx!(base, "config set weather_lon -87.6298") == "0" and wq!(".data.value") == "-87.63")?
		before_fetch = requests!({})

		# ── the fetch ──
		check!("weather with a place and nothing stored fetches", wx!(base, "weather") == "0" and wq!("[.data.fetched, .data.fetch_reason_code] | @tsv") == "true\tstale")?
		check!("...one request", Str.trim(sh!("echo $(( $(wc -l < '${reqlog}') - ${before_fetch} ))")) == "1")?
		req = last_request!({})
		check!("...for the stored coordinates, 16 days, SI units and the configured zone", Str.contains(req, "/v1/forecast?latitude=41.88&longitude=-87.63&") and Str.contains(req, "&forecast_days=16&temperature_unit=celsius&wind_speed_unit=ms&precipitation_unit=mm&timeformat=iso8601&timezone=America%2FChicago"))?
		check!("...naming the nine daily variables", Str.contains(req, "daily=temperature_2m_max,temperature_2m_min,apparent_temperature_max,apparent_temperature_min,precipitation_sum,precipitation_probability_max,wind_speed_10m_max,wind_gusts_10m_max,weather_code&"))?
		check!("...storing all sixteen days", Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_days;")) == "16")?
		check!("...a null in the answer stored as NULL, never 0", Str.trim(sql!(db, "SELECT COUNT(*) || '/' || COALESCE(MIN(CASE WHEN temp_max_c IS NULL THEN date END), '') FROM weather_days WHERE temp_max_c IS NULL;")) == "1/${Str.trim(sh!("TZ=America/Chicago date -v+2d +%F 2>/dev/null || TZ=America/Chicago date -d '+2 days' +%F"))}")?
		check!("...and published behind its flag", wq!("[.data.days[2].temp_known, .data.days[2].temp_max_c, .data.days[2].feels_known] | @tsv") == "false\t0\ttrue")?
		check!("...each day in plain words, SI", wq!("[.data.days[0].conditions, .data.days[1].conditions, .data.days[0].precip_mm, .data.days[0].rain_chance_pct, .data.days[0].wind_max_mps] | @tsv") == "slight rain\tthunderstorm\t6\t60\t6.9")?
		check!("...the payload naming the zone, where it came from, and a current forecast", wq!("[.data.timezone, .data.timezone_source, .data.matches_config, .data.stale, .data.fetched_known, (.data.last_error == \"\")] | @tsv") == "America/Chicago\tconfig\ttrue\tfalse\ttrue\ttrue")?
		check!("the fetched payload conforms to its schema", conforms!("weather"))?
		wx_human = human!(base, "weather")
		check!("the human table reads in the athlete's units with no credit line", Str.contains(wx_human, "thunderstorm") and Str.contains(wx_human, "high °C") and Str.contains(wx_human, "wind km/h") and !(Str.contains(wx_human, "Open-Meteo")))?
		_ = wx!(base, "config set units imperial")
		wx_imperial = human!(base, "weather")
		check!("...and in imperial under `units imperial`, while the JSON stays SI", Str.contains(wx_imperial, "high °F") and Str.contains(wx_imperial, "wind mph") and Str.contains(wx_imperial, "0.24 in") and wx!(base, "weather") == "0" and wq!(".data.days[0].precip_mm") == "6")?
		_ = wx!(base, "config set units metric")

		# ── the three-hour rule ──
		n0 = requests!({})
		check!("a second weather within three hours fetches nothing", wx!(base, "weather") == "0" and wq!("[.data.fetched, .data.fetch_reason_code] | @tsv") == "false\tfresh" and requests!({}) == n0)?
		_ = age!("10790")
		check!("...nor just under three hours old", wx!(base, "weather") == "0" and wq!(".data.fetch_reason_code") == "fresh" and requests!({}) == n0)?
		_ = age!("10810")
		check!("...and fetches once it is older", wx!(base, "weather") == "0" and wq!("[.data.fetched, .data.fetch_reason_code] | @tsv") == "true\tstale")?
		n1 = requests!({})
		check!("--refresh fetches regardless of age", wx!(base, "weather --refresh") == "0" and wq!("[.data.fetched, .data.fetch_reason_code] | @tsv") == "true\trefresh" and requests!({}) != n1)?

		# ── a deleted forecast costs one fetch ──
		_ = sql!(db, "DELETE FROM weather_days;")
		check!("a fresh forecast whose days were deleted is owed a fetch, and reads not_stored while it fails", wx!(dead, "weather") == "0" and wq!("[.data.fetch_reason_code, .data.fetched_known, .data.days[0].absent_reason_code] | @tsv") == "failed\ttrue\tnot_stored")?
		check!("...saying so on the human screen", Str.contains(human!(dead, "weather"), "no forecast stored for this day"))?
		check!("...and the next weather fetches it again, inside three hours", wx!(base, "weather") == "0" and wq!("[.data.fetched, .data.fetch_reason_code] | @tsv") == "true\tstale" and Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_days;")) == "16")?
		_ = sql!(db, "DELETE FROM weather_days WHERE date = (SELECT MAX(date) FROM weather_days);")
		check!("...as is one missing a single day", wx!(base, "weather") == "0" and wq!(".data.fetch_reason_code") == "stale" and Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_days;")) == "16")?

		# ── a forecast whose days start after stride's today ──
		_ = sql!(db, "UPDATE weather_days SET date = date(date, '+2 days', '+1000 years'); UPDATE weather_days SET date = date(date, '-1000 years');")
		check!("days before the stored forecast's first day read before_forecast, not beyond it", wx!(dead, "weather") == "0" and wq!("[.data.fetch_reason_code, .data.days[0].absent_reason_code, .data.days[1].absent_reason_code, .data.days[2].forecast_known] | @tsv") == "fresh\tbefore_forecast\tbefore_forecast\ttrue")?
		check!("...in words on the human screen, below the table", Str.contains(human!(dead, "weather"), ": before the forecast's first day\n"))?
		_ = wx!(base, "weather --refresh")

		# ── a refused seam sends nothing ──
		n_seam = requests!({})
		_ = age!("20000")
		check!("a STRIDE_WEATHER_BASE naming another host is refused, nothing sent", wx!("http://weather.invalid", "weather") == "0" and wq!(".data.fetch_reason_code") == "failed" and Str.contains(wq!(".data.last_error"), "STRIDE_WEATHER_BASE names a host other than Open-Meteo or loopback, so nothing was sent") and requests!({}) == n_seam)?
		check!("...and the place search refuses it the same way", wx!("http://weather.invalid", "weather place Chicago") == "1" and wq!(".error.code") == "weather_unreachable" and Str.contains(wq!(".error.message"), "nothing was sent"))?
		check!("a STRIDE_WEATHER_BASE naming loopback as [::1] is honoured, the fetch failing only for want of a listener", wx!("http://[::1]:9", "weather") == "0" and wq!(".data.fetch_reason_code") == "failed" and Str.contains(wq!(".data.last_error"), "could not reach Open-Meteo") and !(Str.contains(wq!(".data.last_error"), "nothing was sent")))?
		_ = wx!(base, "weather")

		# ── a failed fetch keeps the stored forecast ──
		fail! = |label, b, extra, want|
			{
				_ = age!("20000")
				kept_at = Str.trim(sql!(db, "SELECT fetched_at FROM weather_fetch;"))
				status = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_WEATHER_BASE='${b}' ${extra} '${bin}' weather >'${out}' 2>'${err}'; echo $?"))
				check!("a ${label} answers with the failure and exits 0", status == "0" and wq!("[.data.fetched, .data.fetch_reason_code] | @tsv") == "false\tfailed")?
				check!("...naming it (${wq!(".data.last_error")})", Str.contains(wq!(".data.last_error"), want))?
				check!("...keeping all sixteen stored days and their fetch time after a ${label}", Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_days;")) == "16" and Str.trim(sql!(db, "SELECT fetched_at FROM weather_fetch;")) == kept_at and wq!("[(.data.days | map(select(.forecast_known)) | length), .data.fetched_known] | @tsv") == "16\ttrue")?
				check!("...recording when it tried the ${label}", Str.trim(sql!(db, "SELECT attempted_at > fetched_at FROM weather_fetch;")) == "1")?
				check!("...and the payload after a ${label} conforms to its schema", conforms!("weather"))
			}
		fail!("400 with a reason", b400, "", "Open-Meteo refused the request (HTTP 400): Cannot initialize WeatherVariable")?
		fail!("server error", b500, "", "Open-Meteo answered HTTP 500")?
		fail!("body that is not JSON", bbad, "", "Open-Meteo's answer could not be read")?
		fail!("timeout", bslow, "STRIDE_WEATHER_TIMEOUT_MS=300", "Open-Meteo did not answer within 0.3 seconds")?
		fail!("port nothing listens on", dead, "", "could not reach Open-Meteo")?
		failed_human = human!(dead, "weather")
		check!("the human answer says no new forecast came, and shows the stored one", Str.contains(failed_human, "no new forecast: could not reach Open-Meteo") and Str.contains(failed_human, "forecast fetched") and Str.contains(failed_human, "thunderstorm"))?
		_ = age!("90000")
		check!("a forecast more than a day old is flagged stale", wx!(dead, "weather") == "0" and wq!(".data.stale") == "true" and Str.contains(human!(dead, "weather"), "more than a day old"))?

		# ── the stored forecast against the config ──
		_ = wx!(base, "config set weather_lat 40.71")
		check!("a changed place leaves the stored forecast for another place", wx!(dead, "weather") == "0" and wq!("[.data.matches_config, (.data.days | map(select(.forecast_known)) | length)] | @tsv") == "false\t16")?
		_ = wx!(base, "config set weather_lat 41.88")
		_ = wx!(base, "config set timezone Europe/Madrid")
		check!("...and so does a changed timezone", wx!(dead, "weather") == "0" and wq!(".data.matches_config") == "false")?
		_ = wx!(base, "config set timezone America/Chicago")
		check!("...which matches again when the config names it again", wx!(dead, "weather") == "0" and wq!(".data.matches_config") == "true")?
		_ = wx!(base, "config unset timezone")
		check!("with no timezone configured the request names `auto`", wx!(base, "weather --refresh") == "0" and Str.contains(last_request!({}), "&timezone=auto") and wq!("[.data.timezone_source, .data.timezone] | @tsv") == "location\tAmerica/Chicago")?
		_ = wx!(base, "config set timezone America/Chicago")
		_ = wx!(base, "weather --refresh")

		# ── plan carries the block: the forecast's days, then each open session past them ──
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175'); INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (8801,'wx ride','Ride','${Str.trim(sh!("TZ=America/Chicago date -v-1d +%F 2>/dev/null || TZ=America/Chicago date -d '1 day ago' +%F"))}T10:00:00Z',3600,30000,140);")
		_ = wx!(base, "analyze")
		far = Str.trim(sh!("TZ=America/Chicago date -v+20d +%F 2>/dev/null || TZ=America/Chicago date -d '+20 days' +%F"))
		soon = Str.trim(sh!("TZ=America/Chicago date -v+1d +%F 2>/dev/null || TZ=America/Chicago date -d '+1 day' +%F"))
		_ = wx!(base, "plan add ${far} endurance 'long ride' 'base'")
		_ = wx!(base, "plan add ${soon} endurance 'long ride' 'base'")
		n2 = requests!({})
		check!("plan carries the weather block and fetches nothing", wx!(dead, "plan") == "0" and wq!(".data.weather.place_known") == "true" and requests!({}) == n2)?
		check!("...its days running through the forecast's last day, then the open session past it", wq!("[(.data.weather.days | length), .data.weather.days[-1].date, .data.weather.days[-1].absent_reason_code, .data.weather.days[15].forecast_known] | @tsv") == "17\t${far}\tbeyond_horizon\ttrue")?
		check!("the plan payload with weather conforms to its schema", conforms!("plan"))?
		plan_human = human!(dead, "plan")
		check!("the human plan reads the planned day's weather in words, with no credit line", Str.contains(plan_human, "${soon} endurance: Thunderstorm, high ") and Str.contains(plan_human, "low -1°, feels like 9°") and !(Str.contains(plan_human, "Open-Meteo")))?
		# a session years out adds its own row, not a row for every day up to it
		_ = wx!(base, "plan add 2091-03-05 endurance 'far ride' 'base'")
		check!("a session years out adds one row to plan's weather, not one per day up to it", wx!(dead, "plan") == "0" and wq!("[(.data.weather.days | length), .data.weather.days[-2].date, .data.weather.days[-1].date, .data.weather.days[-1].absent_reason_code] | @tsv") == "18\t${far}\t2091-03-05\tbeyond_horizon")?
		check!("...while every day the forecast reaches still carries it", wq!("[.data.weather.days[0:16][] | select(.forecast_known)] | length") == "16" and Str.contains(human!(dead, "plan"), "${soon} endurance: Thunderstorm, high "))?
		check!("...in a plan payload that conforms to its schema", conforms!("plan"))?
		check!("...and the weather command answers with the same rows", wx!(dead, "weather") == "0" and wq!("[(.data.days | length), .data.days[-1].date, .data.days[-1].absent_reason_code] | @tsv") == "18\t2091-03-05\tbeyond_horizon")?
		_ = sql!(db, "DELETE FROM planned_sessions WHERE target_date = '2091-03-05';")

		# ── units unset: one rule for every screen, the stored lifting weights deciding ──
		_ = wx!(base, "config unset units")
		check!("doctor with units unset and no weight stored reads metric, by default, for want of any weight", wx!(dead, "doctor") == "0" and wq!("[.data.units, .data.units_source, .data.units_default_reason_code, .data.units_unread_config] | @tsv") == "metric\tdefault\tno_weights")?
		check!("...and says so to a human", Str.contains(human!(dead, "doctor"), "  units: metric, the default: no units set, and no lifting weights logged to infer from"))?
		# 135 lb on the bar, then 30 lb dumbbells and a 20 lb curl, stored as their exact kilograms
		lift_day = Str.trim(sh!("TZ=America/Chicago date -v-2d +%F 2>/dev/null || TZ=America/Chicago date -d '2 days ago' +%F"))
		_ = sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8802,'wx lift','WeightTraining','${lift_day}T07:00:00Z',3600,0); INSERT INTO strength_sets (activity_id,ordinal,exercise,sets,reps,weight_kg,source) VALUES (8802,1,'Bench Press',3,8,61.23496995,'e2e');")
		check!("one pound weight decides nothing: doctor stays on the default and says why", wx!(dead, "doctor") == "0" and wq!("[.data.units, .data.units_source, .data.units_default_reason_code] | @tsv") == "metric\tdefault\tundecided")?
		check!("...in words, to a human", Str.contains(human!(dead, "doctor"), "  units: metric, the default: no units set, and the logged lifting weights are too few or too mixed"))?
		check!("...and the weather screen stays metric", Str.contains(human!(dead, "weather"), "high °C"))?
		_ = sql!(db, "INSERT INTO strength_sets (activity_id,ordinal,exercise,sets,reps,weight_kg,source) VALUES (8802,2,'Dumbbell Row',3,10,13.6077711,'e2e'),(8802,3,'Curl',3,10,9.0718474,'e2e');")
		check!("with three pound weights stored, doctor reads imperial, inferred from them", wx!(dead, "doctor") == "0" and wq!("[.data.units, .data.units_source, .data.units_default_reason_code] | @tsv") == "imperial\tinferred_from_weights")?
		check!("...in an imperial doctor payload that conforms to its schema", conforms!("doctor"))?
		check!("...and names the source to a human", Str.contains(human!(dead, "doctor"), "  units: imperial, inferred from the logged lifting weights"))?
		wx_inferred = human!(dead, "weather")
		check!("the weather screen reads in those units with none configured", Str.contains(wx_inferred, "high °F") and Str.contains(wx_inferred, "wind mph") and !(Str.contains(wx_inferred, "°C")))?
		check!("...while its JSON stays SI", wx!(dead, "weather") == "0" and wq!(".data.days[0].precip_mm") == "6")?
		plan_inferred = human!(dead, "plan")
		check!("...and so does the plan's weather", Str.contains(plan_inferred, "low 30°, feels like 48°"))?
		summary_inferred = human!(dead, "summary")
		check!("...and the summary's distances", Str.contains(summary_inferred, " mi ") and !(Str.contains(summary_inferred, " km ")))?
		# the window resolves through the same rule over the same rows: its query,
		# read out of its source, is the engine's, and on this database it carries
		# the three pound weights and no config
		units_q! = |src| Str.trim(sh!("grep -oE 'SELECT CAST\\(COALESCE\\(config[^\"]*FROM units_evidence' ${src} | sort -u"))
		window_q = units_q!("src/viz/DbKit.roc")
		window_rows = Str.trim(sql!(db, "${window_q};"))
		check!("the window reads the units through the engine's own query on the shared view (${window_rows})", window_q != "" and window_q == units_q!("src/cli/Db.roc") and window_rows == "|61.23496995\n|13.6077711\n|9.0718474")?
		# a stored value that reads as neither system, written past the CLI's gate
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('units','imperal');")
		check!("a stored units value that reads as neither is named and read as unset", wx!(dead, "doctor") == "0" and wq!("[.data.units, .data.units_source, .data.units_unread_config] | @tsv") == "imperial\tinferred_from_weights\timperal")?
		check!("...and doctor says so to a human", Str.contains(human!(dead, "doctor"), "the stored units value 'imperal' is neither metric nor imperial, so it is read as unset"))?
		check!("config set takes a system in any case and stores its canonical spelling", wx!(base, "config set units ' Imperial '") == "0" and wq!(".data.value") == "imperial" and Str.trim(sql!(db, "SELECT value FROM config WHERE key = 'units';")) == "imperial")?
		check!("...and refuses anything else, keeping the row", wx!(base, "config set units us") == "1" and wq!(".error.code") == "bad_value" and Str.trim(sql!(db, "SELECT value FROM config WHERE key = 'units';")) == "imperial")?
		_ = wx!(base, "config set units metric")
		check!("a configured units wins over the weights", wx!(dead, "doctor") == "0" and wq!("[.data.units, .data.units_source] | @tsv") == "metric\tconfig" and Str.contains(human!(dead, "weather"), "high °C"))?
		_ = sql!(db, "DELETE FROM strength_sets WHERE activity_id = 8802; DELETE FROM activities WHERE id = 8802;")
		_ = age!("20000")
		_ = wx!(dead, "weather")
		check!("a failed fetch is named on the human plan too", Str.contains(human!(dead, "plan"), "the last fetch failed: could not reach Open-Meteo"))?
		_ = wx!(base, "weather")

		# ── sync runs the step after its Strava work ──
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999');")
		_ = age!("20000")
		check!("sync fetches a stale forecast after its Strava work", wx!(base, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code, .data.weather.days, .data.synced] | @tsv") == "true\ttrue\tstale\t16\t2")?
		check!("...narrating it as one step line", Str.contains(Str.trim(sh!("cat '${err}'")), "16 days for Chicago, Illinois, United States"))?
		check!("the sync payload with weather conforms to its schema", conforms!("sync"))?
		check!("a sync within three hours leaves the forecast alone", wx!(base, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.reason_code] | @tsv") == "false\tfresh")?
		_ = age!("20000")
		check!("a sync whose fetch fails exits as its Strava work decides", wx!(dead, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code, .data.synced] | @tsv") == "true\tfalse\tfailed\t2")?
		check!("...and narrates the forecast it kept", Str.contains(Str.trim(sh!("cat '${err}'")), "kept the stored forecast: could not reach Open-Meteo") and Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_days;")) == "16")?
		_ = wx!(base, "config unset weather_lon")
		check!("a sync with no place makes no request", wx!(base, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.reason_code] | @tsv") == "false\tno_place")?
		_ = wx!(base, "config set weather_lon -87.63")
		# a fault in the weather tables is the step's, never sync's exit
		_ = sql!(db, "DROP VIEW weather_forecast; CREATE VIEW weather_forecast AS SELECT 1 AS nope;")
		check!("a sync whose weather tables fail exits as its Strava work decides", wx!(base, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code, .data.synced] | @tsv") == "false\tfalse\terror\t2")?
		check!("...naming the fault in the payload and the step line", Str.contains(wq!(".data.weather.error"), "the weather step could not run: the database refused it") and Str.contains(Str.trim(sh!("cat '${err}'")), "the weather step could not run"))?
		check!("...in a sync payload that conforms to its schema", conforms!("sync"))?
		_ = sql!(db, "PRAGMA user_version = 53;")
		_ = wx!(base, "config get timezone")
		check!("...and a migration puts the view back", Str.trim(sql!(db, "SELECT COUNT(*) FROM weather_forecast WHERE date IS NOT NULL;")) == "16")?
		# a fault storing an answer that came is the step's too, and says the request was sent
		_ = age!("20000")
		n_store = requests!({})
		_ = sql!(db, "CREATE TRIGGER wx_refuse BEFORE DELETE ON weather_days BEGIN SELECT RAISE(ABORT, 'refused by the test'); END;")
		check!("a sync whose forecast cannot be stored reports the request it sent", wx!(base, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code, .data.synced] | @tsv") == "true\tfalse\terror\t2" and requests!({}) != n_store and Str.contains(last_request!({}), "/v1/forecast?"))?
		check!("...naming the fault as one after the answer arrived, in a payload that conforms", Str.contains(wq!(".data.weather.error"), "the forecast arrived but could not be stored: the database refused it") and conforms!("sync"))?
		_ = sql!(db, "DROP TRIGGER wx_refuse;")
		# attempted is whether the request was sent: a refused seam sends nothing
		_ = age!("20000")
		check!("a sync whose seam is refused reports no request sent", wx!("http://weather.invalid", "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code] | @tsv") == "false\tfalse\tfailed")?
		# a fault recording a failed fetch says so, attempted as the fetch was sent
		_ = sql!(db, "CREATE TRIGGER wx_refuse_u BEFORE UPDATE ON weather_fetch BEGIN SELECT RAISE(ABORT, 'refused by the test'); END; CREATE TRIGGER wx_refuse_i BEFORE INSERT ON weather_fetch BEGIN SELECT RAISE(ABORT, 'refused by the test'); END;")
		check!("a refused seam whose failure cannot be recorded reports no request sent", wx!("http://weather.invalid", "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code] | @tsv") == "false\tfalse\terror" and Str.contains(wq!(".data.weather.error"), "the fetch failed (STRIDE_WEATHER_BASE names a host other than Open-Meteo") and Str.contains(wq!(".data.weather.error"), "the failure could not be recorded: the database refused it") and !(Str.contains(wq!(".data.weather.error"), "arrived")))?
		check!("a fetch to a dead port whose failure cannot be recorded reports the request it sent", wx!(dead, "sync") == "0" and wq!("[.data.weather.attempted, .data.weather.ok, .data.weather.reason_code] | @tsv") == "true\tfalse\terror" and Str.contains(wq!(".data.weather.error"), "the fetch failed (could not reach Open-Meteo") and Str.contains(wq!(".data.weather.error"), "the failure could not be recorded") and !(Str.contains(wq!(".data.weather.error"), "arrived")) and conforms!("sync"))?
		_ = sql!(db, "DROP TRIGGER wx_refuse_u; DROP TRIGGER wx_refuse_i;")

		# ── doctor ──
		check!("doctor reports the place and the stored days", wx!(dead, "doctor") == "0" and wq!("[.data.weather.place_known, .data.weather.days_stored, .data.weather.fetched_known, .data.weather.timezone_source] | @tsv") == "true\t16\ttrue\tconfig")?
		check!("...in a doctor payload with the weather that conforms to its schema", conforms!("doctor"))?
		check!("...and in one line for a human", Str.contains(human!(dead, "doctor"), "  weather: Chicago, Illinois, United States, 16 days stored, fetched"))?

		# ── setup asks for units after the timezone, then offers the place ──
		creds = "('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('hr_z1_max','134'),('hr_z2_max','141'),('hr_z3_max','149'),('hr_z4_max','156')"
		# every sport's told effort declined, so the walk asks for none (ADR 0032)
		told_none = "INSERT INTO told_efforts (sport, relation, told_on) VALUES ('run','declined','2026-01-01'),('ride','declined','2026-01-01'),('row','declined','2026-01-01'),('swim','declined','2026-01-01');"
		shome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		sdb = "${shome}/.stride/db.sqlite"
		_ = sync_stride!(bin, shome, base, ["init"])
		_ = sql!(sdb, "INSERT OR REPLACE INTO config (key,value) VALUES ${creds}; ${told_none}")
		# a lifter who logs in pounds: 135, 30 and 20 lb, stored as their exact kilograms
		_ = sql!(sdb, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8803,'setup lift','WeightTraining','2026-01-05T07:00:00Z',3600,0); INSERT INTO strength_sets (activity_id,ordinal,exercise,sets,reps,weight_kg,source) VALUES (8803,1,'Bench Press',3,8,61.23496995,'e2e'),(8803,2,'Dumbbell Row',3,10,13.6077711,'e2e'),(8803,3,'Curl',3,10,9.0718474,'e2e');")
		walked = sh!("printf 'America/Chicago\\n\\nChicago\\n' | HOME='${shome}' STRIDE_API_BASE='${base}' STRIDE_WEATHER_BASE='${base}' STRIDE_FORMAT=human '${bin}' setup 2>/dev/null")
		check!("human setup asks for units after the timezone, offering what the pound weights infer", Str.contains(walked, "metric or imperial [imperial, from your logged lifting weights]: "))?
		check!("...and Enter stores the offered value as the setting", Str.contains(walked, "Units: imperial.") and Str.trim(sql!(sdb, "SELECT value FROM config WHERE key = 'units';")) == "imperial")?
		check!("...then asks for the weather place and stores the first match", Str.contains(walked, "Weather place: Chicago, Illinois, United States (41.85, -87.65).") and Str.trim(sql!(sdb, "SELECT value FROM config WHERE key = 'weather_place';")) == "Chicago, Illinois, United States")?
		_ = sh!("rm -rf '${shome}'")
		# a first run, before any set is stored: Enter must not pin metric for good
		shome3 = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = sync_stride!(bin, shome3, base, ["init"])
		_ = sql!("${shome3}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ${creds}; ${told_none}")
		first = sh!("printf 'America/Chicago\\n\\n\\n' | HOME='${shome3}' STRIDE_API_BASE='${base}' STRIDE_WEATHER_BASE='${base}' STRIDE_FORMAT=human '${bin}' setup 2>/dev/null")
		check!("on a first run with no set stored, Enter at the units stores nothing and says the weights will decide", Str.contains(first, "Enter follows your logged lifting weights, metric until they show which") and Str.contains(first, "Units: following your logged lifting weights") and Str.trim(sql!("${shome3}/.stride/db.sqlite", "SELECT COUNT(*) FROM config WHERE key = 'units';")) == "0")?
		check!("...so doctor reads the default, for want of any weight", Str.trim(sh!("HOME='${shome3}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '[.data.units, .data.units_source, .data.units_default_reason_code] | @tsv'")) == "metric\tdefault\tno_weights")?
		_ = sh!("rm -rf '${shome3}'")
		shome2 = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = sync_stride!(bin, shome2, base, ["init"])
		_ = sql!("${shome2}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ${creds}; ${told_none}")
		skipped = sh!("printf 'America/Chicago\\nImperial\\n\\n' | HOME='${shome2}' STRIDE_API_BASE='${base}' STRIDE_WEATHER_BASE='${base}' STRIDE_FORMAT=human '${bin}' setup 2>/dev/null")
		check!("a system typed in any case at the units step is stored in its canonical spelling", Str.contains(skipped, "Units: imperial.") and Str.trim(sql!("${shome2}/.stride/db.sqlite", "SELECT value FROM config WHERE key = 'units';")) == "imperial")?
		check!("...and Enter at the place skips it, the walk carrying on", Str.contains(skipped, "No weather place set; `stride weather place <name>` sets one any time.") and Str.trim(sql!("${shome2}/.stride/db.sqlite", "SELECT COUNT(*) FROM config WHERE key LIKE 'weather_%';")) == "0" and Str.contains(skipped, "everything analyzed"))?
		_ = sh!("rm -rf '${shome2}'")

		_ = sh!("rm -rf '${home}'")
		_ = sh!("rm -f '${reqlog}'")
		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		reset_sqlite_errors!({})
		Stdout.line!("WEATHER E2E CHECKS PASS")
	}
}
