# 0023. weather for planning: the engine fetches a forecast, every surface reads it from the database

Accepted 2026-12-02 (#781). Amends ADR 0000 §10 for one source of context that is not
training evidence. Changes no training math.

## Context

The athlete plans sessions without the conditions they will train in. A long run on a
day of 34 °C, a ride into a 50 km/h wind and an interval session in a thunderstorm are
all planned the same way today. The athlete wants the window to show the weather beside
the plan, and wants the coach to read it when it writes or adjusts a session.

Open-Meteo serves forecasts with no account and no key. What its documentation states,
read on 2026-12-02:

- **Forecast.** `GET https://api.open-meteo.com/v1/forecast` takes `latitude`,
  `longitude`, a `daily` list of variables, `timezone` and `forecast_days` (0 to 16,
  default 7; `past_days` 0 to 92). The daily variables this ADR uses all exist:
  `temperature_2m_max`, `temperature_2m_min`, `apparent_temperature_max`,
  `apparent_temperature_min`, `precipitation_sum`, `precipitation_probability_max`,
  `wind_speed_10m_max`, `wind_gusts_10m_max` and `weather_code`. The response carries a
  `daily.time` array of `YYYY-MM-DD` strings with one array per variable, a
  `daily_units` object, and echoes `timezone`, `utc_offset_seconds`, `elevation` and the
  `latitude`/`longitude` of the grid cell it used.
- **Timezone.** The default is `GMT`. Any tz-database name is accepted, and `auto`
  resolves the zone from the coordinates. Daily variables require a timezone. The offset
  is "fixed throughout the response": a daylight-saving change inside the forecast span
  is ignored.
- **Units.** `temperature_unit` is `celsius` (default) or `fahrenheit`;
  `wind_speed_unit` is `kmh` (default), `ms`, `mph` or `kn`; `precipitation_unit` is
  `mm` (default) or `inch`.
- **Resolution.** The default model set, `best_match`, combines a global backbone (ICON,
  GFS, IFS) with regional models; grids run from about 1 km to 25 km by model. The
  coordinates returned are the centre of the cell used, which "might be a few kilometres
  away" from the request. Precipitation probability comes from ensembles at about 27 km.
- **Errors.** A bad request answers HTTP 400 with `{"error": true, "reason": "..."}`. No
  status for an exceeded rate limit is documented.
- **Geocoding.** `GET https://geocoding-api.open-meteo.com/v1/search?name=...&count=...`
  returns `results[]` with `name`, `latitude`, `longitude`, `country`, `admin1`,
  `timezone` and more, and errors in the same shape. The page credits GeoNames for the
  place data.
- **Terms.** The free API is for non-commercial use, under 10,000 calls a day, 5,000 an
  hour and 600 a minute, limited by IP address and application. A request of more than
  10 variables or more than two weeks of one location counts as several calls. The
  non-commercial examples are "private or non-profit websites or apps that do not have
  subscriptions or advertising" and "personal home automation"; the terms do not
  mention open-source software by name. The data is licensed CC BY 4.0: "You must
  include a link next to any location Open-Meteo data are displayed", with the example
  text "Weather data by Open-Meteo.com" linking to `https://open-meteo.com/`, plus an
  indication of changes. Neither the terms nor the licence restrict storing results.

The engine's own shape constrains the rest:

- ADR 0000 §1: the database is the product and every command works on what it holds.
  §10 rules out vendor-cloud integrations because "the ingestion boundary is the
  filesystem and Strava is the one grandfathered API".
- ADR 0015's 2026-11-19 update made the window a network client for map tiles, because
  only the window knows which tiles its camera needs. What weather to fetch is decided
  by a configured place, not by where the human looks.
- ADR 0017: a definition both binaries need about rows is a SQL view; one about a value
  in hand is a `src/core` module.
- ADR 0009: absence is flagged or discriminated, never zeroed.
- `core.Units`: storage and JSON stay SI whatever `units` says; conversion happens at the
  last moment, on human surfaces only.
- ADR 0000 §8: "today" is the athlete's local calendar day, resolved by
  `resolve_time_mode!` with the precedence timezone, then `utc_offset_minutes`, then UTC.

## Decision

1. **The CLI fetches; the window reads.** Only the CLI talks to Open-Meteo. The window
   gains no network grant: its grant list in `src/viz/main.roc` stays exactly as it is
   and its own pin of that list keeps holding. A fetch happens in two places:
   - `stride sync` fetches after its Strava work, when a place is set and the stored
     forecast is older than 3 hours or was fetched for another place or zone. It is one
     request with a 10-second timeout. Sync narrates it as one more step line (ADR 0021,
     decision 8), for example `weather  16 days for Chicago, Illinois`.
   - a new `weather` command (no name in the command table collides with it) applies the
     same rule and then prints what is stored. `weather --refresh` fetches regardless
     of age. Every other command reads the database only, so `plan`, `week`, `doctor`
     and the window stay offline. The command table marks `weather` as `network: true`.

2. **The request.** One GET per fetch: the place's latitude and longitude, the nine
   daily variables above, `forecast_days=16`, `temperature_unit=celsius`,
   `wind_speed_unit=ms`, `precipitation_unit=mm`, `timeformat=iso8601`, and the
   timezone of decision 4. The default models stay (`best_match`). Nine variables over
   16 days counts as more than one call under the terms; a fetch every 3 hours plus manual
   refreshes stays far below 10,000 a day. Sunrise and sunset are left out: under the
   fixed offset of the response, their local clock times after a daylight-saving change
   inside the span read an hour off.

3. **Storage is mirror tier.** Two tables, both re-pullable, both deletable at the cost
   of one fetch:
   - `weather_days`: one row per local date (`date` canonical `YYYY-MM-DD`, primary
     key), with `temp_max_c`, `temp_min_c`, `feels_max_c`, `feels_min_c`,
     `precip_mm`, `rain_chance_pct`, `wind_max_ms`, `gust_max_ms` and `weather_code`,
     each nullable. A value the API does not supply is stored as NULL, never 0.
   - `weather_fetch`: one row describing the stored forecast and the last attempt:
     `fetched_at` (UTC epoch of the last successful fetch), the latitude, longitude
     and timezone requested, the grid cell's latitude, longitude and elevation and the
     `utc_offset_seconds` echoed back, the place name, `attempted_at`, and
     `last_error` (`""` after a success).

   A successful fetch replaces both tables' contents in one `Sql.transaction!`, after
   the whole response has decoded. Past dates are not kept: a forecast for a day that
   has passed is not what happened, and keeping it invites reading it that way. A failed
   attempt rewrites only `attempted_at` and `last_error`. Every TEXT column is projected
   through `CAST(... AS TEXT)`, as `tools/blob-safety.sh` requires. No metric reads
   these tables, so weather joins no invalidation story and `metrics_rev` does not move.

4. **The forecast's days are the athlete's days.** When `resolve_time_mode!` resolves a
   timezone (`Zone`), the request names that zone, so a forecast day is the same
   calendar day as `stride week`'s and the window's. Otherwise the request sends `auto`,
   which reads the zone from the coordinates, never the API's default `GMT`: a fixed
   offset cannot be passed as a tz-database name. The zone used is stored, the payload
   says where it came from (`timezone_source`: `config` or `location`), and `doctor`
   keeps reporting the unset or unknown timezone as it does today (`time_ok`,
   `timezone_known`). The fixed offset Open-Meteo applies across a daylight-saving change
   moves that day's boundary by one hour, which shifts no daily maximum or minimum enough
   to matter for planning and is not corrected.

5. **The place is set once, by the athlete, and coarsely.** Three user-settable config
   keys: `weather_lat`, `weather_lon` and `weather_place` (a display name). Two ways
   to set them:
   - `config set weather_lat 41.88` and `config set weather_lon -87.63` directly, the
     key and the value as two arguments like every `config set`, refused outside
     -90..90 and -180..180;
   - `weather place <name>`, which asks the geocoding API for up to five matches,
     prints each with its region and country, stores the first (or the one picked with
     `--pick N`), and prints the stored coordinates.

   Coordinates are rounded to two decimals when written, about 1.1 km north to south,
   and the write echoes the stored value. The models resolve 1 km at best and return
   the centre of a cell that may lie kilometres away, so the rounding loses nothing a
   forecast can resolve, and it keeps the home address out of every request. Nothing is
   inferred from activity GPS. The place and the IP address are what leaves the machine
   with each fetch; no account, token or training data does.

6. **Units follow `units`, on human surfaces only.** The JSON is SI: degrees Celsius,
   millimetres, metres per second, percent. The CLI's human screens and the window
   convert under `units` (imperial: degrees Fahrenheit, inches, mph; metric: degrees
   Celsius, millimetres, km/h), through one rule in `src/core` beside the existing
   distance and pace rules, so both binaries convert alike.

7. **JSON: one `weather` block, on `plan` and on `weather`.** `plan` gains a top-level
   `weather` object; the `weather` command's payload is the same object plus what the
   run did (`fetched`, and `fetch_reason`: `fresh`, `stale`, `refresh`, `no_place`,
   `failed`). The block:
   - `place_known` (`Bool`), `place`, `lat`, `lon`; `timezone` and `timezone_source`;
   - `fetched_known` (`Bool`), `fetched_at`, `stale` (`Bool`, older than 24 hours),
     `matches_config` (`Bool`, false when the stored forecast was fetched for another
     place or zone than the config now names), `last_error`;
   - `days`: one row per date from today through the later of the forecast's last day
     and the last open session inside the 16 days a request asks for, then one row for
     each open session's date after that. A date after that span with no session on it
     has no row, since it has neither a forecast nor a session to read one for, so the
     block grows with the sessions planned rather than with how far ahead the last one
     is. Each row has `date`, `forecast_known` and, when that is false, `absent_reason`:
     `no_place`, `not_fetched`, `not_stored`, `before_forecast` or `beyond_horizon`
     (`core.Weather.absence`), one rule for a session months out and for any other day.
     The values are `temp_max_c`, `temp_min_c`, `feels_max_c`, `feels_min_c`,
     `precip_mm`, `rain_chance_pct`, `wind_max_ms`, `gust_max_ms`, `weather_code` and
     `conditions` (the code in plain words). Every one of them can be a real zero, so
     each group carries its flag, read from the stored NULL: `temp_known`,
     `feels_known`, `precip_known`, `rain_chance_known`, `wind_known`, `code_known`.

   `week` stays as it is: its payload is a bare array, and wrapping it to carry a block
   would be a wrapper change, which bumps `json_schema_version`. `project` stays as it
   is: its series is about load, and the window reads the weather from the database
   rather than through it. `sync` gains a `weather` object (`attempted`, `ok`, `reason`,
   `days`) and `doctor` gains one (`place_known`, `fetched_known`, `fetched_at`,
   `stale`, `matches_config`, `last_error`), each declared in `schemas/v3`, with a new
   `schemas/v3/weather.json`. Adding fields does not bump `json_schema_version`.

8. **One view, one core module.** The view `weather_forecast` in `src/cli/Schema.roc`
   joins `weather_days` to `weather_fetch` and to the place and timezone config rows,
   and states `matches_config`, so the CLI and the window agree on which stored forecast
   counts (ADR 0017). A new `core.Weather` holds what is a rule about a value in hand:
   the WMO code's plain words (Open-Meteo's table, for example 61 "slight rain", 95
   "thunderstorm"), the 24-hour staleness constant, and the one-line reading both
   surfaces print. The engine's `today` filter stays in each binary's query, since
   each resolves today the same documented way.

9. **The window shows it where planning happens, in icons; the CLI and the JSON
   keep words.**
   - The plan view only. Each ladder row is the day, the type chip, the
     session's prescription taking all the width there is, a weather block of
     fixed width, and the status at the right margin. From today on each day's
     first row carries the block: an icon for the sky, the high and low on the
     first line, and the chance of rain and the wind, smaller and fainter, on
     the second, for example `12° / 9° C` over `20% rain · 15 km/h`. Today's
     card carries the same block at its right. Past days of the week have no
     block, and their words run to the status column. The form board's day
     card shows no weather.
   - The icon is Lucide's (ISC licence), one per group of WMO codes: 0 a sun,
     1 and 2 a sun behind a cloud, 3 a cloud, 45 to 48 fog, 51 to 57
     drizzle, 61 to 67 and 80 to 82 rain, 71 to 77 and 85 and 86 snow, 95 to
     99 a thunderstorm. Each ships as a white PNG under `img/weather/`, which
     every launcher seeds into `~/.stride/img/weather/` as it seeds the
     flame, and the window tints it as it draws: sun and partly cloudy gold,
     drizzle and rain the fitness blue, a storm the alarm red, overcast the
     muted ink, fog the faint ink, snow the brightest. A code outside the
     table draws no icon, and its numbers still show. The packages carry
     Lucide's notice beside the fonts' licences.
   - The CLI's screens and the JSON keep the code's plain words
     (`conditions`, `core.Weather.conditions`); an icon is the window's
     reading of the same code, not a new value.
   - A day the forecast does not cover says why in words: `no weather place
     set`, `no forecast fetched yet`, `could not fetch the forecast`, `before
     the forecast starts`, `beyond the forecast`, `no forecast stored for this
     day`, `forecast is for another place`. Which reason applies is
     `core.Weather.absence`, the rule the CLI's `absent_reason` reads too. A
     forecast the window cannot read at all, as on a database no engine has
     migrated, says it could not read the forecast and names `stride sync`,
     rather than drawing nothing. A forecast more than a day old shows its
     numbers and, on today's card, the time it was fetched. The focus row's
     `weather` names what today's block says while the plan view shows it.
   - The window's font atlases carry printable ASCII alone, so the degree sign
     and the middle dot are drawn as marks in a space the text leaves for
     them; nothing else outside ASCII is used, no emoji and no arrows, and
     every new string goes through the label placer and its gate, which fails
     a placed text holding a character the atlases lack.
   - `doctor` prints one line: the place, how many days are stored and when
     they were fetched, or what is missing and the command that sets it.

10. **No training math changes because of weather.** The engine states the forecast in
    numbers and the code's own words, and no verdict such as "too hot": ADR 0012 holds.
    Load, projection and form ignore weather. The coach decides what a hot, wet or
    windy day changes, and `skills/stride/SKILL.md` tells it to read the forecast for
    every day it plans, how to read the flags, and what a wet, windy, hot or cold day
    changes.

11. **A failed fetch never fails anything else.** An offline machine, a timeout, a 400
    or an undecodable body keeps the stored forecast and its `fetched_at`, records the
    reason in `last_error`, and the command carries on. `stride sync` exits as its
    Strava work decides, and reports the weather outcome in its payload and narration
    only. The `weather` command answers its payload with `fetched: false` and exits 0;
    it exits 1 only on an argument it cannot use (a place with no match, a malformed
    coordinate). Every command works with no place set and no forecast stored.

12. **No surface shows a credit line for the data.** Whether and where to
    credit Open-Meteo's data, and GeoNames' place data, is the athlete's
    decision. No screen prints a credit, the window included, and the JSON
    carries no attribution field. Converting units and rounding the place are
    the changes made to the data, and `weather.json`'s description says so.

13. **This amends ADR 0000 §10, narrowly.** Strava stays the one source of training
    evidence. Open-Meteo is context about the world, not about the athlete; it needs no
    account and no credential, and nothing it returns is judgment or human input. The
    rule against vendor-cloud integrations of training data stands.

## Consequences

- The athlete sets a place once; from then on every sync keeps a 16-day forecast and
  the window shows it beside the plan, offline included, with the date it was fetched.
- The coach reads weather from `plan --json`, which it already reads, and can ask for a
  fresh one through the `weather` command.
- A second outbound origin exists in the CLI. Its base is overridable for tests only,
  as Strava's is: `STRIDE_WEATHER_BASE` is honoured only when it names one of the two
  Open-Meteo hosts or loopback, so a typo or a copied command line cannot send the
  athlete's place anywhere else. One override serves both paths, `/v1/forecast` and
  `/v1/search`.
- The use is free and non-commercial for as long as the project is: each copy runs on
  the athlete's own machine, from their own address, with no subscription and no
  advertising, which is what the terms' examples describe. A paid edition or
  advertising would need Open-Meteo's commercial API and its key.
- Two mirror tables, a view and three config keys: a `schema_version`
  bump. New modules need rows in `tools/layer-check.sh`; the new command and its error
  codes join the 1.0 pins.

## Out of scope, for follow-ups

- Weather for past activities, to explain a heat-affected effort. The forecast API's
  `past_days` (up to 92) would fill the current week's past days in the same request at
  no extra call, but a past day's value is the model's analysis rather than a forecast
  and needs its own label; the archive API serves older dates, with a lag of up to five
  days by source.
- Hourly detail (the hour of a session), sunrise and sunset, air quality, and wind
  direction.
- More than one place (travel, a race venue). The tables key on date alone.

## Decisions taken with the athlete

1. **How the place is set:** both `config set weather_lat/weather_lon` and
   `weather place <name>`, and `stride setup` offers the place step after the timezone,
   skippable with Enter.
2. **Whether sync fetches:** yes, when the stored forecast is older than 3 hours; the
   `weather` command fetches on the same rule.
3. **Units:** follow `units`, with no new key.
4. **The week's past days:** left blank; `past_days` belongs to the historical
   follow-up, where its label is designed once.
5. **The window, 2026-12-02:** the plan tab alone, not the form board's day card;
   Lucide icons tinted by the sky, in a block beside each day's session and on
   today's card; the CLI and the JSON keep words.
6. **The credit, 2026-12-02:** no surface shows one (decision 12).

## Implementation sequence

1. **A probe, before anything else.** Decode a daily array holding `null` with the
   builtin JSON decoder on the pinned nightly. ADR 0009 found the encoder cannot emit
   `null`; whether the decoder accepts one decides the decode shape (a typed array, or
   a per-element fallback). Gate: an expect that pins the result.
2. **The CLI, schema, JSON and skill, in one change.** Config keys and their refusals;
   the tables, the view and the `schema_version` bump in `Db.roc`; `core.Weather` and
   the unit rule with expects; a `src/cli` weather module whose request builder and
   response decoder are pure and pinned by expects on a sample response; the `weather`
   command and `weather place`; the sync step; the `plan`, `sync` and `doctor` fields;
   `schemas/v3/weather.json` and the added keys; `docs/commands.md`; SKILL.md and
   `tools/skill-shapes.pins`. The e2e seam: the mock in `tests/E2eMock.roc` serves
   `/v1/forecast` and `/v1/search`, selected by `E2E_*` flags into a good answer with a
   `null` element, a 400 with a reason, an undecodable body and a geocoding miss, plus
   a loopback port nothing listens on for the unreachable case. The offline suite sets
   no place and pins that no fetch is attempted, and sets `STRIDE_WEATHER_BASE` to a dead
   loopback port so a fetch that should not happen fails rather than reaching the
   internet. Pinned behaviour: a failed fetch keeps the stored rows and sync's exit
   status; `matches_config` turns false when the place changes; every absent reason
   appears. No test calls the real API. Gates: `just test`, `roc check`, `just
   fmt-check`, `just e2e-sync`, `just schema-check` on a snapshot HOME, `sh
   tools/skill-shapes.sh`, `sh tools/blob-safety.sh`, `sh tools/command-claims.sh`,
   `just layer-check`, `just issue-claims`.
3. **The window.** The window's `Db` reads `weather_forecast` and renders the empty
   state on a database without it; the plan rows' weather block with its icons,
   today's card and the missing and stale words; the label
   gate covers every new string at every window size in both faces, and pure
   expects pin the code-to-icon map over every code Open-Meteo documents.
   `tools/viz-bus.sh`'s fake home is seeded with forecast rows. Gates: `just
   viz-check`, `just viz-test`, `just viz-bus`, `sh img/make-icons.sh --check`,
   then a live `just viz` run with a capture of the plan view.
4. **Real data, once.** One live fetch by the athlete against a snapshot HOME before the
   decode path is called working: the mock's strings are short enough to live inline,
   so the suite cannot see a heap-string defect in a real response or a real place
   name.
