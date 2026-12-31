# Command reference

One section per command, with the behaviour you need to use it correctly. Closely related subcommands share a section —
`config set` with `config get`, `week` with `week all` — so the count of sections is smaller than the count of commands.
The [README table](../README.md#in-a-terminal) is the index; this is the detail.

`STRIDE_FORMAT=json stride --help` is emitted from `Command.specs`, whose verbs e2e pins against the parser's own list.
That is the authoritative set; this file explains what the commands _mean_.

## Setup (once)

### `stride setup [key=value]`

The whole first run in one command, and it resumes wherever a previous run stopped: it creates the database, guides the
Strava API app (callback domain `localhost`) and stores its client ID and secret, opens the authorize page and receives
the code on a local port (or takes the pasted address), confirms the detected timezone, asks for the units (when the
stored lifting weights show a unit it is offered and Enter stores it; before they do, as on a first run, Enter stores
nothing and the screens follow the weights as they are logged, metric until they show which), offers the weather place,
lists the activities, and proposes the four heart-rate zone bounds from them: the maximum heart rate is the
second-highest of the sessions' maxima, so a strap spike in one session is set aside (setup names the value), and the
bounds come from it as below. The athlete accepts them, or types a threshold or max HR; with no heart-rate data setup
asks for one number. The bounds are 85, 89, 94 and 99 % of threshold HR; a max HR is first turned into an estimated
threshold of 90 % of max, so both inputs give one zone system. Next it asks, for each of running, cycling, rowing on an
erg and swimming the activity list holds, for one recent best effort, in the words `stride tell` takes; Enter skips a
sport and keeps it declined, so a rerun does not ask again, and an answer its relation refuses says why and asks again.
Then it runs the first sync to its end, waiting for Strava's read windows as `stride sync` does, and shows `doctor`.
With `--json` it never prompts or waits: each call reports the next step, whether it needs the athlete at a browser, and
the values it takes, and `stride setup <key>=<value>` supplies one (`client_id`, `client_secret`, `code`, `timezone`,
`threshold_hr`, `max_hr`, or at the efforts step `run_effort`, `ride_effort`, `row_effort` and `swim_effort`, each
taking the effort or `none`). A call with no value runs a step that needs none: the activity list, or one read window of
the first sync, answered with the fetches still `owed` and `resume_at`, the time the next call can continue. At the
zones step `max_hr_proposed` and `zone_bounds_proposed` carry the proposal, accepted with
`stride setup max_hr=<max_hr_proposed>`.

### `stride init`

Creates `~/.stride/db.sqlite` and runs migrations. Idempotent — safe to re-run anytime. `stride setup` does this as its
first step; `init` alone is for a database filled from a Strava export with `stride import`, which needs no Strava
connection.

### `stride auth`

One-time Strava OAuth: prints an authorize URL, you paste back the whole address the browser landed on (or just its
`code=` value). Stores tokens _and_ client credentials in the db — no env vars needed afterward. `stride setup` runs
this step on a first run and skips it once tokens are stored, so `auth` on its own is how an athlete authorizes again,
for example after revoking the app on Strava.

### `stride config`

Lists the names of the keys that hold a value, never a value itself; `config get <key>` reads one. The JSON marks each
key settable or stride's own bookkeeping, and whether it is a secret. That list is what `just schema-check` selects on.

### `stride config set <key> <value>` / `stride config get <key>`

Your numbers: HR zone bounds `hr_z1_max`…`hr_z4_max`, each also per sport with a lowercase suffix (`hr_z2_max_ride`),
`age` (whole years, read by doctor's zone check beside Tanaka's formula), `units` (metric or imperial, in any case;
unset, every human screen reads in the unit the stored lifting weights show when enough of them agree, and metric
otherwise), `strength_log_weight` (`per_hand`, the default, or `total` when you enter a dumbbell pair's combined weight
in Strava's strength log), and either `timezone` (IANA, DST-aware) or `utc_offset_minutes` (fixed) to anchor "today".
`weather_lat` and `weather_lon` (refused outside -90..90 and -180..180, stored rounded to two decimals, and the write
echoes the stored value) and `weather_place`, the name the forecast is shown by, set the weather place;
`stride weather place <name>` sets all three by name. `workout_is_lifting` (`on` or `off`, off unless on) says your
Workout sessions are lifting: on, a Workout with no recorded sets leaves the easy, moderate and hard split, past
sessions included, and its load and label stay as they are. FTP is **not** configured — each sport derives its own from
your power history.

The coach panel's settings are `coach_panel` (`on` or `off`; unset, on when the window finds Claude Code, Codex or
Antigravity, off when it finds none), `coach_agent` (`claude`, `codex`, `agy` or `shell`; unset, whichever agent the
window finds) and `coach_resume` (`on`, the default: every start after the first reopens the coach's last conversation
as it was left and sends it nothing, so the coach waits for you, an update included, whose changed instructions the
agent learns of from the `notice` in stride's next answer; `off`: every start begins a new conversation with a
greeting). docs/viz.md describes each.

### `stride config unset <key>`

Removes a key outright. Reports `removed: false` when the key held no value, so the command is safe to re-run and a
no-op is visible rather than silent. This is the way out for a row the engine no longer reads — `config set <key> ""`
does NOT remove a key (#276); an empty value is refused for every key class.

## Data (daily)

### `stride sync`

Lists new and changed activities, then fetches the streams, strength descriptions, GPS routes, swims' laps and activity
details still missing, and analyzes as they land, so it ends with everything analyzed and prints the form verdict.
Re-lists a rolling 30-day window so edits made on Strava self-heal; a first sync lists the whole history first and
analyzes it before any stream. The detail of each activity of the last 31 days is read for the rating you gave on
Strava's save screen ("How did that activity feel?", 1 to 10, and whether Strava should score the session from it rather
than heart rate), a strength session's with its description; the activity list sends the rating as null, so a detail
stored without one is read again, at most once a day, while the activity is in those 31 days, and a sync never waits a
read window for those re-reads. A rating changed on Strava after it was stored is read only by `stride sync --all`,
except a strength session's of the last 31 days, whose detail every sync reads again with its description. Ratings on
older activities are read only by `stride sync --all`, which reads every detail again: run it once to score a history
you rated on Strava. Every detail read counts against the same read limits as the streams. Paced to the limits Strava
reports in `X-ReadRateLimit-Limit` (documented as 100 a quarter-hour and 1,000 a day; Strava raises them per app on
request; a report past ten times those is held to it), less a margin of five percent and never fewer than five reads,
with its own count of every read, kept in the database across runs and checked before each read so no run passes them,
raised to the usage Strava reports in `X-ReadRateLimit-Usage`: when the 15-minute read window is spent it waits for the
next one, which opens at :00, :15, :30 or :45 past the hour, showing the local time the next batch starts; when the day
is spent it waits for the daily allowance at midnight UTC the same way, with the hours and minutes left. It waits only
while activities it already holds owe streams, descriptions, routes, laps or details; when nothing but the activity list
is owed and the window or the day is spent, it ends at once and names the local time it opens. Ctrl-C stops it, and the
next sync resumes where it stopped. A period still spent when its wait ends (another app on the token spending it) ends
the run after that one wait, naming the situation and the local time the allowance returns. With `--json` it never
waits: it does what the window allows and answers with what is still owed and `resume_at`, the time the next call can
continue. A routine sync owes less than a window and takes seconds. One sync runs on a database at a time: a sync, or
setup's sync step, started while another is running asks Strava for nothing, fails with the error code `sync_running`
and exits 1, and says when the running sync started and the time its hold clears by. A running sync renews its hold on
every read and every half minute of a wait, so a sync that was killed holds the database for at most ten minutes past
its last renewal, after which the next one starts as usual. A sync that went quiet that long and finds another has taken
over stops before its next request with `sync_lock_lost`, everything it fetched stored.

`--all` re-reads the whole Strava history from scratch rather than the last 30 days — rarely needed, and not part of the
daily loop. It is also how activities listed before the indoor flag and workout type were stored gain them.

`STRIDE_API_BASE` is a test seam that points `auth`, `setup` and `sync` at a mock Strava; nobody sets it day to day. It
is honoured only for Strava itself or loopback over http (`localhost`, `127.0.0.1` or `[::1]`, with an optional port and
path). A value naming any other host is refused before anything is sent: the command fails with the error code
`refused_api_base` and exits 1. Unset it. `STRIDE_WEATHER_BASE` is the same seam for the weather fetch, honoured for
Open-Meteo's hosts or loopback; a refused one sends nothing and is reported as a failed fetch.

### `stride weather [--refresh]`

The 16-day daily forecast for your weather place from [Open-Meteo](https://open-meteo.com/) (ADR 0023): high and low,
feels-like, precipitation and its chance, wind and gusts, and the conditions in words. It fetches when the stored
forecast is more than three hours old or was fetched for another place or timezone, `--refresh` fetches regardless, and
then it shows what is stored, in your `units`. The days are counted in your configured timezone, or in the place's own
when none is set. A fetch that fails (offline, a timeout, an error answer) keeps the stored forecast and its fetch time
and says why; the command still exits 0. `stride sync` runs the same fetch after its Strava work and never fails because
of it; `stride plan` and `stride doctor` read the stored forecast and never fetch. One request carries the place's
rounded coordinates and nothing else about you.

### `stride weather place <name> [--pick N]`

Looks a town up by name through Open-Meteo's geocoding, lists up to five matches with their region and country, and
stores the first (or the one `--pick N` names) as `weather_lat`, `weather_lon` and `weather_place`, the coordinates
rounded to two decimals, about 1.1 km. Nothing is fetched until the next `stride sync` or `stride weather`. A name with
no match, a pick past the matches or a failed search stores nothing and exits 1. `stride setup` offers this step after
the timezone, and Enter skips it.

### `stride rate <activity_id|latest> <1-10|none>`

_How hard did it feel?_ Session-RPE (Borg): you are the sensor for strength, HIIT, and yoga. `load = hours × RPE × 10`,
so an hour at RPE 10 = 100, TSS-comparable. For strength-class sports your rating outranks HR; for endurance, measured
power/HR always win. A rating given on Strava's save screen, which `sync` reads, scores the same way
(`load_model: strava_rpe`, where a rating given here reads `session_rpe`), and a rating given here always wins over it.
With Strava's "use perceived exertion" choice on, the Strava rating outranks heart rate for that session; power and pace
keep their place.

An effort is told truly on its own day, so stride asks about today's sessions alone. `stride summary` names each one it
cannot score, or scores on less than a rating says (your usual load for the sport, Strava's relative effort, or a
strength session's heart rate), and asks how hard it was; the coach reads the same list (`ask_effort`) and asks in
conversation. `none` leaves the session unrated and is remembered, so nobody asks about it again; it scores nothing,
keeps a rating the session has, and a rating given later still counts. A session leaves the list when the day ends.

### `stride mark <activity_id> <kind> [--apply-zones]`

_That was a test._ Marks a session the athlete did all-out on purpose, and stores the threshold it yields (ADR 0020).
`ftp20` (20 minutes all-out, × 0.95), `ramp` (75% of the best minute) and `cp3-12` (two-point critical power from
all-out 3- and 12-minute efforts) set a power threshold for the session's sport family, any family with a measured power
stream. A rower tests with `ftp20` on an erg row: an all-out 20 minutes, or a 6,000 m that lasts at least 20 minutes; a
shorter row is refused with `test_needs_power`, and there is no 2,000 m kind, since no single published factor turns
2,000 m power into a threshold (ADR 0020). `css` (an all-out 400 m and a separate all-out 200 m, swim only; refused with
`test_implausible` when the 200 m is no faster per metre or the result is past the 400 m world record's speed) and `5k`
/ `3k` (run only; the trial carried to an hour by Riegel's equation, ADR 0032) set a threshold speed for the session's
sport type. `tt30` (the best 20-minute heart rate of a 30-minute time trial, any sport) measures a lactate-threshold
heart rate. A test sets its population's threshold from its own date for 90 days, whenever it is higher than the 60-day
derivation; the newest test wins, and past 90 days the derivation alone returns. `--apply-zones` (tt30 only) writes
`hr_z1_max..hr_z4_max` for every sport type in the session's family from Friel's percentages of LTHR (85, 89, 94, 99).
One test per session: marking it again with another kind replaces it. Run `stride analyze` afterwards; it rescores
exactly the sessions the test moves. `summary`, `zones`, `power-curve` and `pace-curve` say when a test, not the
derivation, sets the threshold.

### `stride unmark <activity_id>`

Unmarks a threshold test. The next `stride analyze` scores the sessions it covered against the derivation again.

### `stride tell <sport> <effort|none> [--date=YYYY-MM-DD] [--open-water]`

_My best recent effort was this._ Keeps one recent best effort per sport in the athlete's own words, and the threshold
it sets through a published relation (ADR 0032): a run's distance and time from 1.5 km to a half marathon
(`run 5k/25:00`, Riegel's equation carried to an hour), a ride's 20-minute or hour's average power from a power meter
(`ride 20min/210W`, the relation `ftp20` reads), an erg piece of 20 minutes or more by its distance and time or by the
monitor's average watts (`row 5000m/21:40`, `row 20min/180W`, through Concept2's formula and cycling's 0.95, for which
no rowing study was found), and a swim's all-out 400 and 200 (`swim 400m/8:10,200m/3:50`, or in yards, critical swim
speed). `--date` is the day the effort was made, today when left out; `--open-water` says a swim's times were swum in
open water, so they set the open-water swims' threshold and not the pool's. `none` keeps that the athlete has no such
effort, so `stride setup` does not ask again. Telling a sport again replaces what was kept for it.

The told threshold scores the sessions of its population that no marked test and no derivation heart rate judged sets,
from 60 days before its date to 90 days after. It outranks an unjudged derivation, one whose window holds bests heart
rate judged none of (an athlete with no strap who trains easy derives a threshold from easy sessions), unless that
derivation stands above it. It stands until the first session of its population on or after its date proves more: one
scored against a marked test or a derivation heart rate judged, faster or slower, or against an unjudged derivation
above the told threshold. From that day it scores nothing more, and it does not come back. A load it scored reads medium
confidence, and every surface that shows the threshold names its source `self_reported`. An athlete who told nothing
keeps an unjudged derivation, which every surface names `unjudged`, with what settles it beside it (heart rate on one
hard session, a marked test, or a best effort told to stride), and setup still asks for an effort in that sport. Words
in no sport's form are refused with `bad_effort`; an effort outside its relation's range (a run under 1.5 km or 3.5
minutes or past a half marathon, a ride of any other duration, an erg piece under 20 minutes, a single swim time, other
swim distances) with `effort_out_of_range`; and a time past the world record, or a 200 no faster per length than the
400, with `effort_implausible`. Run `stride analyze` afterwards.

### `stride untell <sport>`

Forgets the told effort, or the declination, kept for a sport. The next `stride analyze` scores its sessions as before
it was told.

### `stride import <zip|dir>`

Loads a **Strava account export** (the ZIP from Settings → My Account → Download or Delete Your Account) —
**no API credentials or subscription needed**. Summary-level data only, so zone breakdowns stay honestly absent;
re-import is idempotent. English-language exports only. It needs the database `stride init` creates. While no Strava
account is connected, nothing counts the export's sessions as waiting on Strava: a threshold row reads `export_only`
with its `exported` count and names the told effort that sets the threshold, doctor's SYNC area and `strava_connected`
say a Strava export carries no second-by-second data, and unset zones are offered `stride setup max_hr=<bpm>` first.

### `stride strength import <file|->`

Stores a strength workout's sets from the JSON **Strava's MCP connector** returns (`get_strength_workout_details`).
Strava's app keeps each exercise, set, weight and rep count as structured data, but its public API does not return them,
so `sync` cannot fetch them; a coach with the connector fetches the JSON and hands it over as a file, or on stdin with
`-`. The input is a list of workout objects or one on its own, each `{ activity_id, exercise_sets: [...] }`;
`activity_id` may be a string of digits or a bare number, and a `null` field reads as absent. Each workout is decoded on
its own, stored against its activity exactly as the connector wrote it (a re-import replaces it), and parsed into set
rows straight away, so `stride strength` shows it without an `analyze`. Consecutive identical sets fold into one row,
weights are stored per hand as entered (pounds converted to kg; under `strength_log_weight total` a pair's weight is
halved: an exercise naming a dumbbell or double kettlebell is halved, one naming a barbell, machine, cable or similar
one-piece implement or a deadlift, squat, leg press, pulldown or hip thrust is kept whole, and any other name is treated
as a dumbbell move and halved), and a set with no weight is kept at 0 kg. A pasted `/side` weight is stored per hand
too, so the same dumbbells read the same from either source. A bodyweight exercise (push up, pull up, chin up, dip,
plank, sit up, crunch, burpee and similar, matched by name with case, spacing, hyphens and a trailing plural ignored,
alone or with `Assisted` or `Negative` at the very front, so `Assisted Chin-Up` is one and `Weighted Pull Up` and
`Band Assisted Pull Up` are not) keeps its sets and reps but counts 0 kg toward tonnage, because the connector's log can
carry the athlete's own body weight on those moves; each such set that carried a weight is listed in the workout's
`zeroed` entries with the weight recorded, and the stored log keeps that weight. In `stride strength` such an exercise
progresses in reps rather than kilograms. For an activity that has both a stored log and a pasted description, the log
is what gets parsed.

Nothing is left out silently. A set that cannot become a row is listed in its workout's `dropped` entries with its
position and reason: `no_exercise_name`, `no_reps` (neither a rep count nor a duration), `bad_reps` (not a positive
whole number, such as `8-10` or `0`), `bad_duration` (a duration-only set whose duration is not text, names no unit,
such as a bare `60`, does not parse, or is not positive), `unknown_weight_unit` (no kg/lb/lbs, such as `44 stone` or a
bare `20`) or `bad_weight` (a number that does not parse, such as `20,5 kg`, or a negative one). A workout that cannot
be placed is reported as skipped with its reason, and the rest of the batch still lands: `undecodable_workout` (not a
workout object the import can read), `bad_activity_id`, `duplicate_activity` (an earlier workout in the same input was
already stored for the same activity; one skipped for another reason claims nothing), `unknown_activity` (sync first),
`not_strength` (the activity is not a strength session), `no_sets` (an empty `exercise_sets`), or `no_usable_sets`
(every set was dropped, each listed). Only a file that cannot be read (`unreadable_file`) or input that is not a JSON
object or list (`bad_json`, naming what it found) fails the command.

### `stride analyze`

Computes metrics for new (or invalidated) activities — load (TSS from power, pace or heart rate, load from your rating
of the session, or Strava's relative effort when there is nothing else), time-in-zone, normalized power — to its fixed
point, then rebuilds the daily fitness/fatigue/form series through today. Prints how many distinct activities it scored,
each counted once however many passes rescored it, plus a one-line form verdict. `stride sync` runs it after every
batch, so it is the command for a recompute without a sync, after a zone or rating change. Its payload carries
`fitness_start`, where fitness and fatigue started, as `summary` gives it; while a seeded start still moves today's
numbers (under 90 days of history) the human screen says so under the verdict.

## Reading your training

Each answers a different question.

### `stride summary`

_Where do I stand today?_ It leads with the last 7 days in one sentence (sessions, hours, the easy share, fitness and
its change, form), the next planned session, and a line for each threshold that is not set saying why and what sets one;
while no threshold is set, it adds what easy training shows (the work share, efficiency, durability and the zone check,
as `doctor` names them). Then form after today's training (with verdict) and fitness and fatigue per sport family, the
fitness ramp over 7 days and averaged a week over 28 days (`ramp_7d`, `ramp_28d_avg`; the second reads as a fast build
past 7 a week, ADR 0031), 7-day and 28-day zone mix + polarization, your derived FTP and the 20-min best behind it, date
of your last hard session, per-sport breakdown. Polarization (the easy/moderate/hard shares here, in `compare`, `season`
and the window's zones caps) leaves out weight training, yoga and pilates, and a workout that has recorded sets, because
wrist HR during lifting reads as easy time; a workout with no sets, such as a class worked by heart rate, counts unless
`workout_is_lifting` is on. Each session is split by its heart-rate zones (easy Z1-Z2, moderate Z3, hard Z4-Z5, per
sport where set) when it has a usable heart-rate stream, and by its power or pace otherwise (ADR 0025). A run split by
pace reads its pace held over 30 samples and counts a hard second only inside a stretch at least that long: on a GPS
recording sampled every 1 to 3 s, a 30 s mean moves about 7% with each 7 m distance step. A run without a usable
heart-rate stream also counts a short rep hard, such as a 25 s hill repeat or a stride: 15 s or more above the hard
line, clearing it by more than a 7 m step over its length, with 30 s of easy running either side; a run with heart rate
keeps the hold alone, its heart rate judging its short efforts. A window of lifting alone reports no shares
(`polarization_known: false`) rather than 0%. A session split by power or pace against a threshold that heart rate
judged none of the bests behind, which no marked test or told effort sets (`unjudged`), holds no class: such a threshold
may be the easy output it was derived from, so the shares here, in `compare`, `review`, `season` and the window leave
the session out and count it in `split_unjudged_sessions` and `split_unjudged_s`, with its sport type in
`split_unjudged_sports` (the screen names those sports: "no hard rowing effort"), a window holding nothing else reports
no shares, the session is no hard session, and `activities`, `plan` and `activity` mark it `split_unjudged` (ADR 0025,
update of 2026-12-26). It is no hard day either: `hard_days`' `unjudged_d14` and `unjudged_d28` count such sessions, and
while they are above 0 the hard-day counts are a floor. The zone mix and the hard-session date still include every
session; `compare`'s hard minutes sit beside its easy share and cover the same sessions. With endurance time but no hard
session in 28 days and no threshold set (`easy_only`), the 28-day block writes what easy training shows where a missing
zone 5 would read as a gap; while heart rate split sessions under zones built from one untested number, an age formula
or one heart rate given at setup, read sport by sport as analyze split them (`zones_estimated`, `zones_estimate`), it
names the easy/moderate boundary an estimate under the polarization line, and which sports' boundary when not every
one's, or the zone 2 ceiling alone when zones 3 and 4 were set by hand over it (`zones_estimate.partial`).

The verdict reads form into the bands Joe Friel and Andrew Simmons publish for TrainingPeaks (ADR 0030), at the tenth it
prints, each named as a state and none as an instruction (ADR 0012): below -30 "very high fatigue, beyond a usual
training block" (`form_state` `high_modeled_fatigue`), -30 to -10 "fatigue typical of a training block"
(`modeled_fatigue_building`), -10 to +10 "balanced" (`balanced`), above +10 and below +15 "fresh" (`fresh`), +15 to +25
"fresh, as after a taper" (`very_fresh`) and above +25 "fresh for long enough that fitness is falling"
(`fitness_falling`). `form_band_days` counts the days form has held its band. The window's form chip names the same band
in shorter words.

Fitness and fatigue per sport family (`family_fitness`, rows `{family, ctl, atl, last_date}`, fittest first) are the
same 42-day and 7-day load averages as the overall fitness and fatigue, walked over one family's own load alone, the
families `load` reports for the same day. It lists every family with load in the last 90 days, beside the last day that
family carried load, so a large riding fitness cannot hide a small running one. The families with no load in those 90
days are summed in `earlier_sports` (`{known, ctl, atl}`, `known` false with zeros when no family is left out), so the
families and `earlier_sports` sum to `ctl` and `atl`. Fitness built in one sport carries over to another only in part,
and no published conversion between sports' loads exists (ADR 0026), so the families are shown side by side and never
weighted into one another. The screen writes `fitness by sport` and `fatigue by sport` under the overall line, the
earlier sports last while either of their readings is above 0.0, and writes neither when the split has one part, as for
an athlete of one sport. Form stays overall only: a family's fitness less its fatigue is only its share of `tsb` and
does not say how ready the athlete is for that sport, so no family and no screen carries a form of its own (ADR 0030).
The overall `ctl`, `atl` and `tsb` are the combined series', unchanged.

Fitness and fatigue need a value for the day before the history, and `fitness_start`
(`{start, first_date, opening_date, seed, early_load, late_load}`) names the one used (ADR 0029). The opening is the
four weeks from `opening_date`, the first day that carries load, so an unscored first session does not read as an empty
week; the walk itself starts on `first_date`. A history whose opening four weeks carry steady load, both fortnights
carrying load and the first at least two thirds of the second's, starts both from the mean daily load of the opening's
lighter fortnight, the load held across the whole opening (`start: "seeded"`, the load in `seed`), Coggan's starting
fitness taken from the history itself, so its first weeks read neither as a fatigue debt nor as a ramp. That holds for
an athlete who trained before the history and for a beginner whose first sessions are as long as her later ones alike:
the load cannot tell them apart, so a steady opening is seeded and the seed is labelled. Only a history that ramps up
from nothing, or whose opening holds load in one fortnight only, starts both at zero (`zero_rising`). A history under
four weeks long starts at zero until it can be read (`zero_pending`), and `ctl_warming_up` is true then; `zero_unjudged`
marks a series built before stride judged its start, which the next `stride analyze` judges. `early_load` and
`late_load` are the opening's two fortnights the judgment read. While the start still moves the numbers (the first 90
days), the human screen says where fitness started. The families start from their own share of a seeded start, so they
still sum to the overall fitness.

A session with no load (no heart rate, rating, or threshold for its power or pace to score it from, and too few measured
sessions of its sport before it to fill its load from) is unscored, never a 0: each window and each sport in the 28-day
mix counts its unscored sessions apart (`unscored_sessions`, and per sport `unscored_reason_code`, the code `activity`
gives one session), the load beside them sums the scored ones only, a sport none of whose sessions was scored is named
beside fitness by sport as unscored, and the mix says why and that `stride rate <id> <1-10>` scores one from your
rating. A session the fill scored at your median load per hour for its sport (`imputed`, a swim or a run with no
threshold pace included) is an estimate: each window counts such sessions and the load they carry (`imputed_sessions`,
`imputed_load`), each sport its own (`imputed_sessions`), the 28-day load line says how much of it is estimated, and the
mix names the rating, and for a swim or a run the threshold pace, that scores one from the session itself. A sport that
records no distance shows none, and a window with no heart-rate stream says what records one.

Each window's `load_coverage` (and `form_coverage_90d`, the 90 days fitness and fatigue are mostly made of) says what
its load was scored from. `high_pct`, `medium_pct` and `low_pct` share out the load and sum to 100, `known` false when
the window holds no load: high is power, or pace on a run, a row or a swim, against a threshold neither told nor
unjudged; medium heart rate on an endurance session, a rating, or power or pace scored against a told or an unjudged
threshold; low relative effort, your median, a lift scored on heart rate (scaled by your ratings or alone), an erg's
watts on an unverified scale, pace read against the other setting's threshold, or pace on any other sport, whose speed
follows the ground or the wind as much as the effort. An unscored session carries no load to share out, so the same
block counts every session and its moving time in seconds (`sessions`, `moving_time`) and each tier's (`high`, `medium`,
`low`, `unscored`, each `{sessions, moving_time}`, adding up to the totals), with the sessions the fill estimated
counted again in `estimated`, a part of `low`, as `imputed_sessions` counts them beside `unscored_sessions`. The 28-day
block prints the load shares on the confidence line and, when a session went unscored, a line with how many sessions and
hours carry no load.

### `stride activities [n] [sport]`

_What did each session actually contain?_ Last _n_ sessions (default 30), optionally filtered by sport family (human
words widen, in any case: `bike` = Ride/VirtualRide/GravelRide/MountainBikeRide, `run` = Run/VirtualRun/TrailRun,
`row` = Rowing/VirtualRow, `swim` = Swim/OpenWaterSwim, `walk` or `hike` = Walk/Hike, `strength` =
WeightTraining/Workout; e-bikes excluded; other sport_types filter exactly) (`activities 10 rowing`). Per session: load,
intensity vs FTP, and minutes actually spent hard — in HR Z4+Z5 where heart rate covers the session, else against the
sport's threshold by _power_ or by the _pace_ split (ADR 0025). A session with neither shows `-` for its hard minutes,
and `hard_known` is false. A session split against a threshold heart rate judged none of the bests behind shows `?`,
with `split_unjudged` true and `hard_known` false.

### `stride top <metric> [n] [sport]`

_What were my best sessions?_ Ranks activities (default top 10) by a metric — `hr`, `load`, `power`, `intensity`,
`distance`, `time`, or `output` (kJ) — optionally filtered by sport (`top load 5 ride`). The leaderboard to
`activities`' timeline. A sport whose sessions all carry no load says why and what scores one.

### `stride doctor`

_Can I trust my data?_ It opens with six areas, each with a state (sound, check or problem), what it found and an arrow
to what fixes or sets it: DATA (whether every activity is dated and scored; sessions that wait to be scored again,
because something they were scored with changed: a threshold, the zones, the recording or its rating, or stride itself
after an update, keep their load, a note with what scores them again rather than a fault, `stride analyze`, which the
window says as its U only while a Strava account is connected, since `stride sync` refuses without one; a config analyze
cannot read, as an item with what is wrong and the command that fixes it as its step, while zones not set at all are
named under ZONES alone; and sessions never scored are named under SCORING), SCORING (how many sessions and hours of the
history are scored, unless every session is, with the sessions never scored and what scores them, `stride analyze`, or,
while analyze refuses, the zones under ZONES when none is set and DATA's config item when the config cannot be read,
which marks the area for attention, and how many sessions wait to be scored again; one item per reason sessions are
unscored, valued in sessions and hours, its `reason_code` the `unscored_reason_code` `activity` gives,
`too_few_measured` among them for a session, a swim or a run with no threshold pace included, whose 90 days before it
hold fewer than 5 measured sessions of its sport to fill its load from; an `estimated` item, `reason_code` `imputed`,
counting the sessions the fill scored at your median for their sport, with what scores one from the session itself; and
whether unrated lifts are scaled by your ratings or scored on heart rate alone), SYNC, THRESHOLDS (one row per sport,
then one per sport trained in the 60 days that no threshold scores, such as walking or a class, valued `none to set`
with how its sessions were scored, and for a threshold that is not set, why not, from the same counts the derivation
reads, and the effort or the `stride mark` that sets one; a threshold that is set from bests heart rate judged none of
carries `reason_code` `unjudged` beside what settles it, and marks the area for attention; a set threshold a new test is
due for (`test_due` on its row, below) carries `reason_code` `test_due`, reads `test due:` and the row's
`test_due_reason`, gives what sets a new one as its next step, and marks the area for attention; swimming's row is
critical swim speed, counted from its hard 400 m and 200 m efforts and read from one swim's own pair when one passes,
else from the fastest of each, a 400 m too slow beside its 200 m for two all-out swims refused (`not_all_out`); a family
whose pace splits by setting has a pace row per pace population, the same populations analyze scores each session
against: its default setting's always (road runs alone for `running`, pool swims for `swimming`), and each other the
window holds (`treadmill running`, treadmill and virtual runs together; `trail running`; `open water swimming`), each
with its `setting`, since a belt's or open water's pace never sets or reads the other setting's threshold, and a row
whose own sessions are all at the other setting says so with `reason_code` `other_setting`, counting them as
`other_setting_sessions`; a sport whose sessions of 20 minutes or more are recorded with samples a median of more than
30 s apart, too sparse for a best, says so with `reason_code` `too_sparse`, swimming among them when its open-water
swims are too sparse to time an effort over, while a pool swim, whose stream steps by a length, is never counted; a
running window no heart rate judged, whose fastest 20 minutes stand less than 1.2 times above a quarter of its runs that
are not run/walks (`quartile_best`, read against `contrast_best`) as easy runs alone do, says so with `no_hard_pace`,
and its runs left with neither a threshold nor heart rate, a rating or relative effort, and with fewer than 5 measured
runs in the 90 days before each to fill from, are counted as `runs_without_threshold` (`activity`'s
`unscored_reason_code: too_few_measured`), which `stride rate <id> <1-10>` scores on session-RPE; each row's
`best_span_s` is the moving seconds its highest best covers, more than 1200 for a pace best read between a sparse
recording's samples), ZONES (the highest heart rate you have recorded against the maximum your zones imply, and where
the zones came from: a test, a setting, one heart rate at setup, or Tanaka's age formula, 208 - 0.7 x age, from config
`age`; zones the config holds and analyze cannot read are said as unreadable, `reason_code` `zones_unreadable`, pointing
at DATA's config item) and EASY WORK (for an athlete who began the 90 days with no threshold, the share of each session
spent working, the earlier half against the later, or why it is not known and, in `markers.work_share.next`, the
sessions that would measure it; power or speed per heartbeat on steady sessions over 90 days, and heart-rate drift on
the longest steady session whose second half held its first half's output within 5%, both read after the session's first
10 minutes, its warm-up, since drift read across a change of output or a rising heart rate measures that change; with
none, the reason each is absent as a `reason_code`, which when no ride, run, row or swim carries heart rate and power or
speed names what the steady sessions do carry: `sport_not_read` for walks and hikes, which neither marker reads because
a walk's cost a metre follows its pace and grade more than fitness, `no_output` for sessions with heart rate and no
power or speed, `no_hr`, `no_sessions`, or `split_unjudged` when the window's sessions of 20 minutes or more were all
split against a threshold heart rate judged none of the bests behind, so whether any was steady is not known), then one
verdict sentence, which names how many sessions wait to be scored again and what scores them while any do, as every
session does after an update that changes how stride scores; `--json` carries them as `areas`, each with its `state`,
and `verdict`, with the rows and markers behind them as `thresholds` and `markers`, which `summary` carries too; each
threshold row carries `test_due`, `test_due_code` and `test_due_reason`, whether a new test is due for it over the last
90 days and why, the answer `power-curve` and `pace-curve` give for their sport. The details below them are: Coverage
(HR/power/streams/ratings), how many activities carry each Strava field sync stores for scoring fixes still to come (the
indoor flag, the power-meter flag and the workout type from the activity list, which `--all` fills for history; the
moving flag, grade and cadence in streams fetched from now on), how each activity was scored and the
**measured-vs-estimated confidence split** (high is power, or pace on a run, a row or a swim, scored against a threshold
neither told nor unjudged; against one of those it is medium, and pace on any other sport is low), coverage: of every
session and hour, unscored ones included, how many are scored, and the hours in each tier, in all and for each sport
family, the most hours first (the JSON's `coverage`, `total` and `families`, each with `sessions` and `moving_time` in
seconds and `high`, `medium`, `low`, `estimated` and `unscored` as `{sessions, moving_time}`, `estimated` a part of
`low`; a session not yet analyzed counts as unscored here), each sport family's heart-rate, relative-effort and rating
load as a share of its power or pace load on the sessions scored on power or pace that carry the other signal too, each
with its session count and read only from 10 such sessions or more, or a sentence saying too few sessions carry two
signals (the JSON's `rung_ratios`: a ratio is the summed load on the other signal over the summed power or pace load of
the same sessions, over the whole history; a session filled from the athlete's median, `imputed`, carries no signal and
is never counted), config gaps (HR zones), streams and GPS routes still pending, strength sessions of the last 30 days
with no sets yet (by id, so they can be imported), the active time anchor, and how close the projection's forecast has
been (the check `stride project` reports). A weather line names the place, how many forecast days are stored and when
they were fetched, or what is missing and the command that sets it. For an athlete with a ride on record, a ride FTP
line and a ride critical power line give the FTP in force and CP and W′ as `tte` fits them today, or why there are none
and what would set them (the JSON's `ride_cp`, with `fit_status` and `fit_reason` as `power-curve` publishes them, and
`sessions`, the rides on record); an athlete who never rides gets neither line. A units line names the unit system every
human screen reads in and what decided it, which the JSON carries as `units` and `units_source` (`config`,
`inferred_from_weights` or `default`), with `units_default_reason_code` saying why a default holds (no weights, or
weights too few or too mixed to tell) and `units_unread_config` naming a stored value that reads as neither system.
Every gap says what, why, and the fix. The payload carries `fitness_start` as `summary` gives it, and the details print
where fitness and fatigue started, whatever the history's length: seeded and from what, or zero and why.

### `stride zones`

_What are my zones?_ The heart-rate zones in force (the global ceilings every sport without zones of its own is split
by, `hr_zones`), then the 7 Coggan/Peloton power zones as watt ranges derived from your cycling FTP (they shift when FTP
changes), the targets you'd set on a Power Zone ride. With no FTP, `ftp_known` is false and `power_reason_code` and
`power_reason` say why and what sets one, as `doctor`'s cycling row does; an athlete with no cycling session in the 60
days is told only that power zones come from a cycling FTP. Only with no FTP and either no heart-rate zones or no
activity on record does it refuse (`no_power_data` or `no_threshold`).

### `stride viz`

_How do I steer the window?_ The desktop window's self-published capabilities — protocol, view numbers and names, the
directive fields with what each accepts, and the staleness window — served from the database the window wrote them to at
its last launch. This is the discovery source for steering (the window's own claim about itself, never a doc's copy); an
install where the window has never run answers with the `no_viz_capabilities` code rather than guessing. Beside them it
serves `focus`, what the athlete has on screen with its liveness, including `pane`, the side with the keyboard while the
coach panel is open (`coach` or `views`, empty while it is closed), `week`, the Monday of the week picked on the weeks
tab, `place` and `places`, the place the map is open on and every place its routes gather in, each as the map's row
writes it (`Lakeside 4, Dec 14`), while a map mode shows two places or more, `lift`, the lift open on the lifts tab as
the athlete logged it, `demo`, what its stage shows (`exercise`, the catalogue exercise the body does, `mistake` and
`form`, the mistake in view by its label and wrong or right, `muscle`, the muscle shown alone, and `why`, why no
movement shows), and `setting`, the settings view's selected row as `key=value` with what became of its last write from
the window (`units=imperial saved, was metric`, or `refused` with the engine's message; never a stored credential), and
`history`, the last ten directives with their status, so a coach that steered the views reads whether its directive
applied and that the keyboard stayed with it. While the coach panel is open the window answers a directive within a
second. The bus itself is documented in [viz.md](viz.md).

### `stride viz show <field=value>... [--wait]`

_Put the window on what we are talking about._ Writes one directive, one row of the window's bus, from `field=value`
words in any order: `view=`, `range=`, `cursor_day=`, `trace_day=`, `ghost_day=`, `trace_id=`, `ghost_id=`, `family=`,
`layers=`, `capture=`, `pane=`, `setting=`, `place=`, `map_id=`, `lift=`, `mistake=`, `form=`, `muscle=` and
`exercise=`, each at most once, with the meanings `stride viz` publishes for its fields
(`stride viz show view=2 trace_id=20355183143`, `stride viz show view=15 setting=units=imperial`,
`stride viz show place=1`, `stride viz show lift="Goblet Squat"`). `exercise=` opens an exercise of the library by its
id (`stride exercises` gives it), logged or not, on the lifts tab; an id the library lacks, or `lift=` beside it, is
refused before the write. A lift is named as the athlete logged it, case aside, and opens the lifts tab on it when no
view is named; a name no logged lift reads as is refused before the write, naming up to three logged lifts whose names
hold it. `mistake=` shows one of the open lift's mistakes on its 3D body, by its label or id as the demo catalogue has
it, in the form `form=` names (`wrong`, the default, or `right`), and `muscle=` shows one of its muscles alone
(`stride viz show lift="Goblet Squat" mistake=knees form=right`); the window judges both against the lift's movement and
answers a lift with no movement, or a mistake or muscle it does not have, as a refusal naming the ones it has, which
`--wait` returns; a first request waits, unapplied, while the window reads its movement library; while the lift's
movement is still opening the answer is `applied_partial`, saying it is taken and shown once the movement opens, and
`focus.demo` then names it or why it cannot show. A form with no mistake is refused before the write, and so is any
field the running window did not publish, with the words to reopen Stride. Every value is bound, and every value the
window would refuse by its form is refused before the write as `bad_directive`, naming the field and its vocabulary: a
view the window did not publish, a range other than 30, 60 or 90, a day that is not a date (`ghost_day=none` dismisses
the ghost), an id that is not a whole number, a family, layers, capture or pane outside the window's words, a setting
the settings view does not show or write (every credential among them), a lift not on record, an unknown field, a field
given twice, and no field at all. A database the window has never published its views to answers `no_viz_capabilities`,
and nothing is written. The payload is the row's `id`, its `status`, each field as written (-1 or empty when not given),
and `window_live`, whether a window's focus row was live. With `--wait` and a live window it reads the row until the
window closes it, for `wait_seconds` at most, and answers with the window's `status`, `error` and a capture's `result`;
with no live window it answers at once, since the row waits up to the bus's staleness for a window to start. The human
screen is one line.

### `stride viz picks [file|-]`

_Show the athlete what I picked._ Stores the coach's picks for an ask in place of the last set, in the bus's
coordination tables, so the window and the coach read the same set; with no file it reads the last set back. The picks
come as JSON,
`{"asked": "<the athlete's words>", "left_out": "<what was left out and why, or empty>", "picks": [{"id": "<exercise id>", "reason": "<why>"}]}`,
from a file the coach wrote or from stdin (`-`), never through a shell's words, so the athlete's sentence is stored as
text. The picks are the coach's (ADR 0012): Stride checks only that there are three to five, each an exercise of the
library named once by its id with a reason of at most 110 characters, or none with `left_out` saying why, and that
`left_out` fits in 110 characters; anything else is refused with `bad_picks`, a sentence saying what to fix, and nothing
stored. A `left_out` that starts with `left out:` is stored without it, since the lifts tab writes those words. The
payload names the set (`asked`, `asked_on`, the athlete's local day, `left_out`, `picks` with each one's `ord`, `id`,
`name` and `reason`) and what was done for the window, `shown_code`: `steered`, with the directive in `directive_id`,
opens the lifts tab on the first pick; `no_window` means no window is running, and the tab shows the set when it opens;
`window_too_old` means the running window cannot show picks; `no_picks` means the set holds none. A read answers
`known: false` before any set was stored.

### `stride reps [date]`

_Am I riding the same workout harder?_ One level below `progress`: the anchor session's detected interval blocks beside
the same-shaped blocks of earlier sessions — per-rep watts, the within-session fade, and the first-to-last HR rise.
Comparability is stated in the payload rather than assumed: same sport family, same rep count, same rep-duration band,
same signal, never later than the anchor. Each row also reports its OWN rep spread, because whether an uneven session
counts as "the same workout" is a judgment stride leaves to you. A session whose blocks vary too much to be one repeated
shape is refused as an anchor rather than compared against.

### `stride progress [date] [asc|desc]`

_Am I improving on this workout?_ Every past instance of a workout, compared with a **sport-aware lens** — Efficiency
Factor (NP ÷ HR) for power rides, speed ÷ HR for distance sports, RPE for rated strength/HIIT — with a trend verdict and
last-vs-best.

A session with detected interval structure is grouped by SHAPE — reps' mate predicate plus its anchor uniformity gate —
so the trend finds the workout under any class name and excludes different workouts sharing one. Sessions without
structure, or too irregular to be one repeated shape, group by name instead.

Name-side matching: exact-named workouts compare every instance. Auto-named sessions
(Morning/Lunch/Afternoon/Evening/Night, any sport) compare only within ±10% of the anchor distance, and an auto-named
anchor with no distance recorded shows alone.

Bare `progress` uses your latest session. Sessions list oldest-first (`asc`, the default) so the trend reads left to
right; `desc` puts the newest first when you only want the last few. The verdict is computed chronologically either way.

### `stride load [days]`

_Is my training working over time?_ Daily fitness/fatigue/form rows for windows ≤14 days; Monday-aligned
**weekly rollups** (sessions, load, fitness trend) for longer windows (default 90). Ends with today's form verdict.
Every form it prints is after that day's training (ADR 0030). A week's sessions are counted from the sessions
themselves, and an unscored session (no load to add) is named beside the load, `unscored` when the week held nothing
else, never a 0; each JSON day carries `sessions` and `unscored_sessions`. A day or week holding sessions scored at your
own median for the sport (no power, heart rate, rating or relative effort of their own) says how much of its load they
carry (`imputed_sessions` and `imputed_load` on each JSON day), and a line under the table says how much of the load
shown is estimated and, once that share is large enough to matter, what scores one from the session itself:
`stride rate <id> <1-10>`, or a threshold pace for a swim or a run. The rollup is a _rendering_ — `--json` is always the
daily series. Each JSON row also carries `families`, fitness and fatigue per sport family: the same recurrence run over
one family's own load and its whole history, so a day's family values are the same whatever window was asked for. A
family is listed only when it has load inside the window, and only from its first loaded day, so a missing family is
absent rather than a zero series that reads as detraining. The families with no load inside the window are summed in
each row's `earlier_sports` (`{known, ctl, atl}`, as `summary` gives it), so on every day the families and
`earlier_sports` sum to the day's `ctl` and `atl`, whatever the window's length. Above the verdict, the screen writes
today's `fitness by sport` and `fatigue by sport`, fittest first with the earlier sports last, as `summary` does, and
neither for a split of one part. Form stays the combined series' alone: no family and no line carries one (ADR 0030).
Every row carries `fitness_start_code`, the start code of the series it belongs to, so a row whose fitness and fatigue
hold a seed says so; while the window reaches into the first 90 days of a seeded history, a line under the table names
the seed.

### `stride compare [7d|28d]`

_Is this period better than the last?_ The last rolling window (7 or 28 days) beside the one before it — load, sessions,
hard minutes, easy %, and end-of-window fitness — with signed deltas and a ramp/fitness verdict. A window holding an
unscored session has no load total to compare (`unscored_sessions` in each block): the load cell counts it apart, the
delta is `-`, and the verdict draws no load trend, naming the unscored sessions and `stride rate <id> <1-10>`. A window
holding sessions scored at your own median for the sport says under the verdict how much of its load they carry
(`imputed_sessions` and `imputed_load` in each block), and, once that share is large enough to matter, what scores one
from the session itself. The payload carries `fitness_start` as `summary` gives it, and while the prior window's closing
fitness lies within the first 90 days of a seeded history, a line under the screen names the seed.

### `stride review [week|YYYY-MM-DD]`

_How did the week go?_ One Monday-to-Sunday week in one call, across every sport: each planned session with how it went
on its own target (the fields `complete` reports), the activities no session claims, planned beside actual load per day,
the easy/moderate/hard split and the hard days, a row per sport family, strength sessions with and without sets or a
rating, and fitness at both ends of the week. An unscored session reads unscored, with why and what scores it, never
`0 load` (`unscored_reason_code` on each unclaimed activity, `unscored_sessions` per sport and for the week). Sessions
scored at your own median for the sport are counted the same way (`imputed_sessions` and `imputed_load` per sport and
for the week, and `load_model` `imputed` on an unclaimed one): the actual load says how much of it is estimated and,
once that share is large enough to matter, what scores one from the session itself. A date picks the week holding it. It
states measurements only; whether the week went well is the coach's call. The payload carries `fitness_start` as
`summary` gives it, and while the fitness carried into the week lies within the first 90 days of a seeded history, a
line under the screen names the seed.

### `stride activity <id>`

_How did one session actually go?_ Deep view of a single activity: load, intensity, zone minutes, hard time, and power
bests (1/3/5/20 min) computed from its streams. A session with no heart-rate stream shows no zone minutes: the row says
so, and what records one, and the hard line reads its power or pace split or says it holds none. A split against a
threshold heart rate judged none of the bests behind reads as not known, with `split_unjudged` true and
`power_intensity` and `hard_by_power_s` at 0. An unscored session's load line is followed by why it carries no load and
`stride rate <id> <1-10>`, which scores it from your rating, and for a swim or a run the threshold pace that scores its
pace. A session the fill scored at your median for its sport (`load_model: imputed`) has its load followed by a line
calling it an estimate, with the same commands that score it from the session itself. A lift scored from heart rate
alone (`load_model: hr_strength`) has its load followed by a line saying heart rate reads strength work low, and that a
rating scores it. The session-review tool. Its JSON's `w_prime_balance` measures the session against the CP fit of the
90 days before it, by `power-curve`'s rule, with Skiba's 2012 integral model (W′ spent at P − CP above CP, refilled
below it with τ = 546 e^(−0.01 (CP − P)) + 316 s; Skiba et al., Med Sci Sports Exerc 2012, doi
10.1249/MSS.0b013e3182517a80). It is `known` only when that fit is `fitted`, the watts are a meter's and the balance
never falls below zero; a session past the fit's W′ is `model_exceeded`, since the fit does not describe it. `reason`
says why it is unknown, and the fit's `fit_status` and `fit_reason` travel with it, so a balance unknown for want of a
hard effort says so. The window draws the same balance on the session trace (docs/viz.md).

Its `pace` line shows the session's 5-, 10- and 20-minute grade-adjusted pace bests, the ones the pace curve and a
derived threshold pace read (the JSON's `pace_bests`, each speed in m/s with `span*_s`, the moving seconds it covers).
Their grade is read over a short stretch of distance either side of each point (ADR 0003), never between neighbouring
samples, so altitude a GPS reads without a barometer, wandering by metres within a minute, is not counted as climbing. A
recording sampled every second or few reads them from its 1 Hz speed, each over exactly its window. A sparse recording,
its median sample interval over 5 s as a watch in Smart recording mode records, reads them between samples: distance and
time are exact at the samples, so a best is the fastest stretch from one sample to the first sample at least the
window's moving seconds later, at the distance between them over those seconds. Its span is the window or more and less
than one interval past it, and the line names the spacing and each span
(`read between samples 13 s apart, over 5:00, 10:07, 20:06`; `pace_bests.between_samples` true). A gap longer than the
recording bridges (twice its median interval, between 10 and 30 s) is a pause no best spans, and stops are left out of a
best's seconds as on a 1 Hz recording. A recording whose median interval is longer than 30 s holds no best and says so
(`no best: samples 45 s apart, past the 30 s a best bridges`, `pace_bests.reason_code` `too_sparse`), an open-water
swim's included (a swim whose stored route holds positions); a pool swim's stream steps by a length, so it is never read
between samples or called too sparse. Power bests and the heart rate a best is judged by (ADR 0024) hold each sample to
the next across the same bridge.

Its `work` line reads the session as working and resting stretches, the way a beginner's run/walk, an erg with pauses, a
swim with rests at the wall, a ride with stops or a walk with stops at lights is trained: the share of it that was work,
give or take its error, the working time of the read time, the longest continuous working stretch, the working
stretches' pace (a ride's watts) and their output a heartbeat. Each sport is read from one signal, named in the JSON's
`work.basis`: a run by its cadence (70 strides a minute, 140 steps, and over is running) or, without cadence, by its
speed, split at the athlete's own two paces when the run's speeds fall in two modes and otherwise at 2 m/s (under 0.5
m/s is standing); an erg by its stroke rate, or its distance; a swim by laps that mark a rest, or else a pool swim by
its per-length stream, where 6 s or more without distance gained is a rest, and an open-water swim (one whose stored
route holds positions) by its GPS distance; a ride by its measured watts, or its cadence, where coasting on the move
counts as riding and only a stop is rest; a walk or a hike by its speed, moving at 0.5 m/s or more against stopped, or
beside a climb at that speed graded by the climb's cost. An open-water swim's GPS loses its fix under water and a walk's
moves in steps, so a stretch of either without distance gained is a stop, and a rest, only when the distance that ends
it, at the recording's median speed, leaves more than 10 s unaccounted for; on a walk's or a hike's climb, more than 10
m gained in the 180 s beside the stretch, the climb's own speed stands in for the median. Samples are bridged up to
twice the recording's median interval, between 10 and 30 s (120 s for a pool swim's per-length stream), so a watch in
Smart recording mode, its samples 10 to 20 s apart, is read through; a longer gap is a pause. A stretch shorter than 15
s joins a neighbour, except an open-water swim's or a walk's stop, which stands from 11 s. The share is not told
(`work.share_known` false) for a run read by speed alone at one pace between 1.7 and 2.3 m/s, where walking and jogging
overlap, or when more than half the working stretches are no longer than the error on their edges, which a sparse
recording's sample spacing sets; a session whose signal was not recorded, or whose samples mostly lie further apart than
any bridge, says so (`work.read` false, `work.reason_code`). A run/walk, a run that walks in two or more of the gaps
between its running stretches or for a twentieth of its running span in one, reports those stretches as its segments,
and is left out of the strapless threshold comparison; a run with one short walk break is a run.

Its `cadence` line, for a ride, a row or a run, gives the session's rate while moving from its cadence stream (core
Cadence): a ride's crank revolutions a minute (`cadence 88 rpm while pedalling`), a row's strokes a minute
(`stroke rate 24 strokes/min while rowing`) and a run's steps a minute (`cadence 172 steps/min while moving`). Strava's
API sends a run's strides, one foot, and they are doubled to steps, unless most of the run's readings lie above 120 a
minute, which only a stream already in steps does. A reading past what a body can do is the sensor's and is dropped:
over 260 rpm, 60 strokes or 300 steps a minute (the reasons are in `src/core/Cadence.roc`). The mean is over the seconds
that read above zero, so coasting, stops and the rests between pieces are left out, and each sample holds until the next
within the bridge the pace bests use, so a pause counts for no seconds. Each work rep under the `shape` line carries its
own rate beside its power or pace (`rep 1  4:00 @ 230W · 92 rpm`), read over every second from its start to the next
block's, so a rep with a pause inside it is read on both sides of the pause. A row whose watts are a power meter's also
shows its work a stroke, the work of its seconds over the strokes in them (`480 J of work a stroke`), for the session
and each rep. A session without a rate says only what stride's copy of the recording shows:
`cadence: none in stride's copy of this recording` when its stored streams hold no cadence (the device recorded none, or
the streams were fetched before cadence was asked of Strava), `every cadence reading is 0`, or that the copy does not
decode; a session with no stored streams, not fetched yet or imported from a summary, prints no line, and its reps carry
no rate. The JSON's `cadence` has `known` false with `reason_code` (`no_streams`, `unreadable`, `no_cadence_stored`,
`no_reading`, or `not_read` for a sport whose cadence is not read) and `per_min` 0, `unit_code` names what it counts,
and each segment carries `cadence` and `work_per_stroke_j` with their flags. They are read from the stored stream each
time, so they need no `analyze`. The window shows the same rates on the session trace (docs/viz.md).

### `stride power-curve [days] [sport] [setting]`

_What's my power at every duration?_ The power-duration curve — best watts held for 5 s through 60 min across a window
(default 90 days), across every power sport unless you name one — with a **Critical Power / W′** fit: your sustainable
aerobic ceiling and the finite battery above it. Reads the stored per-activity bests; the shape behind FTP. The model
describes maximal efforts, so it is fitted only from the 5-, 10- and 20-minute bests that were all-out, each judged by
the heart rate over its own window: the 20-minute duration counts when a session in the window had a hard best 20
minutes by the judgement a derived threshold uses (ADR 0024: five minutes or more of heart rate above zone 3), and the
5- and 10-minute durations when a session's own best at that duration held heart rate in zone 5, above the threshold
heart rate, for half its length or more, so a threshold ride's own 5- and 10-minute stretches do not count. A session
marked as a test counts at every duration, and without a heart rate only a marked test counts. The 15-minute best is a
point of the curve and never of the fit: an athlete who rides 20 minutes all-out holds, as her best 15 minutes, a
stretch of that effort under her limit for 15, which the heart-rate rule cannot tell from an effort of its own (ADR
0004). A fit is kept only when core Fit, the rule the window reads too, accepts it (ADR 0013): a W′ an athlete holds (5
to 40 kJ), and no best at the fitted durations more than 3% above the curve, a best the model would say cannot be held
as long as it was; a best that does not count cannot place the curve but still refutes one it sits above. Easy rides
alone give no fit, however well a line fits them: `fit_known` is false, `fit_status` says why (`too_few_bests`,
`no_hard_effort`, `inconsistent`, `implausible` or `contradicted`, which names the best above the curve), and
`fit_reason` says it in a sentence with what would set one, a 3-minute and a 12-minute all-out effort in one session,
counted by its heart rate or, without one, once marked with `stride mark <id> cp3-12`. `fit_qualified_points` counts the
durations that count. When the zones that judge the sport are estimated (from an age formula or one heart rate given at
setup), the reason for `no_hard_effort` says so, since a measured threshold heart rate may move the lines. The JSON also
carries **durability**: for 300 s and 1200 s, the best any session held after it had already done 500, 1000 or 2000 kJ
of work, beside the window's fresh best and their ratio, with `known: false` where no session in the window reached the
threshold. Work is counted from the measured power stream, so a pause adds none and a ride on estimated watts never
reaches a threshold. With a sport named, the JSON also carries `ftp_w`, that sport family's FTP today in whole watts
(the 60-day derivation raised to a marked test in force, the number `stride zones` reports for rides), and `ftp_source`,
`test` when the test in force set it, `self_reported` when a told effort did, `unjudged` when the derivation did and
heart rate judged none of its bests, and `derived` otherwise; with no sport named they are 0 and `derived`. It also
carries `test_due`, `test_due_code`, `test_due_reason` and `test_due_next`, whether a new test is due for that FTP, read
over the last 90 days whatever window the curve reads, the answer doctor's rows give: a derived FTP with no marked test
in force whose critical power fit over those 90 days is not one the engine accepts (`test_due_code` is that fit's
`fit_status`), or one heart rate judged none of the bests behind (`unjudged`); a told, a tested or an absent FTP is
never due one (ADR 0020's update of 2026-12-30). The JSON and the screen also carry `efficiency`: power per heartbeat on
steady sessions (not hard, 20 minutes or more) of the population, the median over the window against the median over the
window before it, the comparison the window's power tab reads when no session behind either window's bests was hard; its
`reason_code` is `sport_not_read` for a sport the trend never reads (a walk, a hike), and `too_few` when the sessions
are too few to compare. `bests_effort` counts, for this window and the one before, the sessions holding a best, those
the `activity_intensity` view could not split or split only against an unjudged threshold and those it calls hard, and
`bests_reading` says what the bests can say: `easy` (both windows hold sessions behind their bests, each split and none
hard), `hard_now_only` or `hard_before_only` (one window held a hard session and the other only easy ones, so the
windows do not compare), or `compare` otherwise, an empty window or one with a session the view could not split
included. With no power in the window it names the sports the window holds and where their speed is read, and a sport
that records no power says so rather than pointing to a power meter. A setting after the sport (`indoor` or `outdoor`
for a ride, `erg` or `water` for a row) narrows the curve, its fit, efficiency, durability and `bests_effort` to the
sessions done there, and `setting` names it (empty for every setting together); the FTP stays the sport's one, since
power is the same measure indoors and out, and `Rowing water` reads the rows on the water's, as `RowingOnWater` does.

### `stride pace-curve [days] [sport] [setting]`

_What's my pace at every duration?_ The pace twin of the power curve — best grade-adjusted speed held for 5, 10 and 20
min across a window (default 90 days), with a **Critical Speed / D′** fit: the sustainable ceiling and the finite
DISTANCE spendable above it, where W′ is an energy. Name a sport — a pool swim and a trail run do not share a speed
model, so there is no combined curve to draw. The fit stands on all-out efforts by the power curve's rule, each speed
best judged by the heart rate over its own window except a swim's, whose 5- and 10-minute bests keep the judgement of
their session's best 20 minutes because heart rate in the water reads lower at the same effort; it is kept only with a
D′ in the sport's band (5 to 100 m swimming, 50 to 400 m on foot) and no best at its durations more than 3% above its
curve; an erg's, since an erg has one threshold (ADR 0003), stands or falls with the erg's power fit over the same
window, and its D′ must restate a W′ in the power band through Concept2's formula (W′ ≈ 8.4 CS² D′). It carries the same
`fit_known`, `fit_status`, `fit_reason` and `fit_qualified_points`, with `fit_status` `no_sport` when no sport is named;
the reason names the sport's own test: for a run, the 3- and 12-minute efforts counted by heart rate and a marked `5k`
or `3k` test, which counts at every duration; `css` for a swim; `cp3-12` for a ride, whose power test reads those
efforts; and for a walk or a hike, whose one test, `tt30`, reads a 30-minute effort's heart rate, the efforts counted by
heart rate alone. Its JSON carries the same **durability** readout as the power curve's, with time in motion for the
work: the best 300 s and 1200 s speed held after 30, 60 and 90 moving minutes, beside the fresh best. It also carries
`threshold_speed`, the sport family's threshold speed today in m/s (the 60-day derivation raised to a marked pace test
in force), and `threshold_source`, `test`, `self_reported`, `unjudged` or `derived` by the same rule; the same four
`test_due` fields say whether a new test is due for that threshold over the same fixed 90 days, a swim's critical swim
speed read from the 400 m and 200 m efforts of those days, not the speed fit (`test_due_code` `css_too_few`,
`css_not_hard`, `css_not_all_out` or `css_implausible`, by Thresholds.css_window's rule); with no sport named they are 0
and `derived`, and every sport but running, rowing and swimming (a ride, a walk, a hike) has no threshold speed, since
only those three score on speed. It carries the same `efficiency`, power or speed per heartbeat on the named sport's
steady sessions, this window against the one before, and the same `bests_effort` and `bests_reading`. A third argument
names the setting the curve reads: `outdoor` or `treadmill` for a run (a Run Strava flags `trainer` is a treadmill run,
and a VirtualRun is one by its name), `pool` or `"open water"` for a swim (a swim whose route holds positions is in open
water), `erg` or `water` for a row; with none, the sport type's default (outdoors, a pool, an erg, a VirtualRun's
treadmill). Every block of the payload (the points, the fit, the threshold and its reason, the efficiency, the
durability and `bests_effort`) reads that (sport, setting) alone, and `setting` says which. Running's and swimming's
threshold paces are their setting's own; a session whose setting has none is scored against the other setting's,
labelled `rtss_cross_setting` at low confidence, so no session the other setting could score is left unscored.
`other_setting_sessions` counts the sessions of the sport type at its other setting holding a pace best in the window,
and with no best of its own `split_note` says so and names the curve that draws them; a setting the sport lacks is
refused with `bad_setting`. Each point carries `span_s`, the moving seconds its best covers: the rung's seconds on a
recording sampled every second or few, up to one sample interval more for a best read between a sparse recording's
samples (see `stride activity`). The fit reads each best at its rung's seconds, and `bests_span_note` names every best
that covers more in one sentence, which the screen and the window's curve show under the table. A sport with no speed
curve says why: it records no distance, or no session of it in the window recorded a distance stream, with its power
curve where it records power.

For a running sport the curve also carries its **race distances** (ADR 0004): `race_bests`, the fastest time any run of
the sport type and setting in the window took over 1 km, the mile, 5K, 10K, the half marathon and the marathon. A race
is timed by its clock over the ground covered, so the time is not grade-adjusted, and every second the clock ran counts
in it: a stop the recording kept stays inside a best, a pause and a lost fix when standing or the pace around them
explains the ground they gain, a step of more than three minutes only when standing does, and a GPS jump, ground nothing
explains or faster than the 100 m world record's speed, ends the stretch a best may span. A best faster than the world
record at the longest distance from 1,000 m to the half marathon it covers is a recording fault and is not stored; a
marathon is held to the half marathon's record speed. A best is the fastest stretch of the run it lies in, whatever the
run's length, and each names that run (`activity_id`, `date`, `run_m`) and whether it stood on a hard effort (`hard`: a
quarter of its own seconds with heart rate above the zone 3 ceiling, or a distance up to a marked run test's own).
`status` is `timed` for a distance with a best (`known: true`); without one it says why: `not_scored` (a run analyze has
not read yet), `no_stream` (a run with no distance stream), `not_timed` (a run recorded the distance and no stretch of
its recording covered it unbroken), `short` (a run recorded 97% of it or more, which the screen says as
`4.98 km recorded, just short`, never as a time), or `not_run`, which the screen says as `not run yet`. The screen lists
the kilometre for a metric athlete and the mile for an imperial one beside the four road races. `race_predictions`
gives, for each distance not run in the window, the range Riegel's relation predicts (t2 = t1 × (d2/d1)^k, k from 1.05
to 1.08) from the fastest hard best at the nearest distance no more than 2.2 times longer or shorter; a distance already
run shows its time and no range. The marathon's carries `reads_fast`, since on recreational runners the relation read it
too fast, half of them running it 10 minutes or more slower. An easy run predicts no race, so with no prediction
`race_reason_code` says why: `no_best`, `not_scored`, `unjudged` (no heart rate judged a best, and none is marked),
`no_hard_best`, `all_measured`, `already_run`, `out_of_reach`, or `not_running` and `no_sport` for a curve that is not a
run's, with `race_reason` in a sentence. The window's career page for running lists the same bests over the whole
history.

### `stride season`

_What has my training actually looked like, block by block?_ (the whole history, not a calendar year) Training blocks,
monthly load, polarization and FTP over time. A block is a run of training weeks closed by two or more weeks off — the
only boundary in the data that is not a judgment call — and each one is described by its measured load trend rather than
labelled a phase. See ADR 0011.

### `stride strength`

_Am I getting stronger?_ Per-exercise top-set progression — the first and latest day each repeated exercise was lifted,
from the sets stored by `strength import` or pasted into strength sessions' descriptions, with the trend of its
estimated one-rep max where it has one — beside monthly tonnage and the tonnage per session that lifted a weight, each
figure with its coverage stated (`3 of 7 sessions` carry sets, and a month under a third coverage claims no tonnage at
all). Tonnage is volume, not strength: it falls when pull work gives way to isolation whatever happened to capacity,
which is exactly the misreading the per-exercise series exists to prevent. Sessions with nothing to parse are counted
out loud, and the report says how to change that. An exercise whose every day moved 0 kg (a bodyweight move, which
counts 0 kg toward tonnage whether it came from an imported Strava log or a pasted description) is measured in reps
instead: its first and latest days show the most reps in one set, and the JSON marks it `measure: "reps"` with
`top_reps` and `total_reps` on each point. A pasted description keeps a bodyweight line only when it names a weight
above zero in lb or kg, and then keeps its sets and reps at 0 kg; nothing lists those sets the way `zeroed` lists
imported ones. An exercise with any loaded day reads its weights at the precision they were entered at (whole when
whole, a half when half, so a 12.5 lb dumbbell reads 12.5 lb), in the unit every human screen and the window read in:
the `units` config when set, else the unit the stored weights show (a weight on the half-pound grid and off the
half-kilogram one counts for pounds, the reverse for kilograms, one on both or neither counts for neither; three on one
grid and twice as many as on the other decide, and anything less reads metric); monthly tonnage reads in tonnes or
thousands of pounds the same way. The JSON stays in kg. A hold, an isometric set logged with a duration and no reps (an
imported set such as `1m 0s` at 9.1 kg, or a pasted `3 × 30 sec • 20 lbs`), is kept with its sets, weight and seconds
held, and counts no reps and no tonnage. It is reported as its own entry beside the same exercise's rep sets, marked
`measure: "hold"`: its first and latest days show the longest hold and that hold's weight (`60 s @ 9.1 kg`), and each
point carries `top_hold_s` and `total_hold_s`. A pasted per-side hold (`30 sec/side`) counts each side's hold as its own
set. Each day of a rep exercise also carries an **estimated one-rep max** in the JSON (`e1rm_kg`), by Epley (weight ×
(1 + reps / 30), a single counting as its own weight), from whichever of the day's sets gives the highest estimate, with
`e1rm_reps` naming the reps it was made from. A set done per side (`3 × 8 reps/side`) is stored with both sides' reps,
16, so tonnage counts every rep performed, and is estimated on one side's 8; wherever a set is printed it reads as
logged, `3x8/side`, and its day's `top_reps` is one side's 8 with `top_per_side: true` (the human table writes
`8 reps/side`). It rises when reps rise at a fixed weight, where the top set stays flat. A set of more than 12 reps
gives no estimate, since rep-max equations stop tracking maximal strength there, and neither does a set at 0 kg, so a
bodyweight day, a high-rep day and a hold carry `e1rm_known: false` rather than a number; an estimate from 11 or 12
reps, past the 10 the accuracy studies advise, carries `e1rm_approx: true`. Weights are per hand as stored, so a
dumbbell estimate is per hand too.

Each exercise logged with a weight on enough days also has a **trend**, `trend` in the JSON, shown beside the
first-against-latest table rather than in place of it: the least-squares line through its daily estimates over the
twelve weeks up to today. A second table holds only the exercises with one, each as where its line starts and ends and
how it reads, `100 to 106 kg in 11 wks, rising` (`start_kg` and `end_kg`, to a tenth when whole units would read the
same), beside the slope a week with the slope's 95% range (Student's t times its standard error, `kg_per_week`,
`lo_kg_per_week`, `hi_kg_per_week`) and the days it stands on; with none, the table is left out. One sentence under it
counts the exercises with a trend among those that lifted a weight and says what gives one: a latest estimate within 4
weeks of today, 4 days with an estimate at least 8 weeks apart, and 2 of them in each half of that span, so that one old
day cannot decide the line alone. These are best approximations rather than published limits (ADR 0026). A lift without
a trend gets no line of reasons on the screen; the JSON names why for the coach (`known: false`, `absent_reason_code`:
`no_estimate`, `stale` with its last day in `to`, `too_few_days`, `too_short` or `uneven`) with the days and span there
are. A history of classes that rotate their lifts, most done a handful of times, has few trends, and its screen is the
first-against-latest table and that one sentence. `direction` reads the range against a band of 2% of the mean estimate
over the span: `rising` or `falling` when the whole range is on one side of zero and the change clears the band, `flat`
when the whole range stays inside it, and `unclear` otherwise, when the days scatter too much to tell or the range is on
one side of zero but reaches across the band's edge; the screen writes an unclear line as `no clear change in 11 wks`,
with no figure. A lift logged at the same weight and reps every time is `flat` with a range of 0, never missing. Days
estimated from 11 or 12 reps stay in the line and are counted in `approx_days`; the screen marks such a line `~`. A
change of rep range moves the estimate by itself, so a trend across one is partly that change. Each month also carries
`tonnage_per_session_kg`, its tonnage over `lifted`, the sessions with a set that moved a weight for reps, which a month
with fewer sessions logged leaves alone where the total falls; bodyweight sets and holds add no tonnage, so their
sessions are not counted under it, and a month whose sessions lifted none, like one under the coverage bar, has
`tonnage_per_session_known: false`. The window's lifts tab shows the open lift's first and latest heaviest weights, its
latest estimate and its trend, each with its reason where it has none; the direction mark beside each lift's sparkline
in the tab's list is the trend's where there is one, else first against latest.

### `stride exercises <words>... [without=<words>]...`

_What could I do for pulls?_ The exercises of the library, the movements the window's lifts tab can show on the 3D body,
that the words find, each with why it matched, the muscles it works with each one's share of its lead muscle, what it
needs, whether it works one side at a time, its usual mistakes, and when you last logged it and in how many sessions. It
says what matches; it never says which to do (ADR 0012), so the order is the library's own and choosing is the coach's.
The command needs no window installed: the engine carries the library, generated from `assets/demo/data/catalog.json`
and held to it by `tools/exercise-catalog.sh --check`.

The words say what is wanted, and only that. Each is read as one of these, left to right, the first 40 words of an ask
(`cut` says when there were more):

- a movement: `pull`, `push`, `squat`, `lunge`, `hinge`, `carry`, `core` (or `abs`), `power`, `mobility` (or `stretch`),
  `cardio`. A movement is read from the clip set the library files the exercise under and the words of its name, so a
  curl, a shrug or a pullover is no pull, a squat is two-footed (a split squat or a pistol is a lunge), and an exercise
  that combines two, a thruster, is under both;
- a muscle or body part: `lats`, `back`, `chest`, `shoulders`, `arms`, `legs`, `glutes`, `hips`, `calves`, `neck`,
  `upper body`, `posterior chain` and the rest of the library's muscles. A muscle word finds an exercise that works the
  muscle at 0.6 or more of its lead muscle's share;
- equipment: `dumbbell`, `barbell`, `kettlebell`, `band`, `cable`, `machine`, `bench`, `pull-up bar` and the other
  things an exercise can need. What an exercise needs is read from its name, and from a table in
  `src/core/ExerciseWords.roc` where the name does not say; an exercise whose need neither says is `needs_known: false`
  and no equipment word finds it. `no equipment` or `bodyweight` finds what needs nothing, or only a towel, a backpack
  or a stick, and says which;
- `one side` or `unilateral`: one side at a time;
- words of exercises' names: `split squat`, `romanian deadlift`, `bench press`, `pushups`. A run of words read this way
  must stand in the name, and a run longer than a vocabulary phrase it starts with wins over it, so `bench press` is a
  name and not a bench;
- grammar (`some`, `exercise`, `for`, `with`, `my`), read past;
- anything else is not read and is named in `unread`, a word with no letter Stride reads (`приседания`, an emoji) too.

What to leave out is never read from the words. Each `without=` value (repeat it, or separate values with commas) is
read as one movement, muscle, thing or name, and leaves out what it names and every exercise whose name holds its words,
an -ing form too: `without=squats` leaves out a pistol squat filed under lunge, `without=jumps` a jumping jack. A value
read as anything else is refused with `bad_without`. A value naming a joint is answered plainly in `without_notes`:
`without=knee` answers
`knee is not a muscle in the library: without=knee leaves out only exercises whose name holds "knee", not every exercise that loads it`.
A shoulder, a hip, the neck or the back reads as muscles, and its note says it leaves out what the library lists as
working them, not every exercise that loads it. An empty value is refused too. Words that say what not to do (`no`,
`not`, `without`, `except`, `avoid`, `nothing`, `but`, `instead`, `skip`, `other than`) or that speak of pain (`hurts`,
`sore`, `pain`, `injured`, `killing`, `bothering`, `bad`) are not guessed at: the ask is refused unsearched, with
`negation_in_words` or `pain_in_words` and a sentence saying what to do instead. A vocabulary phrase (`no equipment`) or
a name (`Power Clean - no overhead press`) is read as itself first. Which exercises suit something that hurts is the
coach's to judge.

Words of one kind widen the search (`pull push`, `dumbbell band`), words of different kinds narrow it
(`pull with dumbbells`). When movements are asked, the exercises that are only those movements come before the ones that
combine one with another. No match is a payload fact, not an error: `none_reason_code` is `no_match` when words were
read but nothing matches them together, and `nothing_read` when no word was read. A logged lift counts as the exercise
when stride's table of names maps it there, when its name is the exercise's own in any spelling or word order, or when
it says no weight and one exercise alone is that name with a barbell, a dumbbell or a kettlebell added, and `logged_as`
names the spellings that differ. A logged name that fits several exercises ("Dumbbell Row", "Squat") is never counted as
one of them: each exercise whose name holds all its words names it in `maybe_logged_as`, and the screen says so under
the table. A logged name no exercise's name holds is named once in `not_in_library`, whatever the ask, with the closest
movement of the library where a hand-checked list holds one for that name: `closest_known` true, the exercise in
`closest_id` and `closest_name`, and what the athlete's lift does that it does not in `closest_differs`. It is never the
same lift and is never counted as logged; no rule and no likeness of words adds a name to that list, and a name it does
not hold has `closest_known` false and the three fields empty. The screen lists the first 40 matches; the JSON lists
every one.

The coach's `suggest` turns what the athlete says into these words and picks a few with a reason each
(`skills/stride/references/suggest.md`); the athlete asks it in plain words, or names the skill:
`/stride suggest "<words>"` in Claude Code and Antigravity, `$stride:stride suggest "<words>"` in Codex.

### `stride tte <watts> [sport]`

_How long could I hold this?_ Time to exhaustion at a power you name, from a Critical Power model fitted on one whole
sport family's history over the trailing 90 days, from the 5/10/20-minute bests on record that were all-out efforts, by
`power-curve`'s rule. With no such fit it answers `no_cp_fit` with the reason and what would set one; `tte pace` answers
`no_cs_fit` the same way. With no sport it is the ride family. A family word (`rowing`, `bike`) and any Strava spelling
in the family (`VirtualRow`) both select the whole family, in any case; a sport outside every family (`kayaking`)
selects the sessions stored under that sport, also in any case. That differs from `power-curve`, which widens a family
word to its family but filters a Strava spelling to that spelling alone, spans every power sport when you name none, and
includes today; `tte` always fits a whole family and excludes today. Every answer carries what qualifies it: which band
of the model it falls in, and the longest effort at or above that power the family already has on record — when the
model predicts less than your own file proves, it says so.

### `stride tte pace <pace> <sport>`

_How long could I hold this pace?_ The critical-speed twin, for pace sports: time to exhaustion at a pace you name,
written the way a pace target is (`4:10/km`, `6:45/mi`, `1:40/100m`, `1:55/500m`), from the Critical Speed / D′ fit
`stride pace-curve 90 <sport>` prints for that one sport (same window, today included, never pooled across a family).
The sport is required for the reason `pace-curve` needs one. The answer carries the same qualifiers as the power form,
with critical speed also given as seconds per the unit you used.

### `stride stats`

_What have I done, ever and this year?_ Career and year-to-date totals per sport: sessions, hours, distance.

## Coaching log

The adaptation loop.

### `stride plan`

_What should I do next?_ One call bundling `summary` + every open session + the last 14 days of activities — the
complete planning context — plus what is still owed: activities awaiting metrics or streams, and recent strength
sessions with no sets yet. The stored weather forecast rides along (`weather`), one row per day from today through the
forecast's last day or the last open session inside its 16 days, whichever is later, and one row for each open session
after that, so the plan and the weather are read together; the human screen prints the reading for today and each
planned day the forecast reaches.

### `stride week` / `stride week all`

_What was planned, and did it happen?_ `week` is the current training week (Mon–Sun). `week all` sections the log —
**upcoming**, **this week**, **last week** — and counts anything older rather than hiding it; the JSON payload always
carries every row. Status is open / done / skipped, and a session completed on a different day than planned shows that
date. A week is Monday to Sunday and holds what was done on its days beside what was planned: `week` lists each activity
of the week that no session claims yet, with status `unlinked`, and `week all`'s this-week and last-week sections list
theirs the same way, as does the window's week tab; `stride complete` or `stride skip <id> <reason> <activity>` links
one to a plan day. In `week`'s JSON that row's `status` is `unplanned` and its `status_shown` is `unlinked`;
`week all`'s JSON is the session log alone. A week or section with nothing in it says so and names what fills it. With
no activity on record at all, every report on your activities says to run `stride setup`, on its screen and in the
message of any error it returns, and with activities that `stride analyze` has not scored yet `summary`, `plan`,
`compare`, `season`, `progress` and `load` name `stride analyze`. In the JSON an empty list stays empty, and an error
envelope keeps its code and carries the same sentence as its message.

### `stride plan add <date> <type> <detail> <rationale> [target]`

Records a planned session. `type` is the intensity intent (vo2max, threshold, endurance, recovery, strength, rest); the
sport goes in `detail`. The optional target is a strict `<reps>x<rep>@<signal>` literal on any signal (ADR 0014, ADR
0019), stored beside the prose: power `3x12:00@230W`, a heart-rate band `1x60:00@HR125-147`, an HR zone `1x90:00@Z2`, a
session rating `1x45:00@RPE6` (1-10, any sport), or a pace `5x4:00@4:10/km`, `3x10:00@6:45/mi`, `10x100m@1:40/100m`,
`6x500m@1:55/500m`. A non-power rep may be `h:mm:ss`, and a pace rep may be a distance. Completing a targeted session
then reports the recorded target beside what the activity did on that signal, arithmetic with no verdict. Re-planning a
date revises its open session in place rather than stacking a second row; omitting the target on a re-plan clears it.
Refuses a bad date (`bad_date`), a malformed target (`bad_target`), or a zone target before the HR zones are set
(`missing_config`).

### `stride complete <id> [activity_id]`

Marks a planned session done, linked to the activity that fulfilled it. Only a REST session may be completed bare —
anything else raises `activity_required`, because done means evidence. Refuses ids that don't exist. On a targeted
session the payload states the execution on the target's own signal: detected power work against target watts; seconds
under, inside and over a heart-rate band from the HR stream; seconds below, inside and above an HR zone from the stored
zone split; the actual pace per the target's unit, read over the detected work reps' windows from the distance stream
(the detector's own signal is grade-adjusted), else as distance over moving time; or the activity's stored session
rating. `exec_known` is false, with `exec_reason_code` naming why, when the activity carries no such signal (a rating
included: `stride rate` stores one) or the pace unit belongs to another sport family.

`stride complete latest` takes the word in place of an id: it closes the open session on the newest activity's day with
that activity, and refuses with `no_open_session` when that day holds none.

### `stride skip <id> <reason> [activity_id|none]`

Marks a planned session skipped, with the reason — optionally linking the activity done instead (rendered `→ id` in
`week`). Adherence history stays honest either way; a bare re-skip keeps an existing link; pass a new id to change it or
`none` to release it. A done session refuses skip — re-complete to fix a mis-link.

### `stride event add <date> <name>` / `stride event remove <id>` / `stride events`

Event targets (kept only in your database, removable — a target is not a record of training). `events` projects fitness,
fatigue and form onto each event date: the same recurrence `daily_load` runs, folded forward over the open plan —
deterministic arithmetic per ADR 0010, never a proposed plan. Every target kind is priced on the rung analyze scores by
(ADR 0019): power as TSS against the FTP of the power family trained most (most sessions with a 20-minute power best in
90 days, falling back to the next family with an FTP), pace as rTSS against the 60-day threshold speed of its sport
family (pooled over the family; of the families a unit names, run before walk, the first whose threshold puts the target
between 0.45 and 1.5 intensity; analyze prices the finished session against its own sport type, so treadmill, trail or
virtual sessions can differ), a heart-rate band or zone as hrTSS, a session rating as session-RPE load. Every other day
is filled from the athlete's own history and labeled (ADR 0022): a session with no target, or none its inputs can price,
is estimated from the median load per hour of the last 90 days' sessions of the same planned type, else of the sport its
words name, else of all, times its duration; a day with no session carries the mean daily load of the last 28 days; a
`rest` session carries zero; and a day the history cannot estimate carries nothing and says so. Each event's
`load_sources` counts its days by source, `unprojected` names the sessions their target could not price with the same
reasons `project` gives, and the human screen states the mix in words. The payload carries `fitness_start` as `summary`
gives it, and while the baseline lies within the first 90 days of a seeded history, a line under the screen names the
seed. Refuses past or malformed dates (`bad_date`), unknown ids (`event_not_found`).

### `stride project <date> [plan]`

_If the plan is executed as written, where is my form on date D?_ CTL/ATL/TSB on any horizon, by the same recurrence
`daily_load` runs — over the recorded open plan, or over a hypothetical plan the caller passes (`date=target` pairs)
which replaces it in the walk, is taken as written (a day it does not name carries nothing, and nothing in it is
estimated), is echoed back (dates verbatim, targets as their kind and canonical literal), and is never stored (ADR
0010). Any target kind may be passed. Each session in the window whose target adds no load of its own is listed in
`unprojected` with why: no target, no FTP in any power family, no HR zones, or no threshold pace for its sport (none on
record, or an intensity beyond the 1.5 bound analyze enforces). Over the recorded plan those sessions, and the days with
no session, are filled from the athlete's history as `events` describes (ADR 0022). The payload's `series` is the same
walk day by day (each day's load, where it came from in `load_source`, and its CTL/ATL/TSB) from the day after the
baseline through the date, so its row on the date is the projection itself; only a day holding a session with nothing to
estimate from says its load is not known (`load_known: false`), its load then counting only the sessions that carried
one. `load_sources` counts the days by source, and the human screen states the mix, for example "32 projected days: 12
from targets, 20 estimated from your history". The form board draws this series through the written plan's last session
and no more than 7 days for every 30 its range shows (docs/viz.md). `forecast_check` says how close this forecast of the
recorded plan has been (ADR 0022): for each of the last 8 weeks stride rebuilds what it knew at the end of that week's
Sunday (the recorded days, the sessions, and the plan as it then stood, done and skipped sessions included), projects it
the same way, and compares fitness, fatigue and form 7, 14 and 28 days out with what was recorded, as the mean error
size, the mean error and the largest error, beside the error of assuming each stays where the baseline day left it, and
counts the checked days by where their loads came from; a distance it cannot check for every week says so and gives no
number, and a check that cannot read its rows says why while the projection stands. The human screen prints the same
check, and `stride doctor` prints its two-week line. The payload carries `fitness_start` as `summary` gives it, and
while the baseline lies within the first 90 days of a seeded history, a line under the screen names the seed. Compare
tapers by calling once per candidate; stride never solves for the plan that reaches a target.

### `stride relabel <id> <type> <detail> [rationale]`

Fixes a session's label — any status, done ones included. Edits only the descriptive fields: status, activity links and
metrics never move, and `analyze` after a relabel recomputes nothing. The day-swap fix: a completed session whose label
still describes the plan it displaced no longer needs a duplicate row or hand-run SQL. Omitting the rationale keeps the
stored one.
