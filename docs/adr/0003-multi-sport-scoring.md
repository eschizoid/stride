# ADR 0003. Multi-sport by design: score the full Strava sport space

Status: accepted (grilled + fleet-reviewed 2026-08-02)

The decision here generalizes [ADR 0002](0002-power-based-intensity.md), which made intensity power-based and per-sport,
and it also generalizes the mixed load model of [ADR 0000 §4](0000-architecture.md). ADR 0002 made intensity per-sport
for power sports. The same principle, which is per-sport scoring with the best available model and no sport rejected,
now extends to the whole sport space, including the pace-native and HR-native sports that ADR 0002's power model does
not serve.

The decision also reverses ADR 0000 §10, which listed "a generic every-sport model" as deliberately out of scope and
revisited only when dogfooding demands it. Dogfooding demands it now, because friends run and swim, so §10 is updated in
the same commit. The single-user and local-first boundary of §1 is untouched, as the scope boundary below records.

## Context

The engine is meant to serve all sports, and the need behind that is concrete. The athlete's friends train sports the
current engine cannot score honestly, because they run and swim, and because they do "everything Strava captures",
including soccer, basketball, tennis, hiking and climbing. Each friend owns their own data, so this is not a
multi-athlete request, as the scope boundary below records.

What the code did when this ADR was written is recorded below, verified on 2026-08-02. Every item in the list is now
history, and the amendment after the list records what replaced it.

- The load ladder was `power → HR → session-RPE → relative-effort` in `Scoring.tss_ladder`, and there was no pace rung.
  Running and swimming without a power meter, which is the common case, fell straight to hrTSS and were scored by the
  metric that misreads them, because HR lags on intervals and is depressed in water.
- GAP was dead code. `Pace.grade_adjusted_distance`, `minetti_ratio` (Minetti 2002) and `Streams.dist_alt_pairs` were
  built and expect-tested but had zero call sites.
- HR zones were global. One `ZoneBounds`, holding four `hr_z*_max` keys, covered every sport, and there was no per-sport
  LTHR, which is physiologically wrong across bike, run and swim for one athlete.
- Cycling favoritism leaked through the "generic" layer, because `ftp_ride` was hardcoded in the zone-config bundle
  (`Analyze.load_zone_config!`), in the Strava FTP sync (`app.roc`) and in a command gate (`Report.roc`).

### Four scoring models cover every sport

"Everything Strava captures" is about 50 sport types, and they collapse into four scoring models, three of which already
exist.

| model                             | sports                                              | status                                  |
| --------------------------------- | --------------------------------------------------- | --------------------------------------- |
| power (NP/IF/TSS vs FTP)          | cycling, power-metered rowing                       | have it, per ADR 0002                   |
| pace (rTSS/sTSS)                  | running, swimming                                   | missing, and the one genuinely new rung |
| HR-zone (hrTSS from time-in-zone) | soccer, basketball, tennis, hike, and the long tail | works, and needs per-sport zones        |
| RPE / relative-effort             | strength, yoga, skill; final fallback               | have it                                 |

The team, racket and miscellaneous sports that dominate the tail are HR-driven sports. Given HR-only consumer data,
hrTSS is the best available model for them rather than a mere fallback, and it has known biases that must not be
oversold. HR lag smears burst and rest intervals into the mid-zones, and it misses the mechanical and neuromuscular load
of accelerations, jumps and cuts, which is the real cost of team sports. The roughly linear per-zone coefficients also
under-weight the Z4 and Z5 spikes those sports live in. Session-RPE is arguably a peer of HR for team and racket sports
rather than a lower fallback, so ranking RPE alongside HR there specifically is reasonable. The whole space still
reduces to three pieces of work, which are to add one pace rung, to make HR zones per-sport, and to route every sport to
a sensible rung without ever rejecting an unknown one.

### Amended 2026-08-17. All four items above have been fixed, and the sequencing shipped

- The pace rung exists. `Scoring.tss_ladder` takes an `ngp` and a `threshold_speed` and interposes `pace_or_fallback`,
  with per-sport exponents in `Sports.pace_tss_exponent`, which is 2 for run and 3 for swim. The ladder is now
  `power → pace → HR → session-RPE → relative-effort`.
- GAP is live rather than dead, because `minetti_ratio` and `grade_adjusted_speeds` feed `normalized_graded_pace`.
  `grade_adjusted_distance` genuinely is still unused outside expects, exactly as this ADR predicted.
- HR zones are per-sport, as `hr_z<n>_max_<sport>` through `Intensity.hr_zone_key`, with a per-sport `zones_used`
  signature driving invalidation.
- The cycling favoritism is gone, because `ftp_ride` appears nowhere outside a v10 migration and the config-refusal
  policy.

One piece of Decision 5 did not ship. Item 5(a) said the analyze gate becomes "has any usable threshold/zone for the
sports present". `Analyze.load_zone_config!` still hard-requires all four global `hr_z1..z4_max` keys and returns
`Err(MissingConfig)` otherwise, so an athlete carrying only per-sport zones is still refused `analyze`. The gate is the
one live item left in this ADR.

## Decision

1. Score the full sport space. Every sport gets the best available model through a complete ladder, and no sport is
   rejected or crashes. An unknown or new Strava sport routes to a safe default, which is HR first and then RPE or
   relative-effort, and it is labeled honestly rather than silently misrouted into a cycling frame.

2. Add the pace rung. A pace rung joins the ladder for pace-native endurance sports, giving
   `power → pace → HR-zone → session-RPE → relative-effort`. Ordering stays conditional on sport class. Power still wins
   whenever a power stream is present, and StrengthLike still ranks session-RPE above HR (ADR 0000 §4,
   `Scoring.tss_ladder`), while the pace rung slots in for endurance sports without a power stream. Pace load is rTSS or
   sTSS, which is the TrainingPeaks model, built by reusing the `IF²·hours·100` machinery. Simply swapping watts for
   pace hides two corrections that would otherwise produce a wrong number.
   - NGP is a normalized speed stream rather than a scalar. Normalized Graded Pace applies NP's own 30 s rolling and
     4th-power weighting, already written as `normalized_power` and generic over `List(F64)`, to a grade-adjusted
     instantaneous speed stream, which is the grade factor per sample × the per-sample speed. The existing
     `grade_adjusted_distance` collapses the whole activity to one flat-equivalent scalar, which is the wrong shape for
     NGP, because dividing it by time yields average graded pace and discards exactly the surge and hill variability
     that normalization exists to capture. The real work is therefore to add a producer of grade-adjusted speed streams,
     reusing `minetti_ratio` per sample, and to feed the result through `normalized_power`, rather than to call the dead
     scalar GAP function.
   - IF must not invert. stride carries pace as seconds/km in `Render.pace_per_km`, where a faster pace is a smaller
     number. Pace intensity is therefore `IF = threshold_pace / NGP`, or both values converted to speed first, and it is
     not `NGP / threshold_pace`, which is the power form and would score hard efforts as easy. `threshold_pace_<sport>`
     mirrors `ftp_<sport>` and is derived with no config from a stored best-sustained-pace column, the pace analog of
     `best_20min_w`. The protocol is per sport, so a run uses roughly the best 30 to 60 min pace and a swim uses CSS
     from a 400/200 pair.
   - Swimming uses NSS and CSS, meaning normalized swim speed against critical swim speed, with no grade term. One
     caveat applies, which is that 25 m, 50 m and open-water paces are not comparable, so a CSS derived from mixed pool
     contexts will not transfer. Scope CSS per pool context, or flag the mix.

3. Route via config rather than a hardcoded taxonomy. A per-sport `intensity_model` key (`model_<sport>` ∈ {power, pace,
   css, hr, rpe}) selects the rung, ships with a small built-in default map, and can be overridden by the user. The
   defaults are a convenience and not a gate, because an unmapped sport still works through the safe default. The
   arrangement keeps ADR 0002's promise that no sport is dropped and that adding a sport needs no code.

   Shipped differently, recorded 2026-08-18. There is no `model_<sport>` config key. Routing lives in `Sports.roc`,
   where `families` is a data table and `class` is a list literal, while `pace_routed` and `pace_tss_exponent` are
   name-substring predicates. Adding a family means editing one row, and adding a pace-routed sport whose name lacks
   "run" or "swim", such as rowing ergo, skate-ski or kayak, means editing a predicate. An unmapped sport still falls
   through to the safe default exactly as this decision requires. What was dropped is the user-overridable half, so an
   athlete cannot currently force a sport onto a different rung. The property the decision was protecting holds, and the
   mechanism named here does not exist, so following the text literally would send someone looking for a config key.
   Per-sport HR zones did ship as config (`hr_z<n>_max_<sport>`), which is probably why the decision read as done.

4. HR zones become per-sport. Per-sport zone keys (`hr_z*_max_<sport>`, or a per-sport LTHR that derives them) sit in
   front of the current global `hr_z*_max` keys, which stay as the fallback. Per-sport zones are what make the HR-native
   majority of sports, meaning soccer, basketball and tennis, accurate, and they let run and swim carry their own LTHR
   for the HR fallback path.

5. Remove the cycling favoritism. Delete the hardcoded `ftp_ride` special cases in `Analyze.load_zone_config!`, in the
   Strava FTP sync in `app.roc` and in the `Report.roc` command gate, so that the "generic" layer is actually generic.
   Two of those sites need handling rather than plain deletion. (a) `load_zone_config!` also returns
   `Err(MissingConfig)` when `ftp_ride` is unset, which makes this a behavior change rather than code cleanup. A runner
   with no bike FTP must still be able to `analyze`, so the gate becomes "has any usable threshold/zone for the sports
   present" instead of "has `ftp_ride`". (b) Summary's FTP calibration is a fourth consumer of `cfg.ftp` on the
   `Report.roc` summary path, and it must read the per-sport key.

## Scope boundary

Do not let this boundary drift. stride stays single-user and local-first. "Support all my friends" means the engine
scores every friend's sports correctly, and each friend owns their own db under the "SQLite you own" model, runs their
own instance, or has their export analyzed in a separate db. Multi-athlete or multi-tenant use on one instance is
explicitly out of scope, because it is a different product needing per-athlete isolation, config namespacing and
per-athlete tokens, and it would break ADR 0000's local-first principle. Do not entangle sport-completeness with
tenancy.

## Consequences

- The GAP code gets a caller. `minetti_ratio` becomes the per-sample grade factor feeding the new NGP speed stream,
  while the scalar `grade_adjusted_distance` is not the NGP input, as Decision 2 explains, so the dead code becomes a
  real dependency.
- New config keys and new `activity_metrics` inputs need a schema change and a recompute, described in the migration
  story below. The change is deliberately not a data backfill.
- `intensity_model` and `sport_class` are independent of each other, and they must not be folded together.
  `intensity_model` picks the rung, while `sport_class` sets the fallback priority, so StrengthLike ranks RPE above HR
  while power still wins if it is present. Collapsing `sport_class` into `model_<sport>` would regress the property that
  a rated strength session with real watts is still measured. Both stay.
- Intensity must go per-pace as well as load, or ADR 0002 regresses. The easy, moderate and hard split and polarization
  read power-intensity and fall back to HR zones when power is absent, so a pace-scored run or swim would fall to HR and
  re-introduce the exact threshold mislabeling that ADR 0002 removed. A pace-intensity set, the `pi_*` analog computed
  from pace zones against threshold pace, is required alongside the pace load columns, and per-sport HR zones do not fix
  it.
- The honesty caveat from ADR 0002 carries over intact. Pace, HR and CSS numbers are only as good as the thresholds
  feeding them, so trust the direction rather than the decimals and caveat estimated thresholds.

## Migration story

The three data tiers of ADR 0000 mean that this large capability change touches disk in a deliberately small way, and
only one of the four items below is a real migration. Do not write a data-transform migration for the metrics.

1. A schema migration is needed, and it covers more than columns. The new `activity_metrics` columns are `ngp` and
   `threshold_pace_used`, which are the pace analogs of NP and `ftp_used`, a pace-intensity `pi_*` set, which is the
   analog of the power-intensity split described in the consequences above, and a best-sustained-pace column, which is
   the analog of `best_20min_w` and lets `threshold_pace_<sport>` derive itself with no config. Bump `schema_version`
   and append to `run_migrations!`. Two of these apparently additive decisions need the same scalar to per-sport CASE
   plumbing that FTP already needed, rather than only columns.
   - Per-sport HR zones, from Decision 4. `compute_missing_metrics!` threads one global `ZoneBounds` and compares a
     scalar `zones_sig(zb)` in its invalidation WHERE clause. Making zones per-sport needs a `zones_sig_case!` SQL CASE,
     like `sport_ftp_case!`, and per-row `zb` resolution, because otherwise rows either never invalidate or recompute on
     every run.
   - Pace provenance, from Decision 2. The new `load_model` strings (`ngp`/`rtss`/`css`) must join every
     `load_model IN(...)` list, meaning the measured set, the `doctor` confidence tiers and the catch-all `non` bucket,
     and they must be declared high (measured) like power. Miss one and distance-measured pace silently reports as
     unmeasured. Since #196 those lists live in `Report.roc` as the `high/medium/low_models_sql` constants and every
     reader interpolates them, doctor's tiers in `ReportHealth.roc` included, so it is a one-line edit there. Grep the
     tree before believing that, because this line said "in `Report.roc`" until the split moved half of what it pointed
     at. `doctor`'s config-completeness check, which is the exact `hr_z1..z4_max` list, would need the new pace keys. It
     already counts per-sport HR overrides through `GLOB 'hr_z[1-4]_max_?*'`, and it reads derived FTP from
     `activity_metrics.ftp_used > 0` rather than from any `ftp_` config key. There is no `model_<sport>` key to learn,
     as the amendment on Decision 3 records.

2. Computed data is recomputed rather than transformed. `activity_metrics` and `daily_load` are the disposable computed
   tier, so bumping the `metrics_rev` constant makes the next `analyze` rebuild every row under the new ladder and
   model. There is no backfill script and no data transform, because the recompute-invalidation story does the work
   already. That story compares `ftp_used`, `zones_used`, `metrics_rev` and the new pace and threshold inputs in
   `compute_missing_metrics!`. Any new metric input must be added to that WHERE-clause comparison, or it will not
   invalidate.

3. Mirror data is re-pulled if a field is missing. `activities` and `streams` are re-pullable. GAP needs the distance
   and altitude streams, which are already stored and backfilled, so only a sport that lacks a needed stream field calls
   for a `sync full` re-pull.

4. Config data changes minimally and non-destructively. New keys (`threshold_pace_<sport>`, `model_<sport>`, per-sport
   HR zones) are born empty, so they fall back to defaults or to zero-config derivation. The global `hr_z*_max` keys
   stay as the fallback, and nothing is moved destructively. The only real key rename in this space is the existing
   `ftp` to `ftp_ride` rename in schema v10, which is the template if any key ever has to move. Removing the `ftp_ride`
   hardcoding from the code (Decision 5) changes code rather than config data.

## Sequencing

The slices below are tracer bullets, and they ship in this order.

> The build is unblocked (roc-lang/roc#10469, fixed upstream by roc-lang/roc#10531). The ADR carries the durable
> sequencing, while the live, disposable working checklist of in-flight PRs and watch-items lives in GitHub issues
> rather than here. The scratch file quoted earlier has since been retired. Slice 1, which is per-sport HR zones,
> resolves the zone half of Decision 4 and the `ftp_ride` removal of Decision 5.

1. Add per-sport HR zones and remove the `ftp_ride` hardcoding. It comes first because it makes the whole HR-native
   majority, meaning the long tail of Strava sports, score correctly straight away, and because it is smaller than the
   pace rung.
2. Add run rTSS. Wire GAP into NGP, add `threshold_pace_run` with its zero-config derivation, and route
   `model_run = pace`.
3. Add swim sTSS and CSS. `threshold_pace_swim` holds CSS, there is no grade term, and swim HR is deprioritized because
   wrist HR in water is unreliable.

Each slice is independently shippable and independently useful.

## Update, 2026-09-17

`Sports.roc` no longer lives in the engine. It moved into a shared Roc package at `src/core/`, which also holds `Fmt`,
and both binaries import that package. The routing data and predicates named above are unchanged, so only the path a
reader follows to find them has moved. ADR 0016 records the layer table that governs the imports, and ADR 0017 records
what may live in the package.

## Update, 2026-12-10: speed on a GPS stream (#863)

Every stored pace number reads one graded 1 Hz speed series, `Pace.pace_speed_1s`: the 5-, 10- and 20-minute bests and
the bests after 30, 60 and 90 moving minutes, the threshold pace derived from the 20-minute best, NGP and the rTSS or
sTSS it scores, the pace intensity split, and pace decoupling. A GPS stream moves its distance a few metres at a time,
with samples one to three seconds apart, so every sample that comes before the next step repeats the last distance. Read
as recorded, each such second gains no distance, the series drops it as a stop, and the step that follows is credited to
its last second alone. The series then reads faster than the distance covered over the same seconds, and the slower the
pace, the larger the error. NGP raises speed to the fourth power, so the spikes inflate it more than they inflate a
best.

The series collapses those stretches before it resamples, by the rule interval detection uses (ADR 0008). A stretch
without distance gained, from the sample that last gained to the one that next gains, keeps only its first sample when
it is no longer than the sport's still bound (`Pace.pace_still_s`), so the resampler spreads the next step over the
whole stretch. A window's mean speed over the series is then the distance it covered over its seconds. A longer stretch
is a stop and stays out of the series, as before. The still bound is the 10 s fill bound for every sport but swimming,
whose bound is a turn (5 s): a rest at the wall is a stretch without distance gained too, and bridging it would turn a
set of fast lengths with rests into one sustained swim. Splits, distances and every value displayed from the stream
still read the stream as recorded.

The measurements behind the choice, taken before the change. On a real GPS run (24% of samples repeat the last distance,
steps of 7.4 m, 2.86 m/s over its moving time), the best 5-, 10- and 20-minute speeds read 3.64, 3.60 and 3.55 m/s as
recorded and 3.04, 3.03 and 2.98 m/s collapsed, the same as the distance covered over the best wall-clock window (3.05,
3.03 and 2.98 m/s). On the `phone-runner` fake athlete, the 20-minute best of an easy run read 31% faster than the run's
pace as recorded and within 1% collapsed. The derived threshold read 7% faster than 0.95 of the speed the fixture was
built with, and 2% slower collapsed, where stops inside a threshold block shorten its best 20 minutes. Its summed rTSS
was 33% above the load the fixture's own paces score against the collapsed threshold, and within 0.5% of it collapsed.
Collapsing only the bests and leaving NGP on the recorded stream scored that load 61% high, so the whole series reads
the collapsed stream. `tools/fake-athletes.sh` (`pace_check`) holds the fake athlete to its built paces, and
`metrics_rev` 45 rescores history.

## Update, 2026-12-10: rides never score on speed (#888)

The pace rung is for sports whose speed follows the athlete's effort. A rider's speed depends on wind, grade, drafting
and surface more than on effort, and on an e-bike on the motor, so no cycling type scores on it. `Sports.speed_scores`
is the one gate: it is false for every type in `Sports.cycling_types` (the ride family, `EBikeRide`,
`EMountainBikeRide`, `Velomobile` and `Handcycle`) and for every strength-like type, and true for the other endurance
sports. The ladder for a ride is power, then heart rate, then session-RPE, then relative effort, and a ride with none of
them is unscored rather than scored on speed. The same gate keeps a ride out of the pace intensity split, so a ride
without power is split by its heart rate or not at all (ADR 0025), and `Analyze.period_threshold_sql` stores no
threshold speed for a cycling type (`Sports.speed_scores_sql`), so `threshold_pace_used` is 0 on every ride and the
threshold speed `pace-curve` reports for one is 0. A ride's speed bests are still stored and drawn, since they describe
the ride; only scoring stops reading them, and the window's career page for cycling, with no power threshold to draw,
says there is no threshold for rides without power. TrainingPeaks scores rides the same way, with power and else heart
rate, and keeps pace-based scores for running and swimming.

Measured on a real history of 527 rides: 61 rides without power scored on the pace rung, against a threshold speed set
by an indoor bike's virtual speed, and summed 4,112. Under this rule 43 of them score on heart rate (3,196 became
3,511), 14 on relative effort (689 became 1,054), and 4 with neither heart rate, a rating nor relative effort are
unscored (227 became 0). The 447 rides scored on power and every session of every other sport kept the same load, model
and split. `metrics_rev` 46 rescores history.

## Update, 2026-12-10: only running, rowing and swimming score on speed (#895)

The pace rung is for the sports whose speed follows the athlete's effort, and the rule for rides above extends to every
sport type: `Sports.speed_scores` is true only for the types in `Sports.speed_scored_types`, the run, rowing and swim
families (`Run`, `VirtualRun`, `TrailRun`, `Rowing`, `VirtualRow`, `Swim`, `OpenWaterSwim`), and false for every other
type, a type Strava adds later included. Running and swimming have published pace scores (rTSS, sTSS), and an erg's
split is the stroke work the machine measures. Strava's `Rowing` type holds rows on the water as well as on an erg; the
indoor flag sync stores tells them apart, and a row on the water leaves the pace rung by the rule for where a session
was recorded (#878, below). Every other sport's speed depends on something besides effort: the ground on a walk or a
hike, gravity and lifts on skis, wind on a sail or a board, the game in a ball sport. This is what the table under "Four
scoring models cover every sport" intended, with hiking and the long tail on heart rate. The ladder for those sports is
power, then heart rate, then session-RPE, then relative effort, and a session with none of them is unscored rather than
scored on speed. `Analyze.period_threshold_sql` stores a threshold speed only for a type `Sports.speed_scores_sql`
names, so `threshold_pace_used` is 0 for every other sport, a strength-like session's included, and the threshold speed
`pace-curve` reports for a walk or a hike is 0. Their speed bests are still stored and drawn; the window's pace curve
for walking or hiking says there is no threshold pace and names what scores the session instead.

Measured on the `phone-runner` fake athlete, given 60 walks, 20 hikes and 12 ski days recorded by the same phone without
a strap: all 92 scored on the pace rung against a threshold speed derived from themselves, summing 6,906 (58 to 65 an
hour), and under this rule all 92 are unscored, since they carry no heart rate, rating or relative effort. Its 180 runs
kept the same load, model, threshold and split, and every other fake athlete and a real history of 827 sessions with no
walk, hike or ski day kept every metrics column. `metrics_rev` 47 rescores history.

## Update, 2026-12-10: a session with no signal fills from the athlete's own median (#897)

Since rides (#888) and then every sport but running, rowing and swimming (#895) stopped scoring on speed, a session with
no power, no heart rate, no rating and no relative effort was unscored and added nothing to fitness. That is honest
about the session, and it undercounts an athlete who usually records one of those signals and missed it once: on the
`phone-runner` fake athlete, 92 walks, hikes and ski days recorded without a strap took its fitness from 53.7 to 25.6.

Such a session now fills from the athlete's own measured sessions of the same sport (`Scoring.fill_load`). Its load is
the median load per hour of that athlete's sessions of the same sport type that started in the 90 days before it, to the
second, times its own moving time, where a measured session is one scored by a rung that read something it recorded:
power, pace, heart rate, session-RPE or relative effort (`Scoring.recorded_load_models`). The fill applies only to a
sport with no pace rung (`Sports.speed_scores` false) and only when at least five measured sessions of that sport type
fall in the window; with fewer, the session stays unscored, and so does one with an empty sport type, no moving time or
a start that does not read as a time. A sport type no table names fills from its own sessions like any other. The median
is the athlete's own, never a population figure or a published estimate for the activity, so the fill invents nothing
the athlete's data does not already say about how that sport usually goes for them. The ladder for a sport without a
pace rung reads power, then heart rate, then session-RPE, then relative effort, then the athlete's median, else
unscored.

A filled session carries its own `load_model`, `imputed`, whose confidence is low (`Scoring.low_load_models`, beside
relative effort). It counts toward the day's load and so toward fitness, fatigue and form, and toward nothing else. The
fill writes only the row's load and `load_model`; every other column is what the ladder stored from the session itself,
so it never sets or feeds a threshold, a best, a power or pace curve, the intensity split, interval detection or
decoupling. `top tss` ranks a filled session at 0, so no session is ranked a best on a load it did not record, and a
filled session never feeds another session's median.

Analyze decides the fill after its scoring passes and before it rebuilds the daily load, on every run and on every
sync's settle (`Analyze.fill_unsignalled!`, `Scoring.fill_writes`). It reads every scored session of each sport that
holds a session the ladder left with nothing (`none` with no power number, or `imputed`), and writes the filled load
under `imputed`, or an unscored 0 under `none` when the floor is not met, wherever the stored row differs. Because it
reruns from the measured sessions as they stand, its inputs need no recorded `*_used` columns: a measured session that
enters or leaves a window, or is rescored, moves the median at the next analyze. Anything measured on the session itself
replaces the fill, because that signal wins the ladder when analyze rescores the session (a rating deletes its metrics
row, an arriving stream does too, and a changed summary input rescores it by comparison), and a session the ladder
scores is never written by the fill. The e2e suite pins a fifth measured walk filling, a walk inside only one window
moving only that median, a rating replacing a fill, the row's other columns unchanged, and `top tss` leaving filled
walks out. `tools/fake-athletes.sh` holds every shape to a median the check computes in SQL apart from the engine
(`fill_check`).

Measured before and after on every fake athlete, the `phone-runner` shape now given a chest strap on every third walk,
three hikes in four and every other ski day so that strapless sessions have measured sessions of their sport to read: 35
of its 50 strapless sessions fill (30 of 40 walks, 4 of 5 hikes, 1 of 6 ski days, summing 2,515), the other 15 have
fewer than five measured sessions of their sport in the window and stay unscored, and its fitness today moves from 37.7
to 50.8 (at most 15.9 on any day). Every other shape keeps every metrics column and every interval: `nopower`'s 50
unrated lifts and `new`'s one lift have no measured lifting session to read, and the other sessions left unscored, on
`new` and `gaps`, are two runs, which have a pace rung, and a ride with power and no FTP. On a real history of 827
sessions, 5 of the 37 it left unscored fill: 4 rides with no power, heart rate, rating or relative effort (0 became 434)
and 1 Workout (0 became 28). Every other row keeps its load and model and every other column; the 13 rides with power
and no FTP, the 18 rows (a pace sport) and one lift with a single measured lift in its window stay unscored. Fitness
today moves from 54.0 to 54.4, and at most 7.4 on any day. `metrics_rev` 48 rescores history.

## Update, 2026-12-10: indoor and outdoor sessions are told apart (#878)

Strava's activity list carries `trainer`, "whether this activity was recorded on a training machine", and sync stores it
(schema v63). `Sports.setting` reads one source per session: a virtual type (`VirtualRide`, `VirtualRun`, `VirtualRow`)
is indoor by its name, any other type is indoor when the flag is true and outdoor when it is false, and a session listed
without the flag is unknown. Each rule below reads the setting this way, and each says what it does with an unknown one.

Speed. A treadmill's belt, an indoor bike's virtual road and a boat on wind and stream do not measure the speed the
other sessions of their type measure: a belt runs without air to push against, so it takes a 1% incline to match the
energy cost of running outdoors (Jones and Doust 1996, doi.org/10.1080/02640419608727729), a connected bike's distance
is a model of a model, and rowing reports world best times rather than records because wind and water change a boat's
speed (Binnie et al. 2023, doi.org/10.3389/fspor.2023.1101654). `Sports.speed_counts` decides whether a session's speed
counts toward its type's speed numbers. A `Rowing` session counts unless it was on the water, since an erg's split is
the machine's measure of stroke work; a `VirtualRun` or a `VirtualRow` counts, since every session of the type is on a
machine and its population is machines alone; every other type counts unless it was indoors. A session whose speed does
not count stores no speed best of any length, and no best after 30, 60 or 90 moving minutes, so it is in no threshold
speed, no pace curve, no critical speed and no pace durability, and it is not evidence in a pace window (ADR 0024). It
keeps its speed for itself: a treadmill run's NGP still scores the pace rung against the threshold the road runs set,
its pace still splits its intensity, and its intervals are still detected. A ride's speed scores nothing already (#888);
this rule takes an indoor ride's virtual speed, a class that posts as `Ride` included, out of the speed bests the pace
curve draws. An unknown session counts: the rule acts only on a flag Strava sent.

Rows on the water. A `Rowing` session the flag puts outdoors (`Sports.on_water`) has no threshold speed, so it never
reaches the pace rung, and its altitude is not graded, since water is flat. Its watts are read at an oarlock: against
one reference, oarlock meters read 8 to 48% low and a Concept2 erg 11 to 15% low (Holt et al. 2021,
doi.org/10.3389/fphys.2021.758015), two scales that do not meet, so rows on the water form a power population of their
own in `Analyze.period_ftp_sql` (both arms, the cold-start arm's first 60 days, and the tests in force), and the
family's figure today (`Db.derive_sport_ftp!`, `Db.test_in_force_today!`) leaves them out. Every surface that reads
power reads the same population (`Sports.power_population`, the key `RowingOnWater` for the rows on the water): the
`activity_power_ladder` view keys its rows by it, so `power-curve`, its CP fit and durability, the window's curves,
`tte` and an activity's W' balance never pool oarlock and erg watts. `stride power-curve <days> RowingOnWater` reports
the water's curve and the FTP its rows were scored against, and the window takes the key as a family
(`Bus.power_populations`), drawing and wording it as rowing (`Sports.population_family`); `doctor`'s
`ftp_derived_sports` counts it apart; the rowing family's figures (`power-curve Rowing`, `Db.derive_sport_ftp!`,
`Db.test_in_force_today!`) are the erg's, and the family's power spine in `monthly_threshold` carries the erg's FTP
alone. A `Rowing` session whose flag is unknown is scored as an erg row: it keeps the pace rung and joins the erg's
power population.

Rides. Indoor and outdoor power still share the ride family's FTP: on the same perceived effort riders held 208 W
outdoors and 163 W in the laboratory (Mieras et al. 2014, doi.org/10.1519/JSC.0000000000000384), and an indoor bike's
estimate drifts against pedals near threshold, but no history at hand holds outdoor measured power to set a split
against. Instead `doctor`, `summary` (`ftp.ftp_setting`) and `power-curve` (`ftp_setting`) state where the FTP came from
(`Db.ftp_setting!`): `set_by` is the setting of the session the FTP is read from, the marked test's when a test sets it
(`Thresholds.test_sets_threshold`, the one rule every surface reads: a test in force at least the derivation in whole
watts), else the session holding the window's highest best 20 minutes, and `none` with no FTP; `indoor`, `outdoor` and
`unknown` count the family's sessions with a 20-minute best in the derivation's 60 days. An unknown session is reported
as unknown, never as indoor or outdoor.

Both of the rules that change a number are a choice of population, not a new formula: the derivations, the ladder and
the factors are the published ones already recorded here and in ADR 0024. The trainer flag a metrics row was scored from
is one of its recorded inputs (`trainer_used`, schema v66), so a flag a later `stride sync --all` fills rescores the
row, and `metrics_rev` 50 rescores history.

Measured before and after on every fake athlete, three of them given the sessions the rules read, each listed as Strava
lists it: `phone-runner` 40 treadmill runs at 12% above the road's speed for the same effort, `rower` 20 rows on the
water with oarlock watts 20% below the erg's and 20 erg rows listed without the flag, and `rich` a third of its rides
indoors on a bike posting as `Ride` with a virtual distance, a fifth of its runs on a treadmill and a fifth listed
without the flag. On `phone-runner` the road runs' threshold today moves from 3.83 to 3.42 m/s, the 0.95 of the speed
the shape was built with, and its load from 10,975 to 13,712 on road runs and from 3,572 to 4,698 on treadmill runs,
which keep the pace rung. On `rower` the rows on the water had scored on the pace rung against their own boat speed (17)
or against the erg's FTP (3) and now score on power against their own population's FTP of 123 to 160 W, below the erg's
176 W, their load moving from 1,785 to 1,195; 52 erg rows lose a threshold speed that came from the boat. On `rich` its
run threshold today moves from 4.26 to 3.80 m/s, its ride pace curve from the bike's virtual 9.4 m/s to the road's 7.0,
and its ride FTP (247 W) is unchanged and reported as set outdoors, 2 indoor and 4 outdoor rides carrying a best in the
window. `new`, `nopower`, `hr-only`, `strength-only`, `flat`, `gaps`, `single-sport` and `swimmer` keep every metrics
column. A real history of 827 sessions holds 454 indoor and 62 outdoor `Ride`s, 11 outdoor `GravelRide`s, 219 indoor
rows, 1 treadmill run and 80 strength sessions, and none without the flag: 448 indoor rides and the treadmill run lose
their speed bests, its ride pace curve's 20-minute best moves from the bike's 10.48 m/s to the road's 7.65, and every
load, model, FTP and threshold is unchanged; its ride FTP of 235 W is reported as set indoors, 12 indoor and 0 outdoor
rides carrying a best in the window.

## Update, 2026-12-10: an unrated lift's heart rate is calibrated by the athlete's own ratings (#903)

A strength-class session (`Sports.class`) ranks the athlete's rating above heart rate, so a lift without a rating scores
on the heart-rate rung, and heart rate reads lifting low: it has no input for the load on the bar, which a session
rating rises with even as total work falls (Sweet et al. 2004). On a real history the heart-rate rung scored 0.69 of the
load the athlete's own rating scored on the 32 lifts carrying both, so the strength family's load per hour stepped up
when the rating habit began, with no change in training. Strava's API carries no perceived exertion to read instead.

Such a session now scores its heart-rate load times the median of (session-RPE load / heart-rate load) over the 20 rated
sessions with heart rate of the same sport family (`Sports.canonical`, so `WeightTraining` and `Workout` are one family
and `Crossfit`, `HighIntensityIntervalTraining`, `Yoga` and `Pilates` each their own) nearest to it in start time,
earlier or later; of two at the same distance the earlier comes first, and of two that started in the same second the
lower id, so the choice does not depend on the order rows are read (`Scoring.calibration_ratio`). A rated session with
no moving time scored no load and is no evidence of the ratio, so it is left out. The pool is the session's own family
because the relation between heart rate and rating is specific to the kind of session, so a family's own rated sessions
approximate it better than every strength-class session together. The athlete's own relation between heart rate and
rating is the best approximation available, and the sessions nearest in date represent it best at that point in their
training; reading later sessions as well as earlier ones lets the history before an athlete began rating be calibrated
by the ratings that came after. It applies only when at least five such sessions exist; with fewer, the session keeps
its heart-rate load under its heart-rate rung (`hr_zones` or `hr_avg`), and so does an undated one. The ratio is the
athlete's own, never a population factor, so this is an approximation under ADR 0026 rule 1. The ladder for a
strength-class sport reads power, then session-RPE, then heart rate calibrated by the athlete's ratings, else heart
rate, then relative effort, then the median fill, else unscored. Each metrics row stores its heart-rate rung's load
whichever rung scored it (`hr_load`, NULL without usable heart rate), which is how a rated session's heart rate is read.

A calibrated session carries its own `load_model`, `calibrated_hr`, whose confidence is low (`Scoring.low_load_models`).
It counts toward the day's load and so toward fitness, fatigue and form, and toward nothing else: the calibration writes
only the row's load and `load_model`, so no threshold, best, curve, intensity split, interval or decoupling reads it,
and `top tss` ranks a calibrated session at the load its heart rate read. A calibrated session never feeds a ratio; it
does feed the median fill, as a session that recorded its heart rate, at its calibrated load.

Analyze decides the calibration after its scoring passes and before the median fill and the daily load, on every run and
on every sync's settle (`Analyze.calibrate_unrated!`, `Scoring.calibration_writes`). It computes every unrated
strength-class session's calibration from the rated sessions as they stand and compares it with the stored load, writing
only rows that differ, so a rating added, changed or removed on any lift, earlier or later than an unrated one, moves
the unrated one at the next analyze without its row being deleted. A rating on the session itself replaces the
calibration: `rate` deletes the session's metrics row and the ladder scores it on session-RPE, which the calibration
never writes. The e2e suite pins four rated lifts leaving an unrated lift on its heart-rate load, a fifth rated a year
later calibrating it at the median, the day's load carrying it, its other columns unchanged, `top tss` ranking it by its
heart-rate load, a changed rating on the later lift moving it, and a rating replacing it. `tools/fake-athletes.sh` holds
every shape to the nearest-20 median the check computes in SQL apart from the engine (`calibration_check`).

The window labels the approximation where load shows, in the note the median fill writes: alone, "includes 12 sessions
scored from heart rate and your ratings"; beside filled sessions, one count naming both sources, "includes 47 sessions
scored from your usual effort or ratings".

Measured before and after on every fake athlete, the `strength-only` shape now given heart rate on most logged lifts and
a rating on about half, at a heart-rate-to-rating relation like the real one (median 0.71): all 51 of its unrated lifts
with heart rate are calibrated (2,182 became 3,223), their load per hour moving from 34.2 to 50.6 against 55.1 for its
rated lifts with heart rate; its 6 logged lifts with neither a strap nor a rating fill from a median that now reads the
calibrated lifts (330 became 367); its fitness today moves from 28.5 to 32.4, at most 5.0 on any day. Every other shape
keeps every metrics column and every daily load: `rich`'s 15 unrated yoga sessions with heart rate have no rated yoga to
read, and its lifts are all rated. On a real history of 827 sessions, all 39 unrated lifts with heart rate, every one
before the athlete's first rating, are calibrated from the 20 earliest rated lifts at a ratio of 1.49 (1,133 became
1,684), and the one lift filled from the median moves from 27 to 41. Strength load per hour before rating began moves
from 36.1 to 53.7 against 52.3 after, so the step at the rating habit goes from +45% to -3%. Every other metrics column
is unchanged; fitness today moves from 55.5 to 55.6, at most 2.8 on any day. `metrics_rev` 49 rescores history.

## Update, 2026-12-11: pool swims read Strava's laps (#887)

A pool swim reaches Strava as the device's laps: Garmin calls an interval "one or more consecutive lengths. A new
interval starts after a rest"
([Garmin swim terms](https://www8.garmin.com/manuals/webhelp/marqexpedition/EN-US/GUID-9481691E-B9E0-4793-BDF7-4F78D8703E2B.html)),
and Strava sums a pool swim's lap distances and the timer time of each lap "more than zero yards"
([Strava](https://support.strava.com/en-us/articles/15401830-swim-activities-on-strava)), so a rest at the wall arrives
as a lap of no distance. Its stream does not mark the rest: the pool stream quoted on Strava's developer forum has one
sample per length, none inside a rest, and a sample a second after the rest reading half a length on, so the rest's
interval gains distance and the turn bound above bridges it, spreading the rest over the next length.

Sync reads each swim's laps (`GET /activities/{id}/laps`, one read per swim, once; the `laps` mirror table, after the
routes in the same read window). A swim whose laps mark a rest (`core.Laps.marks_rest`: laps placed on the session's
clock, at least one rest and one interval) is read from its laps, the published method's own terms: TrainingPeaks'
normalized swim speed is distance over time "not including rest periods"
([TrainingPeaks](https://www.trainingpeaks.com/learn/articles/calculating-swimming-tss-score/)). Its speed series is
every second of an interval lap at that lap's distance over its elapsed time and no second inside a rest
(`Laps.speed_1s`), and its bests roll with a break of one second (`Laps.rest_break_s`), so every rest lap ends a stretch
whatever the stream's shape. Every pace number reads that series: the bests and the threshold derived from them, NGP and
the load, decoupling. The pace split counts each interval lap's elapsed seconds in the band of its speed and no rest
(`Intensity.lap_pace_intensity`). Its laps are its segments (`Intervals.lap_segments`): each interval as work at its
speed, each rest as a recovery, where Strava puts them, in place of detection. Laps are placed on the session's clock
when each starts no earlier than a second before the one before it ends: a lap's start is a whole-second local date and
its elapsed time whole seconds, each rounded on its own, so two laps that meet can overlap by a second, and a longer
overlap is refused (`Laps.placed`); the shared second is the earlier lap's, in the samples and the segments alike
(`Laps.spans`).

A pool swim's rests come from its laps. A swim whose laps are not stored (not fetched yet, or refused three times, which
doctor counts as `laps_retry_capped`), are refused as unplaced, or mark no rest is read from its stream as before: the
labelled approximation, since a stream sampled once a length bridges its rests. Every swim's metrics row says which
(`rests_from`, `laps` or `stream`), and `stride activity` and the window's trace heading report it (ADR 0009). Only a
session of the Swim family is read from its laps: the `lap_rows` view holds rows for swims alone, so both binaries agree
when a swim is retyped.

The pool's length is read where the stream records one sample per length: each interval lap's distance over the stream
samples between its start and end index that gain distance, known (`activity_metrics.pool_length_m`) only when every
interval lap gives the same length to the centimetre and every length took longer than a turn, which a stream sampled
every one to three seconds never does (`Intervals.pool_length`), and only for a swim whose stored route holds no
positions, since a pool swim records no GPS and an open-water swim does (`Intervals.pool_reading`; the row records its
route's state as `route_gps_used`, so a route arriving later rescores it). `stride activity` reports it
(`pool_length_m`, `pool_length_known`; the human screen names a 22.86 m pool as 25 yd), and the window draws such a
swim's pace from its laps, rests as gaps, with its laps listed in the splits' place under the pool's length. The metrics
row records the length of the laps body it was scored from (`laps_len_used`), so laps arriving rescore the swim.

Measured on the `swimmer` fake athlete (78 pool swims and 12 open-water ones, each pool swim with a lap per interval and
per rest), against TrainingPeaks' formula at the threshold in force: the 48 sessions of sets in 25 m and 25 yd pools
scored 2,383.6 against 2,980.7 (−20%) and now score 3,058.4 against 2,989.3 (+2.3%); all pool swims 3,928.9 against
4,630.2 (−15%), now 4,738.1 against 4,643.5 (+2.0%). The sets' 20-minute bests of 0.946 to 0.960 m/s, which ran through
their rests, are gone (no interval lasts 20 minutes), and 0 work segments became 768 work and 720 recovery segments, one
per lap. Every pool swim's split now covers its moving time and none of its rests (the sets read 24% easy before, their
rests counted as slow swimming). The threshold, 0.95 × the monthly 1,500 m's 20-minute best, moved from 1.046 to 1.045
m/s (that best is now the lap's 1.10051 m/s, against 1.10054 from the stream), which moved the open-water load 0.3%.
Every pool swim reads its built pool length; no open-water swim has one. Every other fake athlete keeps every metrics,
segment and daily-load row; `hr-only` and `rich` store a laps answer for each swim (60 and 52 reads, each a 404 stored
as `[]`). A real history of 827 sessions with no swim keeps every row. `tools/fake-athletes.sh` (`lap_check`) holds the
swimmer to its laps as segments, its 20-minute bests, its split and its pools, and `metrics_rev` 51 rescores history.

## Update, 2026-12-11: an erg's power and pace are one quantity (#879)

An erg's monitor measures the flywheel's power and displays the split that power implies. Concept2 states the relation
in its watts calculator (concept2.com/training/watts-calculator): watts = 2.80 / pace³ and pace = (2.80 / watts)^(1/3),
pace in seconds per metre, for its RowErg, SkiErg and BikeErg; at a speed v in metres per second that is 2.80 v³. The
pace rung scored a row as it scores a run, the square of NGP over 0.95 of the 20-minute best speed, and derived a rowing
threshold speed apart from the FTP, from a different population (sport type against family) under different tests, so
the two thresholds of one erg disagreed and a power test moved only one of them.

On an erg (`Sports.erg_paced`: `Rowing` and `VirtualRow`, not on the water) power and pace are one quantity, so the erg
has one threshold, its FTP in watts, on the scale its measured watts read:

- An erg of another make restates its power with another constant. One real history's erg, not a Concept2, reads its
  watts at 1.095 times Concept2's formula at its distance's pace (the median of 19,761 thirty-second stretches over 219
  rows; the 10th to 90th percentiles 1.079 to 1.112). So each row that records both watts and distance stores its ratio,
  its measured normalized power over the normalized power of the Concept2 watts its pace restates (`erg_ratio`), and the
  athlete's erg scale at a session is the median ratio of the 20 such rows nearest it in start time, the earlier and
  then the lower id first at an equal distance, once at least 5 exist (`Scoring.erg_scale`, read from the rows in time
  order around the session, never by sorting the history), the same nearest-rows rule the calibration of unrated lifts
  follows. An erg row stores the scale it was scored with (`erg_scale`), and `stride activity` reports it (`erg_scale`,
  `erg_scale_known`). Once the scoring passes settle, a row whose stored scale is not the one its nearest rows now give
  is marked for rescoring (`Analyze.erg_rescale!`).
- Until the scale is known, the FTP is derived from one kind of row, so it reads one scale (`Scoring.erg_kind`): the
  rows with a distance stream when any exist, every one of them, measured watts or not, scoring and setting its power
  bests on the Concept2 watts its pace restates (such a row stores no scale, and its load model, `erg_pace`, says pace
  scored it); else the rows with watts alone, on their watts. A row of the other kind, watts and no distance while rows
  with distance exist, still scores on its watts against that FTP but sets no power best, and its power load carries its
  own `load_model`, `erg_unverified`, low confidence, since its scale against the FTP's is not known; `doctor` counts it
  under `scored_by`. Once the scale is known, a row that records watts scores on them, and a row that records none reads
  its 1 Hz speed series as Concept2 watts times the scale (`Scoring.erg_watts_pairs`). Those watts give it its power
  bests (the 20-minute best, the curve, the durability bests), so it joins the one population the FTP is derived over on
  one scale, under ADR 0024's evidence rule. Once the scoring passes settle, a row whose label no longer matches whether
  rows with distance exist is rescored with the scales (`Analyze.erg_rescale!`). Rows on the water keep their own
  population and no threshold speed.
- The erg's threshold speed is the speed whose Concept2 watts are the FTP over the scale (`Scoring.concept2_speed`),
  never derived from its speeds apart: analyze stores it from the FTP in force, the recompute holds it to the stored FTP
  and scale, and `Db.derive_family_threshold_speed!` gives it from today's FTP and scale, so `pace-curve`, the
  projection and a power test that raises the FTP all move it. No pace test kind can be marked on a row
  (`test_wrong_sport`).
- The pace rung scores the normalized power of those watts against the FTP with the power formula, under its own
  `load_model`, `erg_pace`, with the power rung's plausibility bound. Its confidence is high, beside `rtss`: the split
  is the monitor's restatement of measured flywheel power, read by a published formula on the athlete's own measured
  scale. The stored normalized power and intensity factor stay the power rung's.
- A second faster than 10 m/s (`Scoring.erg_max_speed`, a 0:50 split, 2,800 W) is a recording fault and is dropped
  before it becomes watts, as heart rate outside 35 to 220 bpm is. A fault spread over a few seconds stays under that
  cap, so every second of three consecutive ones averaging faster than 9.0 m/s (`Scoring.erg_record_speed`, 2,041 W) is
  dropped too. That clears the highest erg power on record, the 1,818 W peak of a 12.1 s 100 m on a Concept2 with slides
  (boxrox.com/?p=235528), 8.66 m/s by the formula, and no three seconds average more than any stroke's peak. Both limits
  are physical: a sprint, a power ten or a piece with stops between its intervals is kept however fast it is against the
  rowing around it.
- The intensity split reads the signal the load was scored from (`Scoring.split_source`): a row scored `erg_pace` and a
  row without watts split on their scaled Concept2 watts against the FTP, in the power split's bands, and a `/500m`
  target prices against the FTP the same way, its plausibility bound read on the ratio of the watts.

Interval detection and decoupling still read no speed for a row (`Sports.pace_routed`), and heart rate still splits a
row whose stream carries it (ADR 0025).

Measured before and after on every fake athlete. The `rower` shape is now given what a real erg records
(`tools/fake-athletes.sh`): an erg whose watts read 1.095 times Concept2's formula, each row carrying a distance stream
stepped once a stroke and off by up to 0.2 m a stroke, as Concept2's stroke data records distance, and 40 of its rows
recorded a second time with that distance alone and no power. Those 40 scored on the squared pace rule summing 4,026.1,
1.71 times the 2,350.8 their twins with power score, split 0% easy, 61.2% moderate and 38.8% hard against the power
twins' 87.8%, 6.9% and 5.3%; they now score 2,350.7 at the scale the shape's rows measure, 1.089 (each from 0.5% below
to 0.9% above its twin), split 87.2%, 5.6% and 7.3%, and the FTP is unchanged, the twins' bests reading on the measured
scale. The Concept2 watts of the threshold speed moved from 0.826 of the FTP to the FTP over the scale on the 210 erg
rows that carry both. Fitness today moves from 29.9 to 29.7, and at most 11.4 on any day. `rich` (rows with watts and no
distance) and `nopower` now store the FTP's speed as the rowing threshold speed on 60 and 2 rows, and keep every other
column and every day's load; `new`, `phone-runner`, `hr-only`, `strength-only`, `flat`, `gaps`, `single-sport`,
`swimmer` and `beginner` (whose five rows carry distance and heart rate, no watts, and no threshold evidence, so heart
rate scores them) keep every metrics column and every day's load.

A real history of 827 sessions holds 219 indoor rows from an erg that is not a Concept2, each with watts and a 1 Hz
distance stream; their stored ratios run from 1.053 to 1.105, median 1.093, and their scale from 1.086 to 1.096. 213
rows score on power and 6 on heart rate, and every load, model, FTP, split and day of fitness is unchanged. The
threshold speed of the 213 rows with an FTP becomes the FTP's over the scale: on the latest of them (FTP 134 W, scale
1.090) 2:26.9 per 500 m becomes 2:21.7, and over all 213 the mean moves from 2:28.2 to 2:22.8. With the watts removed
from every other row (106 rows), 102 of them now score `erg_pace` at 6,822.6 against the 6,792.7 their watts scored
(1.004 times; each from 1.2% below to 2.4% above), split 14.0% easy against 13.1%, and the FTP in force moves 0.2% on
average. With the watts removed from all 213, no row measures power, the scale is Concept2's formula alone, and they
score 14,198.5 against 14,180.9 on power (1.001 times), split 14.8% easy against 12.5%, against an FTP from their pace
of 121.1 W where their watts give 132.4 W, where the squared rule had scored them 16,348.2 (1.15 times) with a split of
0.5% easy; the row whose distance stream jumps 26 m in one second keeps `erg_pace`, its seconds past the 10 m/s cap
dropped. `tools/fake-athletes.sh` (`erg_check`) holds every shape to the one threshold, to the scale, to scoring a row
with no power as Concept2 watts and to each twin's load and the twins' split, and `metrics_rev` 52 rescores history.

## Update, 2026-12-12: every session is read as working and resting (#926)

A beginner's session mixes working and resting: a run/walk's running and walking, an erg's strokes and pauses, a swim's
lengths and rests at the wall, a ride's pedalling, coasting and stops. Each session is now read second by second as
working and resting stretches, and its metrics row stores the signal it was read by (`work_basis`) or why it was not
(`work_reason`), its working and resting seconds, its longest continuous working stretch, and the working stretches'
speed, watts and heart rate. Nothing is scored from it; it describes how much of a session was work.

Each sport is read from one signal, in a fixed order, and the signal is stored, as a swim's `rests_from` is:

- A run by its cadence: Strava's API sends a run's cadence as strides a minute, half the steps its app shows. Brisk
  walking reaches 130 steps a minute at 6 METs (Tudor-Locke et al. 2019, CADENCE-Adults, Int J Behav Nutr Phys Act
  16:8), so 70 strides (140 steps) a minute and over is running. Without cadence, by its speed: the preferred
  walk-to-run transition sits near 2 m/s (Hreljac 1993, Med Sci Sports Exerc 25(10):1158), and mean comfortable walking
  speed is 0.94 m/s in the slowest adult group (Bohannon and Andrews 2011, Physiotherapy 97(3):182), so 2 m/s and over
  is running and under 0.5 m/s is standing. Both boundaries are labelled best approximations (ADR 0026): a slow jog can
  sit under 2 m/s.
- An erg by its stroke rate, above zero rowing; without it, an erg's distance, gained or not.
- A swim by laps that mark a rest; without them, its stream, where 6 s or more without distance gained is a rest (a turn
  is shorter).
- A ride by its measured watts, above zero pedalling; without them, its cadence.

A stretch shorter than 15 s joins a neighbour, so a GPS jump, a turn or a coasting stroke does not break a stretch; a
swim keeps its lengths whatever their length, and its laps as marked. A run read by its speed is read on its speed
smoothed over 11 s, with a watch's 7 m GPS steps bridged as the stored pace numbers bridge them; each stretch is then
judged on its own mean speed, and one within a GPS step's error of the boundary (7 m over its length) joins the
neighbour whose speed it is nearer. A walk break read by speed must also average a walker's speed, 0.5 m/s or more and
under 2 m/s by more than that error. A walk break is a resting stretch of 30 s or more mostly walked: half Couch to 5K's
shortest walk, and longer than a short stop the GPS bridging leaves at a walker's speed. A run is a run/walk when walk
breaks lie in two or more of the gaps between its working stretches, or in one gap holding at least a twentieth of the
seconds from its first working stretch to the end of its last, so a run with one short walk break is a run (ADR 0024's
update of 2026-12-13 gives the sources). The lengths and the twentieth are labelled best approximations.

Sparse recordings are read through. Garmin's Smart recording "records key points where you change direction, pace, or
heart rate" (Forerunner 230 owner's manual), so the interval between two of its samples is a stretch in which nothing
changed. A recording's samples are bridged up to twice its median interval, at least the 10 s fill bound and at most the
30 s the engine credits as training time anywhere; a swim's per-length stream keeps its 120 s bound. Twice the median is
a labelled best approximation: no device documentation states how far apart Smart recording's samples fall. A longer gap
is a pause, neither working nor resting. A session whose median interval is longer than its bound is not read, and says
it is too sparse. The bests, and the speed that scores a session, read by the same bound (ADR 0024's update of
2026-12-12 and this record's of 2026-12-24).

The beginner fake athlete's runs follow Couch to 5K recorded in Smart mode, and her build fails unless each run's
working seconds are those it was built with and the share of her runs spent running grows by more than 30 points from
her first four weeks to her last four, and unless `doctor` and `summary` show it as the work-share marker. A run's
efficiency marker reads its working stretches' speed a heartbeat alone, so a run/walk that walks less is not read as
running more efficiently. `metrics_rev` 54 rescores history under it.

Three limits on what the reading claims. A ride coasting on the move is working and only a stop is rest, since a
descent's freewheeling is riding, not resting. A run read by speed alone is split at the athlete's own two paces when
its speeds on the move fall in two modes (Otsu's split, taken when Ashman's D of the two classes exceeds 2, Ashman, Bird
and Zepf 1994), else at 2 m/s; at one pace between 1.7 and 2.3 m/s, where a beginner's jog and a brisk walk overlap, its
share is not told (`uncertain_speed`), and its speed and heart rate are its seconds on the move. Each edge between two
stretches falls somewhere in the sample interval that ends at the first sample of the stretch after it, so it is known
to within that interval less a second: exactly at 1 Hz, and to within the spacing where a sparse recording has no sample
at the change. The stored working seconds and longest stretch carry the sum of their edges' errors (`work_err_s`,
`work_longest_err_s`, beside the median spacing `work_spacing_s`); a stretch no longer than its two edges' error is
unresolved and only widens the error, and the share is not told (`too_coarse`) when more than half the working stretches
are unresolved, so one stop at a light never blanks a session. The 1.7 to 2.3 m/s band and the use of the athlete's own
split are labelled best approximations. The work-share marker is judged by the athlete, not by each session: it shows
for a sport and place whose sessions in the earlier half of its 90 days were all scored against no threshold, neither an
FTP nor a threshold pace (ADR 0024's beginner, whose progress is the working part of each session growing, where a
trained athlete's share follows the route), and then reads every session of it, those after a threshold set mid-window
included. Once the earlier half holds a session scored against a threshold the line stops, and the marker's
`reason_code` `threshold` names the date (ADR 0009).

## Update, 2026-12-13: open-water swims and walks on a GPS stream (#874)

Strava lists a pool swim and an open-water swim as one sport type, `Swim` (its `SportType` enum has no other swimming
value), and tells them apart by GPS: an indoor swim shows a laps view and no map, an outdoor swim a GPS map
([Strava](https://support.strava.com/en-us/articles/15401830-swim-activities-on-strava)). Stride reads the same signal
where the pool length reads it: a swim whose stored route holds positions is an open-water swim (`Pace.recorded`,
`Sampled`), and every other swim, one whose route is not stored yet included, is read as a pool swim (`Lengths`). A pool
swim's stream steps by a length and keeps the length, turn and break bounds above. An open-water swim's stream is a
wrist GPS's sampled distance, which is how a run's is recorded, so it takes a run's bound, its 30 s break and its
reading between samples on a sparse recording, and its held signals bridge its recording's bound.

Two sampled streams hold stretches without distance gained that are longer than the 10 s fill bound and are not stops.
An open-water swim's GPS loses its fix under water: "GPS signal will be lost every time the watch is underwater"
(Suunto), the watch regaining a fix only while the arm clears the water
([DC Rainmaker](https://www.dcrainmaker.com/2021/08/massive-openwater-accuracy.html)), so its distance holds and then
jumps on by what was swum. A walk's or a hike's GPS distance moves a step at a time, and one step takes longer the
slower the walk and the steeper the climb. Read with the fill bound, each such stretch past it was a stop, its seconds
dropped and the step after it credited to its last sample interval, so the stretch read as a spike and the window around
it as faster than the distance it covered. A pool swim's 5 s turn bound read an open-water swim the same way, and its 6
s break ended its bests at every lost fix.

Those two streams read a stretch by what its end gains (`Pace.pace_still`: `Covered` for an open-water swim, `Climbed`
for a walk or a hike). The seconds the closing gain takes at the pace around the stretch are its moving seconds, and the
rest of the stretch is the time its gain does not account for. That rest is read by the rule a run's stream is read by:
up to the fill bound it is a GPS step not yet taken, so the step is spread over the whole stretch, and past it the
stretch is a stop of that many seconds, the closing step spread over its moving seconds alone. A stretch longer than 30
s, the longest gap the engine credits as training time anywhere, is a stop whatever it gains. The run's rule is this one
with no seconds accounted for, and at a run's pace a step is crossed in a second or two, so runs, rides and rows keep
the fill bound as before. The pace around a stretch is the recording's own median speed between gaining samples, a
labelled best approximation read from the athlete's own recording (ADR 0026): no device documentation states how long a
fix may be lost or a step may take.

A walk or a hike reads a stretch on a climb at the climb's own pace (`Pace.climb_speed`, #1030). A climb walked far
slower than the recording's median, ten minutes at 0.35 m/s on a 30% grade inside a hike at 1.3 m/s, steps its GPS
distance every 20 s, and read at the median each step left about two thirds of its stretch unaccounted for, so the climb
lost most of its seconds as stops and the hike's 5-minute grade-adjusted best read near 3 m/s. Each flank of a stretch,
the samples within 180 s before its first sample and those within 180 s after its last, climbs when it gains more than
10 m, and the stretch reads at the slower of the median and each climbing flank's distance over its seconds. Strava
counts elevation gain only once "climbing [occurs] consistently for more than 10 meters for activities without strong
barometric data", and 2 m with it
([Strava, Elevation on Strava FAQ](https://support.strava.com/hc/en-us/articles/115001294564-Elevation-on-Strava-FAQ)),
so 10 m is a gain the noise of a phone's elevation does not make; the 180 s is a labelled best approximation, long
enough that a step every 20 s on a 30% grade gains more than 10 m in it. Only the flanks' height counts, never the
stretch's own, so a stand drifting in elevation reads at the median and stays a stop, and a stand on a climb reads at
the climb's pace, which its closing step covers in the seconds that step takes, so it too stays a stop past the fill
bound. The working and resting reader reads the same stretches, and counts a second beside a climb as walked when its
speed graded by the climb's grade over the flank (`Pace.climb_grade`, `Pace.minetti_ratio`) reaches the 0.5 m/s under
which a second on foot is standing. A walk's or a hike's moving time and bests move, never its load, which its speed
does not score; a run, a ride, a row and a swim read as before. The expects headed
`A steep, slow climb inside a hike is walked` and `A stand stays a stop whatever its elevation does` in
`src/cli/Curves.roc` and `A steep, slow climb inside a hike is hiked` in `src/cli/WorkRest.roc` hold the rule, and
`metrics_rev` 67 rescores history.

A walk's speed still scores no load (#895, above); its bests are stored and drawn, and now read the distance covered
over their seconds. An open-water swim's bests, NGP, sTSS, split, decoupling and pace segments read the same series. Its
interval detector reads that series too, where a pool swim's still reads its rests as slow lengths (ADR 0008). The
expects headed `Walks recorded by a phone's GPS`, `A stop at a light stays a stop` and
`An open-water swim recorded by a wrist's GPS` in `src/cli/Curves.roc` hold the rule on recordings built as the fake
athletes' are, and `metrics_rev` 57 rescores history.

## Update, 2026-12-13: a rating given on Strava's save screen scores the session (#1042)

Strava's save screen asks "How did that activity feel?" on a slider from 1 to 10, and its API sends the answer on the
activity's detail (`GET /activities/{id}`) as `perceived_exertion`, null until the athlete sets it, beside
`prefer_perceived_exertion`, true when the athlete asked Strava to score the session from the rating rather than from
heart rate. Neither key is in Strava's API reference, whose `DetailedActivity` and `SummaryActivity` name no rating. The
activity list sends both keys as null even for an activity whose detail holds a rating, so the detail is the only
source. The sentence in the update above saying Strava's API carries no perceived exertion is superseded.

Sync reads the detail of each activity of the last 31 days, the window the listing re-checks, in a details drain that
runs after the laps drain on what is left of the same read window and counts against the same read limits; a strength
session's detail comes with its description read, of any date, so it costs no second read. The rating is stored in
`activity_details`, a mirror table of its own, because the `activities` row is replaced each time the activity is
listed. A stored detail without a rating is read again while the activity stays in the window, since an athlete can rate
after saving, but not before a day has passed since its last read, and that re-read is maintenance a run never waits a
read window for; a stored rating is kept, so a rating changed on Strava later is read by `sync --all`, except a strength
session's of the window, whose detail every sync reads again with its description. An older activity's detail is read
only by `sync --all`, which reads every detail again: one read per activity of a whole history would spend most of a
day's read allowance, so a plain sync never owes it, and an athlete who rated a history on Strava runs `--all` once. A
404 stores a detail with no rating, and a body that is not UTF-8, not JSON, or holds a rating that is neither a number
nor null stores nothing, so the next sync asks again. A rating outside 1 to 10 reads as no rating.

A rating given with `stride rate` is judgment tier and always wins; a rating given on Strava is mirror tier, never
written over it, and scores only when there is no `stride rate` rating. Both score as session-RPE, hours × rating × 10,
at medium confidence, and `load_model` names the source: `session_rpe` for `stride rate`, `strava_rpe` for Strava. For
an endurance session the rating keeps its rung below heart rate, unless the athlete asked Strava to score that session
from the rating: then it moves above heart rate for that session, as asked, while power and pace keep theirs above it,
since they measure the output the rating reports. For a strength-class session either rating already ranks above heart
rate. Every reader that asks whether a session is rated, and how hard, reads the `session_ratings` view, which takes the
`stride rate` rating and else the Strava one: the calibration of unrated lifts, doctor's count of unrated strength
sessions, the weekly review, a planned session's RPE target and the session pages. Each metrics row stores the Strava
rating and preference it was scored from (`spe_used`), compared like every other input, so a rating that arrives later
rescores the row at the next analyze without deleting it. `metrics_rev` 59 rescores history.

Doctor counts the sessions scored from a Strava rating under their own model, and its unscored lines, like
`stride activity`'s, name a rating on Strava's save screen beside `stride rate`.

Measured before and after on every fake athlete. The `walker` shape now rates one walk in four on Strava's save screen
at 3 of 10, and half of those are strapped walks asking Strava to score from the rating. `strength-only` rates a fifth
of its rated lifts on Strava too, two points harder and asking. Eleven shapes keep every metrics column and every daily
load. `rich` reads 71 details, its strength sessions' and those of its last 31 days, and still syncs in one
quarter-hour. In `strength-only` the 13 lifts rated both ways keep `session_rpe` at their `stride rate` rating. In
`walker` the sync reads the 21 details of the last 31 days, 9 of them rated. Of those, the 2 strapped walks that ask
move from `hr_zones` to `strava_rpe` (57.6 became 56.3), the 2 that do not ask keep `hr_zones`, and the 5 without a
strap move from the median fill to `strava_rpe` (116.2 became 112.5). Its older rated walks are not read and keep their
load. The fill reads a rated walk as a measured session, so 8 filled walks move with the median (182.0 became 181.5).
Its fitness today moves from 16.7 to 16.6, at most 0.09 on any day. On a real history of 828 sessions, which holds no
detail yet, every metrics column and every daily load is unchanged.

On that history the first sync after this change reads 17 details, those of the activities of the last 31 days outside
the strength family, beside its usual list page. A later plain sync reads the details of the new activities, and reads
again each detail of the window still stored without a rating whose last read is a day old. For an athlete who never
uses the slider that is every activity of the last 31 days, 17 here, once a day, whatever the number of syncs. Every one
of those reads is counted against the same read limits as the streams.

## Update, 2026-12-16: every curve is keyed by sport and setting (#1043)

The update above keeps a treadmill run's speed out of every speed number of its type, which keeps the road's numbers
clean and leaves an athlete whose runs moved onto a treadmill with no pace bests, no pace curve and no threshold pace
for them, and every view silent about why. Rides, rows and swims had each settled where a session was done in a way of
their own. One rule now does it for every sport.

**Settings.** Every session has a setting within its sport (`Sports.session_setting`, its SQL twin
`Sports.session_setting_sql`): a ride outdoors or indoors (the trainer flag, a virtual ride), a run outdoors or on a
treadmill (the trainer flag, a virtual run), a row on an erg or on the water (`Sports.on_water`, so a row whose flag is
unknown is an erg row), a swim in a pool or in open water (a stored route holding positions, the reading `Pace.recorded`
takes). A session whose flag is unknown is read at the family's default, the first of `Sports.settings`. Every curve,
best, efficiency, durability reading and the effort behind a curve's bests is keyed by (sport, setting): the ladder
views carry a `setting` column, `power-curve` and `pace-curve` take the setting after the sport and name it in
`setting`, and the window keeps one pill per sport with a setting toggle in the sport's own words when its sessions on
record were done at both. A treadmill run now stores its speed bests (`Sports.speed_stored`) for the treadmill setting,
where they never reach the road's numbers; an indoor ride, a treadmill trail run and a row on the water still store
none.

**Thresholds split only where the signal does.** Pace is read differently by setting: a belt's or a watch's estimate
against the road (Jones and Doust 1996, above), walls and turns against sighting and currents. So running's and
swimming's threshold paces are split into pace populations (`Sports.pace_population`, its SQL twin
`Sports.pace_population_sql`), one function that analyze's scoring and every threshold read today both call: a run or a
virtual run is its family at its setting, so a virtual run, a treadmill by its name, shares the treadmill runs'
population and the road's holds road runs alone; a swim is its family at its setting; a trail run and an `OpenWaterSwim`
keep populations of their own. Every pace arm in `Analyze` (trailing, cold start, their evidence windows, the tests in
force) compares a session's population with the scored one's (`Analyze.pace_peer_sql`), a marked 5k or css test sets its
population's threshold alone, and `doctor` and `summary` give a family a pace row per population the window holds
(`Report.pace_rows`: `running`, `treadmill running`, `trail running`, `open water swimming`), so the row doctor prints
is the threshold its sessions are scored against, and a row whose own sessions are absent while the other setting holds
some says so (`other_setting`). Power is the same measure indoors and out, so a ride's FTP and an erg's stay one per
sport, as the update above decided; only the rows on the water keep their own, since an oarlock reads another scale. The
run family's month-close pace in `monthly_threshold` carries its setting, one spine per setting.

**No load is lost, and heart rate comes first.** A run or a swim whose own population has no threshold on its date,
while its family's at the other setting has one (`Analyze.cross_threshold_sql`, stored in `pace_cross_used` beside an
own `threshold_pace_used` of 0), scores from its heart rate when it has usable heart rate, since heart rate reads the
session itself while the other setting reads pace differently; only a session without heart rate is scored against the
other setting's threshold, under its own load model, `rtss_cross_setting`, read at low confidence: the athlete's own
threshold at the nearest setting is the best approximation the data supports (ADR 0026), and it is labelled as one
(`Scoring.cross_setting_ladder`). Every other rung keeps its place, and when neither setting has a threshold the session
falls to the rest of the ladder.

`schema_version` 78 rebuilds the views and adds `pace_cross_used`, and `metrics_rev` 60 rescores history.

Measured before and after on every fake athlete, each pair built the same day from one generator, `indoor-runner` added
(the beginner with her runs of the last four weeks on a treadmill, as a beginner who moves indoors for the winter
records them, on the same Garmin in Smart recording with no positions) and `phone-runner` given a trail run and a
virtual run every three weeks. `rich` (indoor and outdoor rides, erg rows, runs on and off a treadmill) keeps its FTP of
247 W and every ride's load; its 18 treadmill runs store their bests and, with no threshold of their own population and
heart rate on every one, move from `rtss` against the road's threshold (1,877.7) to `hr_zones` (1,426.6), fitness today
28.45 to 27.73. `phone-runner`'s 180 road runs and its trail runs keep every column; its 40 treadmill runs, which carry
no heart rate, store their bests (4.03 m/s), and the 35 that scored on the road's threshold move to `rtss_cross_setting`
at the same load (4,116.7); its 12 virtual runs, unscored before because their type alone set no threshold and had no
other setting, join the treadmill population and are scored against the road's threshold (1,483.0), fitness today 61.78
to 68.34; its running row today reads 3.419 m/s, the road runs' own and the threshold they are scored against, where the
family figure had pooled the virtual runs (3.762), and `treadmill running` and `trail running` rows say why they have
none (`no_hard_pace`). `rower` (erg and water rows) keeps every column, its water curve and FTP read as `Rowing water`
what `RowingOnWater` read. `swimmer`'s 12 open-water swims hold no pair of hard efforts of their own: the 6 with heart
rate move from the pooled critical swim speed to `hr_zones` (360.7 to 221.0), the 6 without to the pool's under
`rtss_cross_setting` at the same load (364.0), fitness today 30.50 to 30.11, and its pool swims keep every column;
`easy-swimmer` now has a pool row (`no_hard_400`) beside an open-water row naming her three sparse lake swims
(`too_sparse`), where one row had named those alone. `indoor-runner`'s 8 treadmill runs store their bests (2.50 m/s at
each rung, read between her samples as her road runs' are) at the same load; `stride pace-curve 28 Run` says her runs of
those weeks were on a treadmill and names `stride pace-curve 28 Run treadmill`, which draws them with their efficiency
and a stated reason for no threshold pace (`none_hard`), and doctor adds `treadmill running`. `beginner`, whose rides
are all indoors and runs all outdoors, and `new`, `nopower`, `strength-only`, `flat`, `gaps`, `easy-swimmer`'s sessions,
`walker`, `easy-hr` and `midblock` keep every column and every day of `daily_load`; an athlete with one setting per
sport sees no toggle. On a real history of 828 sessions, the one treadmill run stores its bests (2.98 m/s over 20
minutes) and every other column, all 529 rides' loads, models and FTPs included, and every day of `daily_load` is
unchanged.

## Update, 2026-12-18: a swim, a run or a row with no signal fills from the athlete's own median (#994)

The fill above applied only to a sport with no pace rung, on the view that a run, a row or a swim always has its pace to
score from. It does not when its population has no threshold pace on its date. A threshold pace derives only from a hard
effort (ADR 0024) or a marked test (ADR 0020), so an athlete who never swims or runs hard has none, and a swim or a run
that also carries no heart rate, rating or relative effort gave the ladder nothing to read. It was unscored. An unscored
session adds 0 to the day's load, so fitness, fatigue and form read as if it had not happened, which understates the
training of exactly the athlete ADR 0026 names: one who never trains hard. On the `easy-swimmer` fake athlete, who wears
a strap on every third swim, 32 of 47 swims were unscored and her fitness today read 1.4 from her 15 strapped swims
alone.

The fill now applies to every sport. A session the ladder leaves with nothing (`none` with no power number), a swim, a
run or a row with no threshold pace included, takes the median load per hour of the athlete's measured sessions of its
sport type that started in the 90 days before it, times its moving time, under `imputed`, when at least five stand
there, and stays unscored with fewer (`Scoring.fill_load`, `Analyze.fill_unsignalled!`). The pool is the sport type, as
for every other sport, not the setting: a pool swim and a lake swim are both `Swim`, a road run and a treadmill run both
`Run`, and a measured session's load per hour reads the athlete's effort whatever rung scored it, so a swim scored on
heart rate and one scored on its pace against a threshold both stand in the median. Everything else the fill decided
stands: the floor, the window, the low confidence, and that it writes only the row's load and `load_model`, so a filled
swim or run never sets or feeds a threshold, a best, a curve, the intensity split, an interval or decoupling, and its
pace is never scored against an invented threshold. Anything measured on the session replaces the fill as before: a
rating, a strap, or a threshold pace in force on its date, since the pace rung then scores it and the fill never writes
a session the ladder scored.

For runs this supersedes the outcome ADR 0024's update of 2026-12-13 (#876, #1033) recorded, that a run with no
threshold pace and nothing else to score it is unscored. An unscored session counts as zero load in fitness, which
understates the training the athlete did; the athlete's own median for the sport is the best approximation the data
supports (ADR 0026), and it is labelled as one.

A session the fill could not score says so with `unscored_reason_code` `too_few_measured` whatever its sport, a swim or
a run included (`Thresholds.unscored_reason_sql` tries it before `no_css` and `no_threshold_pace`, which remain for an
undated swim or run or one with no moving time). `doctor`'s `swims_without_css` and `runs_without_threshold` count the
swims and runs left unscored for want of a threshold pace, heart rate and five measured sessions to fill from.

An estimate says it is one wherever it shows. `activity` prints a line under an imputed session's load naming it the
athlete's median for the sport and what scores the session itself: a rating on Strava's save screen or
`stride rate <id> <1-10>`, and for a swim or a run the threshold pace from a hard effort or a marked test
(`RenderActivity.imputed_note`). `summary` counts the imputed sessions of each window and the load they carry
(`imputed_sessions`, `imputed_tss`), and of each sport in the 28-day mix, whose line says what scores one from the
session itself. `doctor`'s SCORING area carries an `estimated` item (`reason_code` `imputed`) counting them by sport
with the same steps, and leaves the area's verdict as it was. The THRESHOLDS rows of a swim or a run with no threshold
pace say what scores its sessions until one is set, and every unscored swim or run names the rating beside the threshold
pace.

The e2e suite pins a strapless swim with four measured swims before it unscored with `too_few_measured`, a fifth filling
it at the median per hour times its moving time, `activity` calling the load an estimate and naming `stride rate` and
`stride mark <id> css` with its id, and doctor's estimated item naming the css test. `tools/fake-athletes.sh` holds
every shape's fill to the median its check computes in SQL apart from the engine (`fill_check`), now for every sport.

Measured before and after on the fake athletes, each home built by the binary before this change and a copy of it
analyzed by this one: `easy-swimmer`: 24 of her 32 strapless swims fill (0 became 314.6), and the other 8, her first
weeks with fewer than five strapped swims before them, stay unscored with `too_few_measured`; her fitness today moves
from 1.36 to 4.52, at most 3.35 on any day. `phone-runner`: the 22 runs of its spell of strapless easy runs, which hold
no threshold pace, fill (0 became 1,822.9), its fitness up to 23.84 higher on a day of the spell and 68.34 to 68.37
today; its 12 trail runs, none of them measured, and 16 walks, hikes and ski days below the floor stay unscored.
`beginner`, `indoor-runner`, `walker`, `easy-hr`, `swimmer`, `rich`, `rower`, `strength-only`, `flat`, `new`, `gaps`,
`midblock`, `two-signal`, `ramp-low`, `ramp-high`, `odd-sports` and `lifter` keep every metrics column and every day of
`daily_load`: `rich`'s 26 strapless swims have fewer than five measured swims before them and stay unscored, as do
`gaps`' run and ride with no signal and `new`'s run and lift. On a real history of 832 sessions, which holds no swim and
no run, row or other session left unscored for want of a threshold pace, every metrics row and every day of `daily_load`
is unchanged, fitness today 53.18. `metrics_rev` 61 rescores history.

## Update, 2026-12-23: a lift scored on heart rate alone is labelled as such, and Workout can be declared lifting (#884)

The update of 2026-12-10 (#903) left an unrated strength-class session that the calibration cannot reach, one with fewer
than five rated sessions of its family with heart rate beside it, on its heart-rate load under its heart-rate rung's
name, `hr_zones` or `hr_avg`. Those are the names an endurance session scored on heart rate carries, at medium
confidence, so nothing told the athlete or the coach that the lift's load came from a signal that reads lifting low. Two
sources say it does. Sweet et al. 2004 (J Strength Cond Res 18(4):796, abstract read) found the session rating of a
resistance session rising with intensity while total work fell. Alexiou and Coutts 2008 (Int J Sports Physiol Perform
3(3):320, abstract read) compared session-RPE load with three heart-rate loads over 735 sessions of elite women soccer
players and found them closest in less intermittent, aerobic sessions; Haddad et al. 2017 (Front Neurosci 11:612, full
text read) tabulates that study's resistance training sessions at r = 0.25 to 0.52 against 0.49 to 0.82 for its matches
and its conditioning, speed and technical sessions.

Such a session now carries its own `load_model`, `hr_strength`, at low confidence (`Scoring.low_load_models`). Its load
does not change: it is the heart-rate rung's load, in TSS like the heart-rate rung's (`Scoring.tss_load_models`), so
every sum, fitness and form stays as it was. The calibration pass writes the label (`Analyze.calibrate_unrated!`,
`Scoring.calibration_writes`): it already compares every unrated strength-class session with heart rate with what the
ratings beside it say, on every analyze and every sync's settle, and it now writes `hr_strength` at the heart-rate load
where it writes no calibration. So a database relabels at its next analyze with no row deleted and no rescore, and
`metrics_rev` stays 64. A rating replaces it as it replaces the calibration, five rated sessions of the family with
heart rate move it to `calibrated_hr`, and losing them moves it back. It reads the session's heart rate, so the median
fill reads it as measured (`Scoring.recorded_load_models`), and it is one of the heart-rate models
(`Scoring.hr_load_models`) wherever those are read: the calibration's open set and doctor's count of lifts scored on
heart rate alone. `activity` prints under its load that heart rate reads strength work low and what scores it, doctor
lists it as "heart rate with no ratings to scale it", and `activities` and `doctor --json` name it.

Strava's generic `Workout` type, which its API reference's SportType enum lists beside `WeightTraining`, holds lifting
as well as classes worked by heart rate. ADR 0025's split leaves a Workout out only when it has recorded sets, so an
athlete who lifts under that type and logs no sets had the lifting's heart rate counted as easy time. The config key
`workout_is_lifting` (`on` or `off`, off unless on) declares the athlete's Workouts lifting: while it reads `on`, the
`activity_intensity` view leaves every Workout out of the share (`polarized` 0), read from the config table when the
view is read, so past sessions move at once and switching it off restores them. It changes no load, label or family, and
a hard Workout still counts as a hard day, since the hard-session rule reads every session. `schema_version` 82 rebuilds
the view. Doctor's SCORING area names the Workouts with no recorded sets and which side of the split they stand on, with
the command that moves them, and the window's settings offer the key beside the athlete's other settings.

## Update, 2026-12-23: walks, hikes and open-water swims are read as working and resting (#926)

The working and resting reader of the 2026-12-12 update read an open-water swim by the pool's rule, 6 s without distance
gained a rest at the wall, so every fix its watch lost under water for 6 s or more read as a rest, and it did not read
walks and hikes at all. Both are now read through the stop rule of the 2026-12-13 update (#874), the rule their stored
pace numbers already read them by, and each signal is stored in `work_basis` as the others are.

- An open-water swim, a swim whose stored route holds positions (`Pace.recorded`), is read by its GPS distance (`gps`)
  when it has no laps that mark a rest. A stretch without distance gained whose closing gain, at the recording's median
  speed, leaves more than the 10 s fill bound unaccounted for is a stop, and a stop is rest; a lost fix, whose jump
  covers it, is swimming. A second that gains distance is work.
- A walk or a hike is read by its speed, moving against stopped (`moving`), on its distance read through the same rule,
  so a GPS step not yet taken is motion. A second at 0.5 m/s or more is work, the speed under which a second on foot is
  standing (Bohannon and Andrews 2011, cited above), and below it a second is rest. A walk is not split at the running
  boundary, so its share is its time on the move.

Every stop that rule finds is longer than the fill bound, so both readings keep a resting stretch from 11 s and still
join a working stretch shorter than 15 s to a neighbour. One consequence is a labelled best approximation (ADR 0026):
the closing step of a short stand is spread over the stand with the step, so a hiker at 0.7 m/s, whose 7 m GPS step
takes 10 s, standing for 5 s reads that stretch, about 17 s, under 0.5 m/s and as a rest. The `activity` line calls a
walk's work walking and a hike's hiking, gives its pace and its longest continuous walk, and says
`not read: no distance stream` for one without distance. The work-share marker reads walks and hikes beside rides, runs,
rows and swims; a walker's stops at lights are too small a part of each walk for it, so it says she trains without
rests.

An erg row recorded with heart rate alone stays unread, with `no_signal`: the beginner fake athlete records her rows on
a Garmin Forerunner 230, whose owner's manual names a run, a ride and training indoors and no rowing profile or stroke
rate, so her rows carry neither a stroke rate nor an erg's distance and `activity` says so. A Concept2 monitor records
both, but nothing in her shape reaches Strava from one.

The expects headed `A walk on a phone's GPS` and `An open-water swim on a wrist's GPS` in `src/cli/WorkRest.roc` hold
the rules on recordings built as the fake athletes' are; the swimmer's, the walker's, the easy swimmer's and the
beginner's builds hold them on their shapes. Nothing is scored from the reading. `metrics_rev` 65 rescores history.

## Update, 2026-12-24: a run's grade is read over a distance (#1181)

Every grade the engine reads comes from one altitude, `Pace.grade_altitude`: the 1 Hz speed series
(`Pace.pace_speed_1s`) and so the pace bests, the threshold pace derived from the 20-minute best, NGP and the rTSS or
sTSS it scores, the pace intensity split, pace decoupling and interval detection, and the bests read between the samples
of a sparse recording (`Curves.sample_best`). Grade had been the rise between neighbouring samples over the distance
between them, a few metres at 1 Hz, so a metre of altitude noise read as a grade of tens of percent, and Minetti's cost
is convex near level: grade that swings both ways costs more than the level it averages. A watch or a phone without a
barometer reads its altitude from GPS, which wanders by metres within a minute, and on a flat course read that way the
running audit (#866) measured the threshold pace 7.5% and the summed load 9.6% high.

The method is published. De Smet, Verleysen, Francaux and Baijot (2018, doi.org/10.5220/0006937000560062) resample a
running course's altitude every metre of distance and take the grade at each metre as the mean altitude over the n
metres ahead less the mean over the n metres behind, over n; they chose 120 m for marathon courses recorded by
barometric watches. Documented tools read grade over a distance too: intervals.icu over a rolling 50 m
(forum.intervals.icu/t/gradient-charts-of-intervals-icu-vs-veloviewer/47871), NREL's GradeIT with a Savitzky-Golay
filter 600 ft wide on a 100 ft grid (github.com/NREL/gradeit, `docs/filters.md`), and pandas-xyz with one 35 m wide on a
5 m grid (github.com/aaron-schroeder/pandas-xyz, `z_smooth_distance`). Strava smooths elevation, more where there is no
barometer, and publishes no window (support.strava.com/hc/en-us/articles/216919447-Elevation). The engine reads de Smet
et al.'s grade on a 3 m grid, dividing by the distance between the two means' middles, so a window the recording's start
or end shortens still reads a straight climb exactly; the grades integrated from the recording's start are the altitude
every reader grades by, so the grade between any two samples is the mean of the grid's between them. A window in
distance holds at any sampling rate. Samples that gain no distance, a stop or a GPS's step back, drop the altitude they
move by, as the 1 Hz series already did at a stop, so a barometer's drift at a light is no climb. A recording without
altitude keeps the flat altitude its reader gives it, and a constant altitude reads level.

The reach, n, is a labelled best approximation (ADR 0026), 30 m. A climb's grade spreads over the reach either side of
its foot and its top, and where the ground beside it is covered far faster than the climb, as on a hike's steep climb,
the spread grade is walked at the faster pace and raises the flat's speed. Measured on the recordings the expects build
(a runner whose 20-minute block at 2.5 to 4 m/s sets the threshold that block and an easy hour are scored against, on a
flat course with a phone's altitude against the same course with a barometer's; the hike of `Curves.climb_hike`, a 30%
climb at 0.35 m/s between flats walked at 1.3 m/s, whose 5-minute best an expect holds within 3% of 1.3 m/s):

| Grade read                   | Threshold pace, phone over barometer | Load, phone over barometer | Hike's 5-minute best |
| ---------------------------- | ------------------------------------ | -------------------------- | -------------------- |
| between neighbouring samples | +5.3 to +8.7%                        | +2.5 to +5.3%              | 1.311 m/s            |
| over 30 m either side        | +1.3 to +1.8%                        | +0.7 to +1.2%              | 1.328 to 1.337 m/s   |
| over 45 m either side        | +0.8 to +0.9%                        | -0.1 to +0.3%              | 1.344 to 1.353 m/s   |
| over 60 m either side        | +0.4%                                | -0.5 to 0.0%               | 1.359 to 1.369 m/s   |

The issue asks for the phone's altitude to score within 1% of the barometer's in threshold pace and in load. A reach of
45 m or more meets it and spreads the hike's climb onto the flat beside it past the 3% its expect holds; 30 m keeps the
climb and leaves the threshold 1.3 to 1.8% high, about a fifth of what neighbouring samples gave. On the same recordings
a barometer's altitude moves threshold and load less than 0.3% from a course with no altitude. A hill keeps its rise to
the centimetre; a climb longer than the reach reads its own grade in its middle; and on a flat 3 km a climb of 60 m at
15%, 100 m at 10%, 200 m at 8% or 400 m at 6% keeps the course's flat-equivalent distance within 0.2% of the clean
profile's, the steepest losing part of the extra cost Minetti's convex curve gives it. A rolling course of 5 m either
way every 400 m keeps its cost within half of 1%, and one every 200 m, at up to 16%, within 2.5%. A 2% climb recorded in
whole metres reads within half of 1% of the straight climb, where neighbouring samples read it over 3% high. The expects
headed `A flat 3 km at 3 m/s with a phone's altitude`, `A hill keeps its rise` and
`A rolling course keeps its average cost` in `src/cli/Pace.roc`, and
`A runner on a flat course whose phone records its altitude` and `A run over a hill keeps its grade-adjusted pace` in
`src/cli/Curves.roc`, hold these.

The `phone-runner` fake athlete carries the habit: a hard road run every twelve days on a watch without a barometer, its
altitude a GPS's over a flat course, so every threshold window of its last nine months holds one, and its build fails
unless each such run's 20-minute best and every threshold pace derived beside it stay within 3% of the speeds it was
built with (`pace_check`). Measured on that athlete, its database rescored by each rule: read between neighbouring
samples, the watch runs' 20-minute bests averaged 4.615 m/s against the 3.516 they were run at, the road runs' threshold
pace averaged 3.753 m/s and their summed load 14,330, and interval detection found none of the watch runs' blocks; read
over 30 m, the bests average 3.563 m/s (1.3% over), the threshold 3.217 m/s, the load 17,760, and every block is found.
Its walks, hikes, trail, virtual and ski sessions, which carry no altitude, keep every number. `metrics_rev` 69 rescores
history.

## Update, 2026-12-24: a session's speed bridges what its recording's rate explains (#1189)

The series that scores a session by its speed, and that interval detection, heart-rate drift, the pace split and the
bests after an hour's running read, bridged steps between samples up to the 1 Hz fill bound of 10 s whatever the
recording's rate. A phone or a watch that saves power records a point every ten or twenty seconds, so on such a
recording the series held the short steps alone, and a reader that places a block by counting its seconds placed it by
the seconds that were left. The series now bridges the recording's own bound, twice its median interval between 10 and
30 s, which its watts, heart rate, bests and working stretches were already read by. The rule has one definition,
`Series.recording_bound` in `src/core/`, and the window's trace line reads it too. A pool swim's stream keeps its 120 s
bound. A recording whose samples lie more than 30 s apart holds too few bridged steps to place a block in, so none is
detected (`Curves.places_blocks`).

A recording of a sample every five seconds or less keeps the 10 s bound, so every number it stores is the same. Measured
on the `beginner` fake athlete, whose 42 runs are recorded every 1 to 20 s: her 18 runs without walks, five minutes
walked either side of the running, had no work block on 17 and a misplaced one on the other (from 1 s for 1,563 s at
2.26 m/s, on a run from 300 s for 1,800 s at 2.48 m/s); each now holds one that starts within 2 s of the running, lasts
within 1 s of it and reads its speed. Their drift, which wandered between -5.2% and 6.2%, reads 0.9% to 2.0%. Her loads,
scored on heart rate, are the same. Her build fails unless each such run's block lies where it was run
(`beginner_check`), and the expect headed `A beginner's run on such a recording` in `src/cli/Intervals.roc` holds the
rule. `metrics_rev` 70 rescores history.

## Update, 2026-12-24: an unscored session is asked about on its own day (#1120)

A session with nothing the ladder reads waits on the athlete's own rating, and a rating is a reading only while the
effort is remembered, so the question comes on the day and never after it. `summary` lists the sessions to ask about
(`ask_effort`, `Report.ask_effort!`): those of the athlete's today that analyze scored on nothing, on the athlete's
median (`imputed`), on relative effort or on a strength session's heart rate (`hr_strength`, `calibrated_hr`), each of
which a rating would replace, and which carry no rating, from `stride rate` or from Strava. A session waits until its
streams and its Strava detail have been read: the first may score it, and the second holds a rating given on Strava's
save screen, which an answer here would override. The screen asks in one line a session, and the coach asks in
conversation.

An athlete may decline, `stride rate <id> none`, and is not asked again. The answer is human input, so it is stored in
the judgment tier, in `rating_declined` rather than as a row of `ratings`, whose every reader takes a row to be an
effort. Declining scores nothing and changes no number, and a rating given later still counts.

## Update, 2026-12-24: walks and hikes on Minetti's walking curve (#1122)

Every grade a walk or a hike is read by had been Minetti's running curve. The same paper measured walking on the same
ten runners from -45% to +45%, each grade's cost the least over the speeds walked at it, and published its fit, Cw(i) =
280.5 i^5 - 58.7 i^4 - 76.8 i^3 + 51.9 i^2 + 19.6 i + 2.5 J/kg/m, R² 0.999 (Minetti, Moia, Roi, Susta and Ferretti 2002,
J Appl Physiol 93:1039-1046, [doi.org/10.1152/japplphysiol.01177.2001](https://doi.org/10.1152/japplphysiol.01177.2001);
the coefficients, their signs and the measured costs of its Table 2 read from the paper's own text, the signs confirmed
by the fit against the table). Walking's cost rises far faster uphill than running's and is least near -10% rather than
-20%, so the running curve read a walk's climbs too cheap: at +20% a walked metre costs 3.15 flat ones by the walking
fit and 2.50 by the running one, at +45% 7.04 against 5.40. A walk or a hike (the Walk family, `Pace.gait`) is now
graded by the walking fit over its own level value (`Pace.walk_ratio`), every other session by the running one, clamped
to the measured ±45% and floored at 0.4 as the running factor is, which the walking fit reaches between about -13% and
-18%. The 1 Hz speed series (`Pace.pace_speed_1s`), the bests read between a sparse recording's samples
(`Curves.sample_best`) and the working and resting reader's climb (`WorkRest.walk_seconds`) all read it.

The fit is a labelled best approximation (ADR 0026), the paper's published curve: it reads level walking at 2.5 J/kg/m
where the paper measured 1.64 ± 0.50 at the cheapest speed, so its ratios stand about a third below the measured ratios
uphill (1.96 against 2.85 at +10%, 7.04 against 10.57 at +45%), and it is closer to the measured walking costs than the
running curve at every measured grade but -20%, where it reads 0.43 of level against the measured 0.79 and the running
curve's 0.50. Walking's cost also depends on speed, which the least-cost curve leaves out. The expect headed
`Minetti's walking fit against the costs the paper measured` in `src/cli/Pace.roc` holds the fit within 0.4 J/kg/m of
every measured grade but level.

A walk's or a hike's load is not scored by its speed (#895), so no load, threshold or split moves. What reads a walk's
graded speed, and so moves on a walk or a hike that records altitude: its pace bests (`best_300s_speed`,
`best_600s_speed`, `best_20min_speed` with their spans and the wall and zone 5 seconds of the 5- and 10-minute ones),
and so the critical speed and D' `pace-curve Walk` and `pace-curve Hike` fit from them, its bests after 30, 60 and 90
moving minutes, its pace decoupling, its detected pace segments, and its working and resting reading (`work_s`,
`rest_s`, `work_longest_s`, `work_speed`), where a second beside a climb is walking when its speed graded by the climb's
cost reaches 0.5 m/s. On the recordings the expects build, the hike of `Curves.climb_hike`, a 30% climb at 0.35 m/s
between flats at 1.3 m/s, reads its 5-minute best on the climb at 1.56 m/s on the flat, where the running curve read the
climb at 1.22 and the best on the flat legs at 1.3 m/s (the expect headed
`A steep, slow climb inside a hike is walked`); a hike up a 20% grade at 0.7 m/s reads 2.21 m/s where it read 1.75 (the
expect headed `Walks recorded by a phone's GPS`); and a climb up 30% hiked in bursts, 20 s at 0.4 m/s and 20 s at 0.12,
reads every second as hiking, where the running curve read each slow stretch, 0.42 m/s on the flat, as a rest (the
expect headed `A climb hiked in bursts is hiked throughout` in `src/cli/WorkRest.roc`). On the fake athletes no stored
number moves: the walker's, `odd-sports`' and `phone-runner`'s walks and hikes are recorded by a phone's GPS with no
altitude stream (E2eAthleteSql's `gps_streams` writes none, and none of `phone-runner`'s 60 walks and 20 hikes, built on
this branch, carries one), and a session without altitude reads level, where both curves give 1. No fake athlete records
a walk or a hike with altitude, so the change is measured on the expects' recordings alone; a fake athlete who hikes
real climbs is the shape ADR 0026 asks for next.

`metrics_rev` 72 rescores history.

Downhill credit is unchanged. Minetti's running curve credits a -10% descent at 0.60 of its speed, more than Strava's
heart-rate model of grade-adjusted pace, whose adjustment "peaks around -10%, after which it becomes slightly less
extreme" ([Strava](https://support.strava.com/hc/en-us/articles/216917067-Grade-Adjusted-Pace-GAP)). Choosing between
them needs runs down real hills with heart rate beside them, and no fake athlete and no history at hand holds one: every
outdoor run the fake athletes record is on flat ground, its altitude a GPS's wander. The running audit (#866) asked to
revisit it once such data exists, and it stays the running curve until then.
