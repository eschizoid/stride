# ADR 0004. Power-duration curve + Critical Power

Status: accepted and shipped. Proposed 2026-08-03. The `power-curve` command and the mean-max columns landed 2026-08-03
in `fadf38c`/`f0ab7e3`, and the CP model was spent by #186/#187 in PR #190.

The decision here extends [ADR 0002](0002-power-based-intensity.md), which made intensity power-based. ADR 0002 turned
the watts stream into intensity, meaning NP, IF and TSS judged against FTP. The same stream also describes the athlete's
power signature, which is the mean-max power curve together with the Critical Power model. For a cyclist with a power
meter that is the most useful analytic the engine can offer, and it is the one the athlete's own data supports best,
because the database holds hundreds of power rides.

## Context

Today stride derives exactly one number from a rider's power, the best 20-minute power that becomes FTP (`best_20min_w`,
ADR 0003 and the derived-FTP work), and the shape of the profile is discarded. A rider's sustainable power varies a
great deal with duration, because a 5-second sprint, a 1-minute attack, a 5-minute VO2 effort, a 20-minute threshold and
a 3-hour endurance ride draw on five different physiological systems. The power-duration curve, also called mean-max
power, records all of them in one line. The Critical Power (CP) model reduces the curve to two numbers, where CP is the
sustainable aerobic ceiling and W′ is the finite anaerobic capacity above it. Together the two numbers report anaerobic
capacity, VO2 power, threshold and aerobic endurance in one place, they track fitness over time, and they give a better
FTP than 20-min × 0.95.

The engine already has the one hard primitive, `Curves.best_rolling_mean`, and uses it for `best_20min_w`. Extending
that primitive to a ladder of durations is the whole job.

## Decision

1. Store per-activity mean-max power at a fixed ladder of durations. At `analyze`, compute each activity's best
   rolling-mean power at `5s, 15s, 30s, 60s, 300s, 600s, 1200s, 3600s` from the 1 Hz watts stream, using the same
   `best_rolling_mean` that already yields `best_20min_w`, and store the results as additive `activity_metrics` columns.
   As shipped the names are `best_5s_w`, `best_15s_w`, `best_30s_w`, `best_60s_w`, `best_300s_w`, `best_600s_w` and
   `best_3600s_w`, and the 1200 s rung reuses the pre-existing `best_20min_w` rather than adding a duplicate. The
   columns are computed tier, so they rebuild from `analyze`, and adding them needs a schema bump and a `metrics_rev`
   bump.

2. The power-duration curve for a sport is `MAX(best_<dur>_w)` per duration over a recent window, 90 days by default,
   which is the athlete's best power at each duration lately. The curve is a pure SQL aggregation over the stored
   columns and re-reads no streams.

3. Critical Power and W′ come from fitting the 2-parameter hyperbolic model `P(t) = W′/t + CP` by linear regression of
   `P` against `1/t` over the model's valid mid-range. The code fits `dur_s` 300 to 1200, that is 5 to 20 min, because
   the 2-min end of the textbook range has no rung and the fit breaks down at sprint and multi-hour durations. `CP` is
   the intercept in watts and `W′` is the slope in joules. The fit is a small pure function in `Curves`, expect-tested
   against known inputs. With three points there is one degree of freedom, so `fit_r2` and the slope's t-statistic are
   in exact bijection and `SE(W′) = W′ / sqrt(r²/(1−r²))` falls out of the same numbers. Read r² here as a report of
   precision rather than of plausibility. On this athlete a fit with r² 0.72 gives `W′` 6416 J, and adding a submaximal
   5 s best raises r² to 0.99 while collapsing `W′` to 796 J. [ADR 0013](0013-publishing-a-model-that-does-not-fit.md)
   decides what to publish when the fit is precise about the wrong thing.

4. A new query command `stride power-curve`, aliased `pc`, emits the curve plus CP and W′ per power sport. It emits JSON
   for the coach in the versioned envelope, and a table with a one-line verdict for the terminal. A duration with no
   data is omitted from `points` entirely, and measured on real data the payload carries 7 rungs and no zero-watt entry,
   so read an absent duration as a missing key rather than as a 0. An earlier version of this line described a 0
   convention instead, and `ReportHealth.roc` filters `watts > 0.0` before emitting.

5. Deriving FTP from CP is deliberately out of scope here. CP is a more principled FTP than 20-min × 0.95, since CP is
   roughly 95 to 100% of FTP, but wiring it into the derived-FTP path would couple this decision to ADR 0003's scoring
   and to the pace-engine work in flight. Ship the curve and CP as a reporting surface first, and revisit the FTP tie-in
   as its own decision once the curve is trusted.

## Consequences

- The additive schema change and the `metrics_rev` bump make the next `analyze` backfill the columns for every activity
  with a watts stream. There is no data transform, per the data tiers in ADR 0000 §3.
- The curve is only as good as the data behind it. A rider who never sprints has a weak short end, and a CP fit from too
  few points is an estimate. Caveat an estimated CP the way FTP is caveated, which is to trust the direction rather than
  the decimals, because the ADR 0002 honesty rule carries over.
- The work reuses `best_rolling_mean`, which is already proven and expect-tested, at more windows, and the CP regression
  is a small, pure, testable addition. No new external dependency is needed.
- Only power sports have a power curve. HR and pace duration curves are explicitly not in scope.

## Scope boundary

In scope are the per-activity mean-max columns, the curve aggregation, the CP and W′ fit, and the `power-curve` command,
all for power-metered sports.

Out of scope are deriving FTP from CP, which is a separate future decision, pace and HR duration curves, and
per-activity curve display, because the curve is a cross-activity signature rather than a property of a single ride.

## Update, 2026-12-11: the fit stands on a hard effort (#929)

The model in point 3 describes maximal efforts. Submaximal bests fit the same line, often with a high `fit_r2`, and then
describe the efforts rather than the athlete: an athlete who only rides easily has 5-, 10- and 20-minute bests within a
few watts of each other, and the line through them puts CP at her easy power with a W′ near zero, which `tte` then
spends as her limits. A best's power cannot say whether it was maximal; the heart rate its session recorded can, by the
judgement [ADR 0024](0024-a-derived-threshold-stands-on-a-hard-effort.md) gives a derived threshold.

So CP and W′, and critical speed and D′ the same way, are fitted only from the rungs that qualify (`Curves.gated_fit`).
A rung qualifies when a session in the window that carries a best at it was hard by ADR 0024 (its best 20 minutes held
`Thresholds.effort_hard_s` or more of heart rate above the Z3 ceiling) or is marked as a test (ADR 0020). A qualifying
rung's value is the MAX over every best at it, as ADR 0024 §3 reads its window: a best held above a hard one's power is
evidence of a higher limit, never of a lower one. How well a line fits never qualifies a rung.

Unlike ADR 0024's derivation (its §5), a window with no heart rate in it gets no exemption. A derived FTP from unjudged
bests is still the athlete's best 20 minutes; a CP fit through unjudged bests is a line whose W′ a flat curve drives to
almost nothing, so it is wrong in kind rather than in degree. Without a heart rate only a marked test qualifies a rung
(`stride mark <id> cp3-12`, or `5k` and `css` for a run's and a swim's speed).

The judgement is the session's, over its best 20 minutes, so a hard threshold ride's own 5- and 10-minute bests qualify
with it even though they are stretches of its longer effort. Those bests sit on a near-flat line, or leave a longer best
above the curve, and core Fit refuses the fit they give by its capacity or by that best (ADR 0013's update of the same
date). Judging each rung by evidence inside that best's own window needs the evidence stored per rung at analyze, where
the best windows are found.

With fewer than two qualifying rungs, or a fit core Fit refuses, there is no fit, flagged and never zeroed (ADR 0009):
`power-curve`, `pace-curve`, `doctor`'s `ride_cp` and `activity`'s W′ balance carry `fit_status` (`too_few_bests`,
`no_hard_effort`, `inconsistent`, `implausible` or `contradicted`) and `fit_reason`, which names what would set one: a
3-minute and a 12-minute all-out effort in one session, counted by its heart rate or, without one, once marked as a
test. `tte` and `tte pace` refuse with the same reason, and the window's power tab says it. The fit stays a read-time
computation over stored columns, so no row is rescored.

## Update, 2026-12-19: each rung stands on its own all-out effort (#954)

The update above judged a rung by the session that carried a best at it, over the session's best 20 minutes, so one hard
threshold ride qualified its own 5- and 10-minute bests, which are stretches of its 20 minutes rather than efforts of
their own. Each 5- and 10-minute rung is now judged by the heart rate over its own best's window, which analyze stores
per best (`best_300s_w_z5_s` and `best_600s_w_z5_s` for power, `best_300s_speed_z5_s` and `best_600s_speed_z5_s` for the
speed bests critical speed fits, beside `best_300s_speed_wall_s` and `best_600s_speed_wall_s`): the seconds of the
window whose heart rate sits above the sport's Z4 ceiling, NULL beside no best or when heart rate covers less than half
the window.

An effort of 3 to 20 minutes held to exhaustion lies in the severe intensity domain, above critical power, where oxygen
uptake and heart rate rise towards their maxima until the effort ends, while below critical power, where a threshold or
tempo effort sits, they settle (Poole, Ward, Gardner and Whipp, Ergonomics 1988; Jones, Vanhatalo, Burnley, Morton and
Poole, Med Sci Sports Exerc 2010; Poole, Burnley, Vanhatalo, Rossiter and Jones, Med Sci Sports Exerc 2016). The line
between the two on a heart rate is the threshold heart rate, which the zones place at the Z4 ceiling (core ZoneSource,
after Friel). Heart rate trails the work by a minute or more at the start of a short effort, so a best is all-out when
half its window's wall span or more sits above that line (`Thresholds.all_out`): 150 s of a power best's 5 minutes and
300 s of its 10, since a power best spans exactly its rung, and half of the wall seconds a speed best spans, since one
read on moving time can stretch past its rung across a stop and the stop must not lower the share heart rate has to
hold. The half, and the allowance for the lag it makes, are a labelled best approximation (ADR 0026). The time above
zone 3 that ADR 0024 counts does not separate the two: a 5-minute stretch of a threshold ride holds its whole window
above zone 3, and only the line at threshold heart rate leaves it out. Every session is judged against the zones
configured today, as ADR 0024's Consequences state for its own judgement, so a session from a year of other zones is
read by today's; and when those zones are estimated (from an age formula or one heart rate given at setup) a fit absent
for want of an all-out effort says so, since a measured threshold heart rate may move the line.

The sources measure cycling and running. A swim's heart rate reads lower than a land sport's at the same relative
effort, and a wrist sensor lower still in the water (ADR 0024's update for swims), so the line would refuse every swim's
short bests and leave its critical speed absent for good. A swim's 5- and 10-minute speed bests keep the judgement of
their session's best 20 minutes, and a swimmer's threshold has its own route through critical swim speed.

The 20-minute rung keeps ADR 0024's judgement of its best 20 minutes, which is already that best's own window, and a
marked test still qualifies every rung it carries. A best that does not qualify cannot place the curve, since it may be
submaximal, but one held more than 3% above the curve still outlasts the model's prediction at its power, so
`Curves.gated_fit` now passes core Fit's consistency ground (ADR 0013's update of 2026-12-11) every best at the fit's
rungs, qualifying or not, and the fit is `contradicted` by such a best; core Fit itself is unchanged. A stretch of a
longer all-out effort can hold heart rate above the threshold, so the rule cannot tell it from an effort of its own;
core Fit's capacity and consistency grounds stay the check on a fit through one. `fit_reason` for `no_hard_effort` names
both judgements. `schema_version` 79 adds the six columns and `metrics_rev` 62 fills them.

## Update, 2026-12-24: a 15-minute best on the curve, not in the fit (#1121)

The ladder gains a 15-minute rung: analyze stores each session's best 900 s of power (`best_900s_w`), the
`power_ladder_rungs` and `activity_power_ladder` views carry it as `15min`, and `power-curve`, the window's record book
and its curve show it. `schema_version` 86 adds the column and `metrics_rev` 71 fills it.

The critical power fit does not read it. Mattioni Maturana, Fontana, Pogliaghi, Passfield and Murias (J Sci Med Sport
2018) found that CP is overestimated when the trials behind it are all shorter than about 10 minutes, and that fits
including two trials of 12 to 20 minutes agree with a 3-parameter criterion. That argues for a second long rung, but
only when the rung holds a trial: a time to exhaustion at its duration. The stored best at 15 minutes is a trial only
for an athlete who rides 15 minutes all-out. One who rides 20 minutes all-out, as stride's own advice for an FTP asks,
and nothing of 12 to 18 holds as her best 15 minutes a stretch of that effort, under her limit for 15 by the capacity
above critical power spread over the 5 minutes she did not ride, about W′ × (1/900 − 1/1200), 2% of her 20-minute power
for a W′ of 80 seconds of it. Heart rate cannot tell that stretch from an effort of its own: an all-out 20 minutes holds
heart rate above the threshold line for most of any 15 minutes of it, so the all-out rule of the update of 2026-12-19
admits it, as it admits a stretch of a longer all-out effort at 5 and 10 minutes, where core Fit's grounds stay the
check.

Measured on every fake athlete with power in its 90 days, each built by `tools/fake-athletes.sh` on schema 85, then
migrated and rescored on 86, the ride fit (the row fit for `rower`) without the 15-minute rung and with it admitted
under the all-out rule, against the CP and W′ each was built with (E2eAthleteSql's model, CP = 0.933 and W′ = 80 s of
the threshold power its newest sessions hold):

- `two-signal` and `midblock`, who ride 5-, 10-, 15- and 20-minute blocks, built with 233 W and 20.0 kJ: 233 W and 20.1
  kJ from 3 rungs, and 233 W and 20.1 kJ from 4.
- `ramp-high`, built with 280 W and 24.0 kJ: 280 W and 24.0 kJ, and 280 W and 24.1 kJ.
- `ramp-low`, built with 168 W and 14.4 kJ: 168 W and 14.4 kJ both ways.
- `rower`, whose threshold rises across the window, built with 217 W and 18.6 kJ on its newest sessions: 216 W and 17.1
  kJ, and 217 W and 17.0 kJ.
- `rich`, who rides 5-, 10- and 20-minute blocks and no 15, built with 243 W and 20.8 kJ: 243 W and 20.8 kJ, and 239 W
  and 21.8 kJ, its 15-minute best of 260 W a stretch of a 20-minute block, under the 266 W the model gives at 15
  minutes.
- `flat`, `gaps`, `odd-sports`, `strapless-easy`, `beginner` and the rows of `rich`: no fit either way, for the same
  status (`no_hard_effort` or `inconsistent`).

Where the 15-minute best was a trial it moved no fit closer to the athlete it was built from, since the fit through the
other three already stood on the model; where it was a stretch of a longer effort it moved the fit away, CP 4 W low and
W′ 1 kJ high. So the rung stays on the curve, where a best of any length says what the athlete held, and out of the fit,
which keeps the 5-, 10- and 20-minute rungs. Admitting it would need evidence that a 15-minute best was an effort of its
own, such as no longer all-out effort around it in its session, which analyze does not store.

The durations a fit reads are one definition, core `Fit.fit_secs` (300, 600 and 1200 s): `Curves.gated_fit` leaves any
other rung out, and the window names the bests a critical power line comes from by the same list, so it never says the
line came from a 15-minute best. `tte` reads the 15-minute best among the bests on record that it measures a target
against, since a best held is held whether or not the fit reads it. Until analyze has filled `best_900s_w` on some row,
the rung list calls the rung not `scored` and the window has no row for it, so it never suggests riding 15 minutes to an
athlete whose history may already hold one.

The window draws the 15-minute best as a point on its curve and leaves it out of its bests card (`Curve.card_skips`):
beside the coach panel, at 650 by 494 points, the card holds the other eight power rungs with its note's status line in
view, and a ninth row pushes that line out of it. `stride power-curve` lists it in its table and JSON.

## Update, 2026-12-24: race-distance bests and what they predict (#1122)

A runner reads a season by race times as much as by a curve of durations, so analyze stores each run's fastest time over
six distances (`core Races.distances`): 1 km and the mile, the short race of each unit system, and 5 km, 10 km, the half
marathon and the marathon, which every country runs in kilometres. Strava's best efforts list these among others
([Strava](https://support.strava.com/en-us/articles/15401661-how-do-best-efforts-work-for-running-on-strava)). Each is a
column of `activity_metrics` (`race_1k_s` to `race_marathon_s`, schema v87), computed tier, beside the seconds of it
whose heart rate sat above the zone 3 ceiling (`race_1k_z4_s` to `race_marathon_z4_s`) and `race_read`, 1 on a run
analyze read for them, so a run not yet read is told from one that holds none. `metrics_rev` 72 fills them for history.
Only the run family stores them.

**The method is a time over ground** (`Curves.race_best`). A race is timed by its clock over the ground covered, so the
best is the fewest seconds a recording takes over the distance, every second the clock ran counted, as Strava's best
efforts count elapsed time "similar to a race where the timer would keep running even if you stop", and it is not
grade-adjusted: a race's time does not move with its hills. A recording's time and distance are exact at its samples, so
a best starts on a sample and ends where its distance is reached, read on the straight line between the two samples
either side of that point, within one interval. A stretch without distance gained up to the still bound is a GPS step
not yet taken (`Pace.collapse_still`), as the pace bests read it. Every other second is clock time: a stop the recording
kept, an auto-pause, a pause at the start line, a fix lost in a tunnel. A gain that fits the interval it came in, no
longer than the recording's own bound (twice its median interval between 10 and 30 s) and no faster than the record
below, was run in that interval, however long the samples stood before it. Any other gain is read from the sample that
last gained to the next that gains, so a fix lost while the samples went on at a standing distance is one step, as a
pause with no sample is. A step longer than the bound stays in the stretch when the ground it gains is explained
(`Curves.step_explained`): by standing, no more than one GPS step of 7 m; or, for a step of at most 180 s, by the pace
around it, no more than 1.25 times the faster of the speeds held over the 60 s before and after it, plus a step. A lost
fix lasts seconds or a minute or two, while in a pause of many minutes a ride at a running pace cannot be told from
running, so a longer step is explained by standing alone. The 60 s, the 1.25 and the 180 s are labelled best
approximations (ADR 0026), since no device documentation states how a lost fix or a pause reports its ground. A 10K
whose watch paused itself for 15 s at halfway holds its 10K, 15 s slower. Ground nothing explains is a jump, and no best
spans it: a step that gains more, and any step faster than the men's 100 m world record's mean speed, 100 m in 9.58 s. A
best faster than the record at the longest distance in `Thresholds.run_records` it covers is a recording fault and is
not stored (`Thresholds.race_time_holds`): the records run from 1,000 m in 2:11.96 to the half marathon in 56:51, so a
marathon is held to the half marathon's speed, faster than its own record and still beyond every recording but a fault.
A best inside a longer run counts and every best is labelled the same way, by the run it lies in and its distance. The
expects headed `A steady run at 3 m/s covers 1 km in 333.3 s`, `A 5 km raced at 3.5 m/s inside a 40-minute run`,
`A pause is clock time`, `A fix lost in a tunnel is running`, `A stop the recording kept is time on the clock`,
`A long stop the recording kept`, `A GPS jump is no running`, `A road run on a phone's GPS` and
`A GPS step not yet taken is ground being covered` in `src/cli/Curves.roc` hold the rules, and the pause, the paced
step, its 180 s limit, the step from the last gaining sample, the jump and the GPS step each fail with their rule
undone.

What it cannot see: a jump slower than the record's speed and inside what the pace around it explains, such as a phone's
step of a few metres too far, which moves a 1 km best by about 1% for each 10 m; ground covered by other means in a step
of at most 180 s at no more than a quarter above the running pace, which a best then counts as run; a recording whose
distance is measured off the ground, as a treadmill run's foot pod is, which `pace-curve`'s setting keeps apart.

**A distance without a time says why.** The view `activity_race_bests` lists one row per run per distance it holds a
best over or recorded at least 97% of (`core Races.short_share`), keyed by sport type, family and setting as the pace
ladder is, with the run's distance and a `status`: `timed`; `not_scored`, a run analyze has not read yet (`race_read`
NULL); `no_stream`, a run analyze read without a distance stream, a manual entry or one whose stream has not arrived
(`race_read` 0); `not_timed`, a run that recorded the distance and holds no stretch of its recording covering it
unbroken; `short`, a run that recorded a little less. A 5K race a GPS measured as 4.98 km reads
`4.98 km recorded, just short`, never a time over 5K: a GPS reads a course a little short or long, and a time scaled up
to the distance would be one no recording holds, while the words say what was recorded. The 97% moves only words. A
distance no run came near reads `not run yet`. The road races are named 5K and 10K, the names they are run under in
every unit culture, so a screen in miles names no kilometre.

**`pace-curve` lists them** for a running sport (`race_bests`), the fastest over each distance in its window at its
sport type and setting, and the window's career page for running lists the fastest of the whole history (docs/viz.md).
The screen shows the kilometre to a metric athlete and the mile to an imperial one.

**A prediction is a range from the nearest hard best** (`race_predictions`, `ReportRaces.block_of`), for each distance
the athlete has not run in the window: Riegel's relation, t2 = t1 × (d2/d1)^k, read with k from 1.05 to 1.08, the
figures Riegel gave from male recreational runners aged 40 to 70 to elite runners (Vickers and Vertosick 2016,
[doi.org/10.1186/s13102-016-0052-y](https://doi.org/10.1186/s13102-016-0052-y), citing Riegel 1981; ADR 0032 lists what
of each was read), since one runner's own k is not known. It reads from the hard best at the nearest distance, by the
ratio of the two, no more than 2.2 times longer or shorter: the next road race up or down, and the mile from a
kilometre. Two distances further apart predict nothing, since the range widens with the ratio's logarithm and a runner
who has never run near a distance has shown nothing about holding it; the 2.2 is a labelled best approximation (ADR
0026). A distance already run shows its time and no range: a range from another distance says less of the athlete than
the distance itself does, and a marathon raced below the line that makes a best hard would otherwise stand beside a
faster prediction of itself. On 2,303 recreational runners Riegel's relation was calibrated up to the half marathon and
read the marathon too fast, its median prediction 10:09 faster than the race was run and half of the runners 10 minutes
or more slower than predicted (Vickers and Vertosick 2016), so a marathon's prediction carries `reads_fast` and the
screen says so.

**A best predicts only when it stood on a hard effort**, judged by the heart rate over its own seconds: a quarter of
them above the zone 3 ceiling, ADR 0024's five minutes of a 20-minute window scaled to the best
(`Thresholds.race_hard`), or a distance up to a marked run test's own (`ReportRaces.row_hard`), the athlete's statement
that the test's distance was all-out: a 5K test run inside 10 km of warm-up and cool-down makes its 1 km, mile and 5K
hard and says nothing of its 10K. Judging the run's best 20 minutes instead would make the half marathon of an easy 30
km with a tempo finish hard, and leave a 5K raced in under 20 minutes unjudged. A best whose heart rate covers less than
half its seconds is unjudged. An easy 5K predicts nothing, since it says how fast the athlete ran, not how fast she can.
A best no heart rate judged predicts nothing either: ADR 0024's evidence for a strapless window, the contrast between
its fastest and its easy runs, cannot tell a tempo run from a race, and where it lets an unjudged threshold score
sessions that would otherwise score on nothing, a prediction is needed for nothing and waits for a strap or a marked
race. With no prediction `race_reason_code` says which held: `no_best`, `not_scored`, `unjudged`, `no_hard_best`,
`all_measured`, `already_run` or `out_of_reach`. The expects in `src/cli/ReportRaces.roc` and `src/cli/Thresholds.roc`
hold each, a 19:30 5K judged by its own heart rate and a 5K test inside a 10 km run among them.

Measured on the fake athletes built on this branch before the gap rule and the judgement by a best's own heart rate
above, which a fake athlete was not rebuilt under:

- `beginner`, 42 runs recorded every 1 to 20 s, her running built at 2.5 m/s: every run holds a 1 km and a mile, 17 hold
  a 5 km and none a 10 km. Her bests read 6:40 for 1 km and 33:20 for 5 km, both 2.50 m/s, the speed she was built with.
  Heart rate judged every run holding a best easy, so nothing is predicted.
- `phone-runner`, 242 runs on a phone's or a watch's GPS with no strap: on the road 202 hold a 1 km, 112 a 5 km and 22 a
  10 km, the fastest 4:37, 24:38 and 58:49, with the treadmill runs and the trail runs on their own setting and sport
  type. No heart rate judges any of them, so nothing is predicted (`unjudged`) until a race is marked.
- A trained runner with heart rate, the e2e suite's run of 6 km at 4 m/s above zone 3 beside an easy run at 3 m/s and a
  treadmill run at 5 m/s: its 1 km, mile and 5 km are its own, 4:10, 6:42 and 20:50, its 5 km predicts the 10 km at
  43:08 to 44:03 and nothing further, and the treadmill run's 1 km, mile and 5 km, 3:20, 5:22 and 16:40, stand on the
  treadmill's curve alone.

The race columns are new, so no stored number of a run moves, and no number of any other sport.
