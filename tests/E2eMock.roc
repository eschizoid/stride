# The mock role (E2E_MODE=mock): the Strava and Open-Meteo answers the drivers
# read, shaped by the E2E_* flags a mock instance starts with.

import pf.Sleep
import http.Response
import E2eKit exposing [env_or!, int_seq, mock_port!, sh!]

E2eMock :: [].{
	# Strava's read-limit headers, on every API read when the mock is started with
	# E2E_RATE_HEADERS=1: `X-ReadRateLimit-Usage: <window>,<day>` counts the reads
	# this mock has served in its current window (E2E_WINDOW_SECONDS long, Strava's
	# 900 by default) and in all, and `X-ReadRateLimit-Limit` is E2E_LIMIT_HEADER,
	# Strava's documented 100,1000 by default. Two offsets stand for reads another
	# app made on the same token, each reaching one side of the engine alone:
	# E2E_EXTERNAL_READS is added to both counts on the per-activity reads the drain
	# makes, and E2E_EXTERNAL_LIST_DAY to the day's count on the activity list. The
	# count lives in a file beside the mock, keyed by its port, because a request
	# handler keeps no state.
	with_rate_headers! : Str, Response.Response => Response.Response
	with_rate_headers! = |uri, resp|
		if env_or!("E2E_RATE_HEADERS", "") != "1" or !(Str.contains(uri, "/api/v3/")) {
			resp
		} else {
			w = env_or!("E2E_WINDOW_SECONDS", "900")
			listing = Str.contains(uri, "/athlete/activities")
			ext = if (listing) "0" else env_or!("E2E_EXTERNAL_READS", "0")
			ext_day = if (listing) env_or!("E2E_EXTERNAL_LIST_DAY", "0") else ext
			log = ".e2e-mock-reads.${mock_port!({})}"
			usage = Str.trim(sh!("idx=$(( $(date +%s) / ${w} )); echo $idx >> '${log}'; n=$(grep -c \"^$idx\\$\" '${log}'); d=$(wc -l < '${log}' | tr -d ' '); echo \"$((n + ${ext})),$((d + ${ext_day}))\""))
			resp.add_header("X-ReadRateLimit-Usage", usage).add_header("X-ReadRateLimit-Limit", env_or!("E2E_LIMIT_HEADER", "100,1000"))
		}

	mock_response! : Str => Try(Response.Response, [ServerErr(Str)])
	mock_response! = |uri| {
		if Str.contains(uri, "/v1/forecast") or Str.contains(uri, "/v1/search") {
			Ok(weather_response!(uri))
		} else if Str.contains(uri, "/oauth/token") {
			if env_or!("E2E_ROTATING_TOKEN", "") == "1" {
				# A NEW access token every call, already expired — a provider that rotates on
				# every refresh, which real Strava does. Without it the refresh arm exits on
				# `fresh == token` after one call and the retry BOUND is never reached (with
				# the bound removed: 700 token requests in 12s against a rotating mock).
				# `expires_at: 0` is the load-bearing half — a future expiry serves from cache
				# and the arm is never re-entered.
				stamp = Str.trim(sh!("date +%s%N"))
				body = "{\"access_token\":\"rot-${stamp}\",\"refresh_token\":\"mock-refresh\",\"expires_at\":0}"
				Ok(mock_json(body))
			} else {
				body =
					\\{"access_token":"mock-access","refresh_token":"mock-refresh","expires_at":9999999999}
				Ok(mock_json(body))
			}
		} else if env_or!("E2E_FIXTURE_DIR", "") != "" {
			Ok(fixture_response!(env_or!("E2E_FIXTURE_DIR", ""), uri))
		} else if env_or!("E2E_IDS", "") != "" {
			Ok(ids_response!(env_or!("E2E_IDS", ""), uri))
		} else if Str.contains(uri, "/api/v3/athlete/activities") {
			# 429 on the LISTING. Nothing exercised this before — the rate-limit arm
			# below refuses a STREAM read only, which is how the list path could abort the run
			# at exit 1 while a 429 twenty lines later stopped gracefully at exit 0, with no
			# test able to tell the two apart.
			if env_or!("E2E_LIST_RATE_LIMIT", "") == "1" {
				Ok(Response.from_status(429).with_body(Str.to_utf8("rate limited")))
			} else if env_or!("E2E_LIST_RATE_LIMIT", "") == "2" {
				# A FULL page, then a refusal. `=1` refuses page one, so nothing is ever
				# upserted and the carry mechanism goes unpinned — discarding the accumulator
				# outright passed every driver. per_page is 100, and fetch_pages! only recurses
				# on a FULL page, so every page before the refusal must be exactly 100 rows.
				#
				# TWO full pages, not one: with a single page, `synced`, `new_activities`,
				# `pending_streams`, the row count and per_page are ALL 100, so no single-page
				# fixture can separate them — shipping the LAST page's count instead of the
				# running total survived every driver. Two pages make the answer 200, which is
				# neither per_page nor any one page's count.
				#
				# `&page=1` with a boundary, NOT `page=1`: "per_page=100" CONTAINS "page=1",
				# so the loose test matched every page and this arm served a full page forever.
				# "page=10"/"page=100" are the same trap; the arm below had it too, latent
				# only because its page returns 2 rows and the recursion stopped anyway.
				if page_is(uri, 1) {
					Ok(mock_json(mock_page_one))
				} else if page_is(uri, 2) {
					Ok(mock_json(mock_page_two))
				} else {
					Ok(Response.from_status(429).with_body(Str.to_utf8("rate limited")))
				}
			} else if page_is(uri, 1) {
				# under the strength flag the page carries four MORE activities: three
				# Workouts, 503 and 505 dated outside the 31-day description window
				# (their stored notes are permanent, the retire direction) and 504
				# dated two days ago (inside it, the re-read direction), and 510, a
				# walk dated two days ago whose detail carries a rating given in
				# Strava. The standard page stays two rows because every count the
				# other drivers pin depends on it.
				body =
					# E2E_ODD_MAX_HR: the standard two rows with a maximum heart rate the
					# decoder cannot read as a number, null on one and a string on the other
					if env_or!("E2E_ODD_MAX_HR", "") == "1" {
						"[{\"id\":501,\"id_str\":\"501\",\"name\":\"Mock Power Ride\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-07-28T10:00:00Z\",\"moving_time\":3600,\"distance\":30000.0,\"total_elevation_gain\":100.0,\"average_watts\":200.0,\"max_heartrate\":null}, {\"id\":502,\"id_str\":\"502\",\"name\":\"Mock HR Row\",\"sport_type\":\"Rowing\",\"start_date_local\":\"2026-07-29T10:00:00Z\",\"moving_time\":1800,\"distance\":5000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":150.0,\"max_heartrate\":\"175\"}]"
					} else if env_or!("E2E_STRENGTH", "") == "1" {
						recent = Str.trim(sh!("date -u -v-2d +%F 2>/dev/null || date -u -d '2 days ago' +%F"))
						"[{\"id\":501,\"id_str\":\"501\",\"name\":\"Mock Power Ride\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-07-28T10:00:00Z\",\"moving_time\":3600,\"distance\":30000.0,\"total_elevation_gain\":100.0,\"average_watts\":200.0,\"weighted_average_watts\":205.0,\"max_heartrate\":209.0}, {\"id\":502,\"id_str\":\"502\",\"name\":\"Mock HR Row\",\"sport_type\":\"Rowing\",\"start_date_local\":\"2026-07-29T10:00:00Z\",\"moving_time\":1800,\"distance\":5000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":150.0,\"max_heartrate\":175.0}, {\"id\":503,\"id_str\":\"503\",\"name\":\"Mock Strength\",\"sport_type\":\"Workout\",\"start_date_local\":\"2026-07-30T10:00:00Z\",\"moving_time\":2400,\"distance\":0.0,\"total_elevation_gain\":0.0}, {\"id\":504,\"id_str\":\"504\",\"name\":\"Mock Recent Strength\",\"sport_type\":\"Workout\",\"start_date_local\":\"${recent}T10:00:00Z\",\"moving_time\":2400,\"distance\":0.0,\"total_elevation_gain\":0.0}, {\"id\":505,\"id_str\":\"505\",\"name\":\"Mock Class Strength\",\"sport_type\":\"Workout\",\"start_date_local\":\"2026-07-29T09:00:00Z\",\"moving_time\":2700,\"distance\":0.0,\"total_elevation_gain\":0.0}, {\"id\":510,\"id_str\":\"510\",\"name\":\"Mock Recent Walk\",\"sport_type\":\"Walk\",\"start_date_local\":\"${recent}T08:00:00Z\",\"moving_time\":3000,\"distance\":5000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":110.0,\"max_heartrate\":130.0}]"
					} else {
						# trainer, device_watts and workout_type as SummaryActivity
						# types them in Strava's API reference: two booleans and an
						# integer, which the reference's own list sample sends as null.
						# 501 sets all three (12 is a code the reference does not
						# list); 502, an erg row, is on a training machine, sends its
						# workout type as null and leaves device_watts out, so those
						# two read unknown
						\\[{"id":501,"id_str":"501","name":"Mock Power Ride","sport_type":"Ride","start_date_local":"2026-07-28T10:00:00Z","moving_time":3600,"distance":30000.0,"total_elevation_gain":100.0,"average_watts":200.0,"weighted_average_watts":205.0,"device_watts":true,"max_heartrate":209.0,"trainer":false,"workout_type":12},
						\\ {"id":502,"id_str":"502","name":"Mock HR Row","sport_type":"Rowing","start_date_local":"2026-07-29T10:00:00Z","moving_time":1800,"distance":5000.0,"total_elevation_gain":0.0,"average_heartrate":150.0,"max_heartrate":175.0,"trainer":true,"workout_type":null}]
					}
				Ok(mock_json(body))
			} else {
				Ok(mock_json("[]"))
			}
		} else if Str.contains(uri, "/streams") {
			if Str.contains(uri, "/activities/501/") and env_or!("E2E_HTTP500", "") == "1" {
				# 500 on 501 ONLY, so the drain reaches store_stream_response!'s `else` arm and
				# raises HttpStatus(500) into the generic strava_error boundary — a production
				# path nothing else here exercises (the other drivers cover 401, 429 and an
				# undecodable body). 502 drains first (ORDER BY start_local DESC) and stores its
				# marker, so the error arrives with work already committed, which is the whole
				# point: it is what makes "everything already stored is saved" a claim rather
				# than a platitude.
				Ok(Response.from_status(500).with_body(Str.to_utf8("boom")))
			} else if Str.contains(uri, "/activities/501/") and env_or!("E2E_STREAM_401", "") == "1" {
				# 401 forever on 501 ONLY, so the drain enters the token-refresh arm. That
				# arm recurses on the SAME id with unchanged state, so without the bound
				# it would spend the daily read cap in under a minute with no
				# terminal state. 502 drains first (ORDER BY start_local DESC) and stores
				# its marker, so a bounded run still did work.
				Ok(Response.from_status(401).with_body(Str.to_utf8("unauthorized")))
			} else if Str.contains(uri, "/activities/501/") and env_or!("E2E_RATE_LIMIT", "") == "1" {
				# 429 forever on 501 ONLY. It has to be 501 rather than 502: missing_ids is
				# ORDER BY start_local DESC, so 502 drains first and stores its marker, and
				# the resulting streams_fetched:1 is what proves the counters survived the
				# Backoff rounds. A mock that 429s everything reports 0 and proves nothing.
				Ok(Response.from_status(429).with_body(Str.to_utf8("rate limited")))
			} else if Str.contains(uri, "/activities/501/") and Str.contains(uri, "keys=latlng") {
				# 501's route: three coordinates with their times, and the distance
				# stream Strava sends with every streams answer
				Ok(mock_json("{\"latlng\":{\"data\":[[41.88,-87.63],[41.89,-87.64],[41.9,-87.65]]},\"time\":{\"data\":[0,5,10]},\"distance\":{\"data\":[0,120,240]}}"))
			} else if Str.contains(uri, "/activities/501/") {
				# a realistic 1 Hz stream (constant 200W, HR sawtooth 140-179): long enough
				# that best_20min_w -> derived FTP 190 -> TSS ~110.8. 3600 samples, matching
				# 501's declared moving_time: at 1300 the stream spanned 0.36 of the session
				# and the stream-coverage gate refused it silently (501's assertions are all TSS).
				# Lengthened the STREAM rather than shortening moving_time, which would move
				# the pinned TSS.
				Ok(mock_json(with_requested_streams(uri, mock_power_stream_json(3600, 200), 3600)))
			} else if Str.contains(uri, "/activities/509/") {
				# a 200 whose body IS UTF-8 but is not stream JSON. 509 is in no
				# listing; only run_skips! inserts it, so no other driver reads it.
				Ok(mock_json("not json at all"))
			} else if env_or!("E2E_BAD_STREAM", "") == "1" {
				# 200 with a body that is NOT UTF-8 — store_stream_response! stores
				# nothing and counts the failed fetch, so the id stays pending and
				# retries next run until the attempt cap. This is the only way to
				# reach `complete` with pending > 0, which is the state `resumable`
				# exists for. Served by a SECOND mock instance so the
				# 404-marker fixture above stays untouched.
				Ok(mock_bad_utf8)
			} else if Str.contains(uri, "/activities/502/") and Str.contains(uri, "keys=latlng") {
				# what Strava sends for an indoor session's route: a 200 carrying
				# the time and distance streams and no latlng key
				Ok(mock_json("{\"time\":{\"data\":[0,900,1800]},\"distance\":{\"data\":[0,2500,5000]}}"))
			} else {
				# 404 = "no streams recorded" — exercises the {} marker path
				Ok(mock_not_found("{}"))
			}
		} else if env_or!("E2E_STRENGTH", "") == "1" and Str.contains(uri, "/api/v3/activities/502") {
			# the ratings an athlete gives on Strava's save screen, read from the
			# DETAIL endpoint: the row rated 6 and asked to be scored from its
			# rating rather than its heart rate, and the recent walk rated 5
			# without that ask. Only under the strength flag, since every other
			# driver pins 502's heart-rate load.
			Ok(mock_json("{\"id\":502,\"id_str\":\"502\",\"perceived_exertion\":6.0,\"prefer_perceived_exertion\":true,\"description\":null}"))
		} else if Str.contains(uri, "/api/v3/activities/510") {
			Ok(mock_json("{\"id\":510,\"id_str\":\"510\",\"perceived_exertion\":5.0,\"prefer_perceived_exertion\":false,\"description\":null}"))
		} else if Str.contains(uri, "/api/v3/activities/503") {
			# the DETAIL endpoint — no /streams suffix, so the streams branch above
			# never claims it. The description is the issue's verbatim Peloton share
			# sample (JSON \n escapes; the × and • are the real multibyte glyphs).
			# Detail for any OTHER id falls to the 404 arm at the bottom, which is
			# itself a path the notes drain must survive (the '' marker).
			body = "{\"id\":503,\"id_str\":\"503\",\"perceived_exertion\":7.0,\"prefer_perceived_exertion\":false,\"description\":\"Block 1\\nDumbbell Crush Press\\n3 × 8 • 30 lbs/side\\nDumbbell Snatch Push Press\\n3 × 8 reps/side • 25 lbs/side\"}"
			Ok(mock_json(body))
		} else if Str.contains(uri, "/api/v3/activities/504") {
			# the in-window strength session: a plain-total swing plus a HEAVIER
			# repeat of 503's Crush Press. The repeat, on a second day, is what
			# gives the strength report a progression pair to publish — a single
			# day per exercise has no first-vs-latest to compare.
			body = "{\"id\":504,\"id_str\":\"504\",\"description\":\"Kettlebell Swing\\n2 × 10 • 20 lbs\\nDumbbell Crush Press\\n3 × 8 • 35 lbs\"}"
			Ok(mock_json(body))
		} else if Str.contains(uri, "/api/v3/activities/505") {
			# Strava's spelling of a BLANK description — null, not absent, not "".
			# The common real shape (most strength sessions have no paste), and the
			# one that must store the '' marker rather than skip: a skip here would
			# hold the id in pending forever with no error anywhere.
			body = "{\"id\":505,\"id_str\":\"505\",\"description\":null}"
			Ok(mock_json(body))
		} else if Str.contains(uri, "/api/v3/athlete") {
			# PUT ftp update (and GET athlete) — echo success
			body =
				\\{"id":1,"id_str":"1","ftp":243}
			Ok(mock_json(body))
		} else {
			Ok(mock_not_found("not found"))
		}
	}

	# ── Open-Meteo, mocked (ADR 0023) ─────────────────────────────────────
	# The forecast and the place search, on whichever instance the driver points
	# STRIDE_WEATHER_BASE at. E2E_WEATHER picks the instance's answer: unset, a
	# good forecast whose days run from today in the requested zone (`auto`
	# answers the coordinates' zone, America/Chicago), with a `null` where a
	# model had no value; `400`, Open-Meteo's error shape with a reason; `500`, a
	# bare server error; `bad`, a 200 whose body is not JSON; `slow`, the good
	# answer 1.5 s late. Every request is appended to a file keyed by the port,
	# so a driver can read what stride asked for.
	weather_response! : Str => Response.Response
	weather_response! = |uri| {
		_ = sh!("printf '%s\\n' '${uri}' >> .e2e-wx-requests.${mock_port!({})}")
		mode = env_or!("E2E_WEATHER", "")
		if mode == "400" {
			Response.from_status(400).add_header("Content-Type", "application/json").with_body(Str.to_utf8("{\"error\":true,\"reason\":\"Cannot initialize WeatherVariable from invalid String value tempeture_2m_max for key daily\"}"))
		} else if mode == "500" {
			Response.from_status(500).with_body(Str.to_utf8("upstream down"))
		} else if mode == "bad" {
			mock_json("{\"daily\": not json")
		} else if Str.contains(uri, "/v1/search") {
			if Str.contains(uri, "name=Nowhere") {
				mock_json("{\"generationtime_ms\":0.5}")
			} else {
				mock_json("{\"results\":[{\"id\":4887398,\"name\":\"Chicago\",\"latitude\":41.85003,\"longitude\":-87.65005,\"elevation\":179.0,\"feature_code\":\"PPLA2\",\"country_code\":\"US\",\"admin2\":null,\"timezone\":\"America/Chicago\",\"population\":2720546,\"country\":\"United States\",\"admin1\":\"Illinois\"},{\"id\":4887463,\"name\":\"Chicago Heights\",\"latitude\":41.50615,\"longitude\":-87.6356,\"timezone\":\"America/Chicago\",\"country\":\"United States\",\"admin1\":\"Illinois\"}],\"generationtime_ms\":1.0}")
			}
		} else {
			if mode == "slow" {
				Sleep.millis!(1500)
			}
			mock_json(mock_forecast!(uri))
		}
	}

	# Sixteen days from today in the requested zone: day 0 slight rain, day 1 a
	# thunderstorm, the rest overcast; day 2 has no maximum temperature (`null`).
	mock_forecast! : Str => Str
	mock_forecast! = |uri| {
		zone = if (Str.contains(uri, "timezone=auto")) "America/Chicago" else Str.replace_each((List.last(Str.split_on(uri, "timezone="))) ?? "UTC", "%2F", "/")
		dates = Str.trim(sh!("i=0; out=''; sep=''; while [ $i -lt 16 ]; do d=$(TZ='${zone}' date -v+\"$i\"d +%F 2>/dev/null || TZ='${zone}' date -d \"+$i days\" +%F); out=\"$out$sep\\\"$d\\\"\"; sep=','; i=$((i + 1)); done; printf '%s' \"$out\""))
		series = |f| Str.join_with(List.map(int_seq(16), f), ",")
		"{\"latitude\":41.875,\"longitude\":-87.625,\"generationtime_ms\":0.2,\"utc_offset_seconds\":-21600,\"timezone\":\"${zone}\",\"timezone_abbreviation\":\"GMT-6\",\"elevation\":181.0,\"daily_units\":{\"time\":\"iso8601\"},\"daily\":{\"time\":[${dates}],\"temperature_2m_max\":[${series(|i| if (i == 2) "null" else "${(10 + i).to_str()}.5")}],\"temperature_2m_min\":[${series(|i| "${(i.to_i64_wrap() - 2).to_str()}.0")}],\"apparent_temperature_max\":[${series(|i| "${(8 + i).to_str()}.0")}],\"apparent_temperature_min\":[${series(|i| "${(i.to_i64_wrap() - 5).to_str()}.0")}],\"precipitation_sum\":[${series(|i| if (i == 0) "6.0" else "0.0")}],\"precipitation_probability_max\":[${series(|i| if (i < 2) "60" else "0")}],\"wind_speed_10m_max\":[${series(|_| "6.9")}],\"wind_gusts_10m_max\":[${series(|_| "13.9")}],\"weather_code\":[${series(|i| if (i == 0) "61" else if (i == 1) "95" else "3")}]}}"
	}

	# ── a fake athlete's Strava, served from files (tools/fake-athletes.sh) ──
	# With E2E_FIXTURE_DIR set the mock answers the reads a sync makes from that
	# directory: page-<n>.json is the activity list's page n (none past the last
	# page answers an empty one), streams/<id>.json an activity's streams,
	# laps/<id>.json its laps (`GET /activities/{id}/laps`, an array of Lap
	# objects in Strava's API reference) and detail/<id>.json its detail
	# (`GET /activities/{id}`, read for its description). A streams read
	# answers the types it names, and only those, as Strava answers with the
	# set of requested streams. A route read (keys=latlng) is answered from the
	# same file, and only when that file holds a `latlng` stream: a session
	# recorded without GPS has no position to send, and the mock answers its
	# route read, like every read for something the directory does not hold,
	# with Strava's 404.
	# The page and the id are parsed as numbers before they name a file.
	fixture_response! : Str, Str => Response.Response
	fixture_response! = |dir, uri| {
		cat! = |path| sh!("cat '${dir}/${path}' 2>/dev/null")
		after = |s, sep| (List.get(Str.split_on(s, sep), 1)) ?? ""
		before_any = |s| (List.first(Str.split_on((List.first(Str.split_on(s, "&"))) ?? "", "/"))) ?? ""
		activity_id = I64.from_str(before_any(after(uri, "/activities/")))
		if Str.contains(uri, "/api/v3/athlete/activities") {
			match U64.from_str(before_any(after(uri, "&page="))) {
				Ok(n) => {
					body = cat!("page-${n.to_str()}.json")
					mock_json(if (Str.is_empty(Str.trim(body))) "[]" else body)
				}
				Err(_) => mock_json("[]")
			}
		} else if Str.contains(uri, "/laps") {
			match activity_id {
				Ok(id) => {
					body = cat!("laps/${id.to_str()}.json")
					if (Str.is_empty(Str.trim(body))) mock_not_found("{}") else mock_json(Str.trim(body))
				}
				Err(_) => mock_not_found("{}")
			}
		} else if Str.contains(uri, "/streams") {
			# a name holds only lowercase letters and underscores before it
			# reaches the shell
			keys = (List.first(Str.split_on(after(uri, "keys="), "&"))) ?? ""
			named = List.all(Str.to_utf8(keys), |b| (b >= 97 and b <= 122) or b == 95 or b == 44)
			gps = if (Str.contains(uri, "keys=latlng")) " | select(has(\"latlng\"))" else ""
			match activity_id {
				Ok(id) if named => {
					body = sh!("jq -c --arg k '${keys}' '($k | split(\",\")) as $ks | with_entries(select(.key as $x | $ks | index($x)))${gps}' '${dir}/streams/${id.to_str()}.json' 2>/dev/null")
					if (Str.is_empty(Str.trim(body))) mock_not_found("{}") else mock_json(Str.trim(body))
				}
				_ => mock_not_found("{}")
			}
		} else if Str.contains(uri, "/api/v3/activities/") {
			match activity_id {
				Ok(id) => {
					body = cat!("detail/${id.to_str()}.json")
					if (Str.is_empty(Str.trim(body))) mock_not_found("{}") else mock_json(Str.trim(body))
				}
				Err(_) => mock_not_found("{}")
			}
		} else {
			mock_not_found("{}")
		}
	}

	# The ids driver's Strava (E2E_IDS): activity ids above 2^53, where a
	# 64-bit float stops holding every integer, and at the largest I64. `big`
	# lists a ride whose `id` key holds 2^53 and whose `id_str` holds 2^53 + 1,
	# the pair a float round-trip collapses, so a client reading `id`, or
	# reading `id_str` through a float, stores the wrong number; and a lift at
	# 9223372036854775807 in both keys. The ride serves a power stream and a
	# route under its `id_str`, the lift a description. `missing` lists a row
	# with `id` and no `id_str`, `overflow` one whose `id_str` is one past the
	# largest I64. Every other request is a 404.
	ids_response! : Str, Str => Response.Response
	ids_response! = |variant, uri| {
		ride = "\"name\":\"Big Id Ride\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-07-28T10:00:00Z\",\"moving_time\":3600,\"distance\":30000.0,\"total_elevation_gain\":100.0,\"average_watts\":200.0,\"max_heartrate\":179.0"
		lift = "\"name\":\"Max Id Lift\",\"sport_type\":\"WeightTraining\",\"start_date_local\":\"2026-07-30T10:00:00Z\",\"moving_time\":2400,\"distance\":0.0,\"total_elevation_gain\":0.0"
		if Str.contains(uri, "/api/v3/athlete/activities") {
			if !(page_is(uri, 1)) {
				mock_json("[]")
			} else if variant == "missing" {
				mock_json("[{\"id\":11,\"id_str\":\"11\",${ride}},{\"id\":12,${lift}}]")
			} else if variant == "overflow" {
				mock_json("[{\"id\":11,\"id_str\":\"11\",${ride}},{\"id\":9223372036854775807,\"id_str\":\"9223372036854775808\",${lift}}]")
			} else {
				mock_json("[{\"id\":9007199254740992,\"id_str\":\"9007199254740993\",${ride}},{\"id\":9223372036854775807,\"id_str\":\"9223372036854775807\",${lift}}]")
			}
		} else if Str.contains(uri, "/api/v3/activities/9007199254740993/streams") and Str.contains(uri, "keys=latlng") {
			mock_json("{\"latlng\":{\"data\":[[41.88,-87.63],[41.89,-87.64],[41.9,-87.65]]},\"time\":{\"data\":[0,5,10]},\"distance\":{\"data\":[0,120,240]}}")
		} else if Str.contains(uri, "/api/v3/activities/9007199254740993/streams") {
			mock_json(with_requested_streams(uri, mock_power_stream_json(3600, 200), 3600))
		} else if Str.ends_with(uri, "/api/v3/activities/9223372036854775807") {
			mock_json("{\"id\":9223372036854775807,\"id_str\":\"9223372036854775807\",\"description\":\"Kettlebell Swing\\n2 × 10 • 20 lbs\"}")
		} else {
			mock_not_found("{}")
		}
	}

	mock_json : Str -> Response.Response
	mock_json = |body|
		Response.from_status(200)
			.add_header("Content-Type", "application/json")
			.with_body(Str.to_utf8(body))

	mock_not_found : Str -> Response.Response
	mock_not_found = |body|
		Response.from_status(404).with_body(Str.to_utf8(body))

	# a 200 whose body is not valid UTF-8 (a lone 0xff can never appear in UTF-8).
	# Raw bytes deliberately — Str.to_utf8 cannot express this, which is the point.
	mock_bad_utf8 : Response.Response
	mock_bad_utf8 =
		Response.from_status(200)
			.add_header("Content-Type", "application/json")
			.with_body([0xff, 0xfe, 0xff, 0xfe])

	# Which page a listing URI asks for. A BOUNDARY test, because the query string is
	# `?per_page=100&page=N`: "per_page=100" contains "page=1", and "page=10"/"page=100"
	# contain "page=1" as well, so `Str.contains(uri, "page=1")` is true for every page any
	# caller will ever request. One function so the two arms above cannot drift, and so the
	# next arm added gets the boundary for free instead of re-deriving it.
	page_is : Str, I64 -> Bool
	page_is = |uri, n| {
		tok = "&page=${n.to_str()}"
		Str.contains(uri, "${tok}&") or Str.ends_with(uri, tok)
	}

	# Two pages of 100 — each exactly per_page, so fetch_pages! sees a full page and asks for
	# the next one, and the sum (200) is a number no single page and no constant can produce.
	# Ids 20001+ are clear of every fixture range. Generated rather than written out because
	# the only property that matters is the COUNT.
	mock_page_one : Str
	mock_page_one = "[${bulk_rows(20001, 20100)}]"

	mock_page_two : Str
	mock_page_two = "[${bulk_rows(20101, 20200)}]"

	bulk_rows : I64, I64 -> Str
	bulk_rows = |i, last| {
		row = "{\"id\":${(i).to_str()},\"id_str\":\"${(i).to_str()}\",\"name\":\"bulk ${(i).to_str()}\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-06-01T10:00:00Z\",\"moving_time\":3600,\"distance\":20000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":140.0}"
		if (i >= last) row else "${row},${bulk_rows(i + 1, last)}"
	}

	# a 1 Hz power stream as JSON for the mock endpoint: time 0..n-1, constant w watts, and a
	# repeating HR sawtooth (140 + i%40, so 140–179 cycling every 40 s, spread over several HR
	# zones). Under the suite's zones (Z3 ceiling 168) eleven of every forty seconds sit in
	# Z4 or above, 330 s of any 20-minute window, so the ride's best is judged hard and
	# derives the FTP (ADR 0024).
	# n must be >= 1200 so best_20min_w (and thus the derived FTP) is computed — the http twin of
	# seed_power_stream!. A sparse stream (30 s steps) would not do: resample_1s treats 30 s gaps
	# as pauses, leaving < 1200 samples, so the 20-min best never populates and TSS reads 0.
	mock_power_stream_json : U64, U64 -> Str
	mock_power_stream_json = |n, w| {
		times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
		watts = Str.join_with(List.map(int_seq(n), |_| U64.to_str(w)), ",")
		hrs = Str.join_with(List.map(int_seq(n), |i| U64.to_str(140 + (i % 40))), ",")
		"{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]},\"heartrate\":{\"data\":[${hrs}]}}"
	}

	# The moving, grade and cadence streams, each added to a streams answer only
	# when the request's `keys` names it, as Strava answers with the set of
	# requested streams. Shapes from the reference's MovingStream (booleans),
	# SmoothGradeStream (floats, percent) and CadenceStream (integers, rotations
	# per minute), each with the original_size, resolution and series_type every
	# stream model carries.
	with_requested_streams : Str, Str, U64 -> Str
	with_requested_streams = |uri, body, n| {
		keys = (List.get(Str.split_on(uri, "keys="), 1)) ?? ""
		asked = |k| List.contains(Str.split_on((List.first(Str.split_on(keys, "&"))) ?? "", ","), k)
		stream = |name, f| ",\"${name}\":{\"data\":[${Str.join_with(List.map(int_seq(n), f), ",")}],\"series_type\":\"distance\",\"original_size\":${n.to_str()},\"resolution\":\"high\"}"
		moving = if (asked("moving")) stream("moving", |i| if (i >= 1800 and i < 1830) "false" else "true") else ""
		grade = if (asked("grade_smooth")) stream("grade_smooth", |i| if (i % 2 == 0) "1.5" else "-0.5") else ""
		cadence = if (asked("cadence")) stream("cadence", |i| U64.to_str(85 + (i % 10))) else ""
		"${Str.drop_suffix(body, "}")}${moving}${grade}${cadence}}"
	}
}
