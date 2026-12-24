# First run

`no_database`, or `missing_config` because no heart-rate zones are set, means the first run is unfinished. Walk the
athlete through `stride setup --json`. Each call returns
`{complete, next_step, interactive, needs, instruction, authorize_url, timezone_detected, max_hr_proposed, zone_bounds_proposed, owed, resume_at, ran, steps}`
and never waits. Supply one value per call with `stride setup <key>=<value> --json`, and call it with no value to run a
step whose `needs` is empty. A rerun resumes at the first step not done (`steps` rows are `{step, done}`).

1. `strava_app` (interactive): the athlete creates an API app at strava.com/settings/api with the callback domain
   `localhost`. Relay `instruction`, then pass `client_id=` and `client_secret=`.

2. `authorize` (interactive): the athlete opens `authorize_url` and clicks Authorize. The browser lands on a localhost
   address that fails to load; pass that whole address as `code=`, quoted for the shell.

3. `timezone`: confirm `timezone_detected` with the athlete and pass `timezone=<Area/City>`. Then ask for their town and
   set the weather place with `stride weather place <town> --json`.

4. `activities`: call with no value. It reads the activity list so zones can be proposed.

5. `zones`: `max_hr_proposed` is the second-highest of the sessions' maximum heart rates, so one strap spike is set
   aside, and `zone_bounds_proposed` the four bounds it gives. Show both and accept with `max_hr=<max_hr_proposed>`. If
   the athlete knows a threshold heart rate (the average of an all-out 30 to 60 minute effort), pass
   `threshold_hr=<bpm>` instead, or `max_hr=<bpm>` for a known maximum. The bounds are 85, 89, 94 and 99% of threshold
   heart rate, and a maximum becomes an estimated threshold of 90% of it first. For an athlete who has never gone all
   out, the highest heart rate on record is below their real maximum; say the zones are a starting guess and plan to
   replace them with a test ([thresholds](thresholds.md)).

6. `efforts`: `needs` names one `<sport>_effort` key for each of running, cycling, rowing on an erg and swimming the
   activity list holds. Ask each in conversation, in these words, one sport at a time:
   - Running: "What's a recent run where you kept running the whole way without stopping to walk, going as hard as you
     could keep up to the end? Tell me how far and how long it took, for example '5 km in 32 minutes'. Anything from
     about 1.5 km to a half marathon works. If you can't run that far without walking yet, just say so, that's fine."
   - Cycling: "Do you ride with a power meter, or on a smart trainer that shows watts? If you do: what's the highest
     average power you've held for a full 20 minutes recently, going as hard as you could keep up, or for a full hour?
     For example '20 minutes at 210 W'."
   - Rowing: "On the rowing machine, what's a recent piece you rowed as hard as you could keep up that lasted at least
     20 minutes? Tell me the distance and the time, like '5,000 m in 21:40', or the average watts the monitor showed."
   - Swimming: "Do you know your times for 400 and 200 front crawl, each swum as hard as you could, from the last couple
     of months? Tell me both, like '400 in 8:10 and 200 in 3:50', and whether the pool was metres or yards."

   Pass the answer as it was given, in the form the key takes: `run_effort=5k/32:00`, `ride_effort=20m/210W` (or
   `60m/...` for an hour), `row_effort=5000m/21:40` or `row_effort=20m/180W`, `swim_effort=400m/8:10,200m/3:50` (or
   `400yd/...,200yd/...`). Never press for an answer and never invent or round one into the range: when the athlete has
   none, cannot say, or would rather not, pass `<sport>_effort=none`, which setup keeps so it asks no more. A refusal
   (`effort_out_of_range`, `effort_implausible`, `bad_effort`) carries a plain `error.message` saying why and what sets
   one; relay it and take a new answer or `none`. Ask whether a ride's watts came from a power meter: Strava's estimated
   power is not one. For a rower, a piece the monitor or Concept2's logbook kept beats a remembered time, whose error
   the watts formula triples. Swim times from open water go in with
   `stride test report swim <times> --open-water --json` instead, which `stride test report` takes any time later too
   ([thresholds](thresholds.md)). For an athlete no question fits, say what scores their sessions meanwhile:
   - a runner who walks within 1.5 km: "No problem. Until you can run a mile or so without walking, stride scores your
     runs from your heart rate, or from how hard you tell it they felt. When you get there, tell me the time and we'll
     set it."
   - a rider without a power meter: "Without a power meter there's no power threshold to set, and that's fine: stride
     scores your rides from your heart rate, or from how hard you tell it they felt."
   - a swimmer who knows only a short time: "A 25 m time can't tell stride your threshold pace, which needs a 400 and a
     200 swum hard. Until then your swims are scored from your heart rate or from how hard you tell it they felt."
   - a rower who has never rowed 20 minutes hard: "That's fine: stride scores your rows from your heart rate, or from
     how hard you tell it they felt, until the erg records a hard 20 minutes."

7. `sync`: call with no value. Each call fetches what Strava's read window allows and scores it; `owed` counts the
   fetches still owed and `resume_at` is when the next call can continue. Do not call before that time. `complete: true`
   ends the walk.

Refusals: `bad_value` (an empty or implausible value, or an address with no code), `unknown_key`, `missing_client_creds`
(a `code=` before the app's credentials). Day to day there is nothing to set up: the tokens are stored and sync
refreshes them. An athlete without API credentials can load a Strava account export with
`stride import <export.zip|dir> --json` after `stride init --json`, which gives summaries only, no streams, and no sync
to run; its zones come from `stride setup max_hr=<bpm> --json`.
