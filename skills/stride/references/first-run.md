# First run

`no_database`, or `missing_config` because no heart-rate zones are set, means the first
run is unfinished. Walk the athlete through `stride setup --json`. Each call returns
`{complete, next_step, interactive, needs, instruction, authorize_url, timezone_detected, max_hr_proposed, zone_bounds_proposed, owed, resume_at, ran, steps}`
and never waits. Supply one value per call with `stride setup <key>=<value> --json`,
and call it with no value to run a step whose `needs` is empty. A rerun resumes at the
first step not done (`steps` rows are `{step, done}`).

1. `strava_app` (interactive): the athlete creates an API app at
   strava.com/settings/api with the callback domain `localhost`. Relay `instruction`,
   then pass `client_id=` and `client_secret=`.
2. `authorize` (interactive): the athlete opens `authorize_url` and clicks Authorize.
   The browser lands on a localhost address that fails to load; pass that whole address
   as `code=`, quoted for the shell.
3. `timezone`: confirm `timezone_detected` with the athlete and pass
   `timezone=<Area/City>`. Then ask for their town and set the weather place with
   `stride weather place <town> --json`.
4. `activities`: call with no value. It reads the activity list so zones can be
   proposed.
5. `zones`: `max_hr_proposed` is the second-highest of the sessions' maximum heart
   rates, so one strap spike is set aside, and `zone_bounds_proposed` the four bounds it
   gives. Show both and accept with `max_hr=<max_hr_proposed>`. If the athlete knows a
   threshold heart rate (the average of an all-out 30 to 60 minute effort), pass
   `threshold_hr=<bpm>` instead, or `max_hr=<bpm>` for a known maximum. The bounds are
   85, 89, 94 and 99% of threshold heart rate, and a maximum becomes an estimated
   threshold of 90% of it first. For an athlete who has never gone all out, the highest
   heart rate on record is below their real maximum; say the zones are a starting guess
   and plan to replace them with a test ([thresholds](thresholds.md)).
6. `sync`: call with no value. Each call fetches what Strava's read window allows and
   scores it; `owed` counts the fetches still owed and `resume_at` is when the next call
   can continue. Do not call before that time. `complete: true` ends the walk.

Refusals: `bad_value` (an empty or implausible value, or an address with no code),
`unknown_key`, `missing_client_creds` (a `code=` before the app's credentials). Day to
day there is nothing to set up: the tokens are stored and sync refreshes them. An
athlete without API credentials can load a Strava account export with
`stride import <export.zip|dir> --json`, which gives summaries only, no streams.
