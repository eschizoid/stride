# 0024. a derived threshold stands on a hard effort

Accepted 2026-12-04 (#804). Amends ADR 0002 (derived FTP), ADR 0005 (the threshold in force when an activity happened)
and ADR 0020 (threshold tests): it adds a condition under which the derivation yields a threshold at all. The 0.95
factor, the 60-day window, its anchor, the populations, the two-session rule and the MAX over every best are unchanged.

## Context

A derived threshold is the best 20-minute power of a sport family, or the best 20-minute grade-adjusted speed of a sport
type, over the 60 days before an activity, × 0.95. The formula assumes the window holds a threshold-level effort. For an
athlete who does a sport only easily, it does not: the 20-minute best is their Z2 output and the threshold lands just
above Z2. The easy/moderate/hard split (hard at 0.91 × threshold) then classes easy sessions as hard, and every
intensity factor, TSS, CTL, ATL and form figure built on that threshold is overstated. More easy sessions cannot correct
it, because each one re-derives the same low threshold. The power and speed streams cannot tell an easy best from a hard
one; the heart rate the session recorded over the same window can.

## Decision

1. **Each session's best 20-minute window is judged by its heart rate.** When analyze scores a session, it reads the
   session's valid HR, resampled to one sample per second, over one window: the power best's when the session has a
   power best, else the speed best's. Both derivations read that one judgement, so a session cannot be hard for one
   signal and easy for the other. It stores `best_20min_z4_s`: the seconds of that window whose HR sits above the
   sport's Z3 ceiling, Z4 or Z5 by `zone_of`'s boundaries (HR exactly at the ceiling is Z3), under the sport's own zones
   (`hr_z<n>_max_<sport>`, the global set where absent). The column is NULL, unjudged, when HR covers less than half of
   the window or there is no best. A session is **hard** at `Thresholds.effort_hard_s` (300) seconds or more.

2. **A window derives a threshold only when it holds evidence.** Evidence is at least one hard session among the
   window's sessions that carry a best on the derivation's signal, or no judged session among them at all.
   `Thresholds.threshold_evidence_sql` states it once, and every derivation applies it: both arms of the power and the
   pace derivation in `Analyze.roc`, `Db.derive_sport_ftp!`, `Db.derive_family_threshold_speed!` and `summary`'s
   estimate.

3. **With evidence, the threshold is the MAX over every best, as before.** Hard, not hard and unjudged bests all count.
   A best ridden at more power and a lower heart rate than a hard one is evidence of a higher threshold, never of a
   lower one, so the gate can remove a derived threshold and cannot lower one: wherever evidence exists the threshold is
   exactly the one the derivation gave without the gate.

4. **Without evidence the derived threshold is unknown.** `ftp_used` and `threshold_pace_used` are then 0, the value
   every reader already discriminates on (ADR 0009). The stored power and pace splits are all zero, so the
   `activity_intensity` view reads the split from HR zones, and the load ladder falls past the power and pace rungs to
   HR, session-RPE or relative effort, as it does for any session without a usable threshold.

   The cold-start arm keeps ADR 0005's contract and no more. A session inside a family's first 60 days whose own
   trailing window holds fewer than two bests is carried back to the threshold of those first 60 days, bests ridden
   after it included, when that window holds evidence: unknown early fitness is approximated by the earliest fitness
   measured. A session whose trailing window holds two bests and no evidence is unknown, and the cold-start arm does not
   fill it, because a hard best ridden after that session is not evidence of the athlete's state when it happened.

5. **A window with no HR in it derives as it always did.** An athlete who never wears a strap keeps power and pace
   scoring. One judged session in the window makes heart rate the judge of the whole window, so an unjudged best raises
   a threshold only beside a hard one. A strapless session in a window that has no evidence has no HR of its own either,
   so it falls to session-RPE, then relative effort, then `none`.

6. **The line is five minutes above the Z3 ceiling.** Heart rate trails work by a minute or more. Over an
   interval-shaped best, HR reaches Z4 late in every rep and falls between them, so a genuinely hard window can hold a
   mean in Z3 while its seconds above the line accumulate rep by rep. Steady easy or moderate work does not take HR
   above the Z3 ceiling at all. Five minutes is more than one surge holds HR up for, so a sprint inside an easy session
   does not qualify it. A tempo session whose HR stays in Z3 is not threshold evidence. Because one hard session
   suffices, a window's evidence is far less sensitive to the line than any single session's judgement.

7. **A marked test is not judged.** A test (ADR 0020) is the athlete's statement that the session was all-out, and it is
   raised over the derivation as before. No configuration key sets a threshold: `ftp_*` keys are refused (ADR 0002's
   2026-08-06 amendment) and no `threshold_pace_*` key is read.

8. **Normalized power keeps its provenance when the load does not.** The EF lens of `progress` compares NP per heartbeat
   and needs no threshold, but it decided whether `np_w` is normalized power from the load model, which names the rung
   that scored the load. The ladder also reports the power rung its NP came from, stored as `np_source`, and the lens
   reads that, so a power session scored by HR keeps its EF trend.

## Consequences

- `metrics_rev` is bumped and the schema gains `best_20min_z4_s` and `np_source` (v58), so every row rescores once.
- Every session in history is judged against the zones configured today, one set per sport. A zone edit rescores the
  sport's rows through the zone signature they carry, which re-judges them, so the derived thresholds follow the zones,
  and they follow today's zones even for sessions from years when the athlete's zones were different.
- Families trained only easily lose their derived threshold and score by HR. Their hard time moves to their HR Z4+Z5
  time, and CTL, ATL and form move with the lower load. No activity's derived threshold is lower than before.
- A strapless session in a window without evidence can land on `none`, a load of 0 discriminated by its `load_model`,
  when it carries neither a rating nor Strava's relative effort.
- `Thresholds.effort_hard_s` is not part of any row's provenance, so changing it needs a `metrics_rev` bump; the stored
  seconds let a query measure a proposed line first.

## Not doing

- Estimating a threshold from easy sessions, such as an HR-to-power regression. A family without evidence has no
  threshold to report, and its load is honest on the HR rung.
- Judging a best by its power alone, for example against the family's last threshold. That is the circular derivation
  this ADR breaks.
- Judging old sessions against the zones in force when they happened. Zones carry no history in the engine.

## Update, 2026-12-10: the populations follow where a session was recorded (#878)

The two populations this ADR judges are narrowed by where each session was recorded (ADR 0003, update of the same date).
A session whose speed does not count toward its sport type's speed numbers (a treadmill run, an indoor ride, a row on
the water) stores no speed best, so it is neither a best nor evidence in a pace window, and its best 20 minutes are
judged on its power best alone. Rows on the water form a power population of their own, apart from every other row of
the rowing family, in both arms of the derivation, in the cold-start arm's first 60 days, in the tests in force and in
`Db.derive_sport_ftp!`, so their evidence judges only their own window. The evidence rule, the 0.95 factor, the 60-day
window and the two-session rule are unchanged.

A marked pace test (ADR 0020) follows the same population. `stride mark` refuses a pace test on a session whose speed
does not count, with `test_speed_not_counted` and a message naming why (a treadmill's belt, a boat on the water), and a
pace test already stored on such a session, one whose indoor flag arrived after it was marked, sets nothing:
`Analyze.test_in_force_sql` and `Db.test_in_force_today!` read a pace test only from a session whose speed counts
(`Sports.speed_counts_sql`). A treadmill session can still be marked as a power or heart-rate test, since a footpod's or
a trainer's watts and a strap's heart rate measure the same thing indoors as out.

## Update, 2026-12-11: an erg has one threshold, its FTP (#879)

An erg's split restates its flywheel's power through Concept2's formula, watts = 2.80 / (seconds per metre)³ (ADR 0003,
update of the same date), so an erg's power and its pace are one quantity with one threshold, its FTP, on the scale its
measured watts read. A row of the rowing family that is not on the water and records no watts takes its power bests from
its pace read as Concept2 watts times the athlete's erg scale, the median of measured over Concept2 watts on their 20
nearest rows that record both, so it joins the one population the erg's FTP is derived over, on the measured scale,
under the same evidence rule. With fewer than 5 such rows the scale is not known, and the population is one kind of row
so that it reads one scale: the rows with a distance stream when any exist, each setting its bests on the Concept2 watts
its pace restates, measured watts or not, else the rows with watts alone. A row of the other kind scores against that
FTP, sets no best and is labelled `erg_unverified`. The erg's threshold speed is the speed whose Concept2 watts are that
FTP over the scale (`Scoring.concept2_speed`), never derived from its speeds apart, so a power test that raises the FTP
raises it too. No pace test kind can be marked on a row (`test_wrong_sport`), so an erg's one threshold test is a power
test. Rows on the water keep their own power population and have no threshold speed. Every other sport's threshold speed
and every power threshold keep the 0.95 factor; the evidence rule, the 60-day window and the two-session rule are
unchanged.

## Update, 2026-12-11: a swim's evidence is its heart rate over the swim and its two distances (#886)

A swim's derived threshold is critical swim speed through the window's fastest 400 m effort and a separate 200 m effort
(ADR 0020, update of the same date), not 0.95 × a 20-minute best, so there is no best 20-minute window for the rule
above to judge. The rule judges the whole swim instead: a swim is hard when its heart rate spends at least
`Thresholds.effort_hard_s` (300 s) above the sport's Z3 ceiling, held across a length's interval because a pool stream
records heart rate once a length (`Thresholds.swim_hard`), and only a hard swim's 400 m and 200 m efforts count. Within
a hard swim each effort is judged on its own, since a 200 m lasts too little for 300 s: it counts only when it ends with
heart rate above the Z3 ceiling (`Thresholds.swim_effort_ends`), so an easy 400 m warm-up before hard 200s never stands
for a 400 m effort. Two departures from points 2 and 5 follow. A swim judged not hard is not only outweighed by a hard
one in its window: its efforts never count, because a steady swim's best 400 m and a separate best 200 m come out at one
easy pace and would stand for critical speed. And a swim with no heart rate is not left to derive as it always did: its
efforts never count either, because its distances alone cannot tell a hard set from an easy one, so for a swimmer
without a strap only a marked `css` test, which point 7 leaves unjudged, sets the threshold. Heart rate in the water
reads low besides: a wrist sensor read maximal and mean heart rate significantly lower than a chest strap while
swimming, with limits of agreement of −53.0 to 33.9 bpm (Olstad and Zinner 2020,
[doi.org/10.1371/journal.pone.0231522](https://doi.org/10.1371/journal.pone.0231522)), so a hard set may read not hard,
and the threshold is then absent rather than wrong. The window then also needs two swims holding a hard 400 m effort and
the 200 m faster per metre than the 400 m by at least a second over the 400 m, and derives nothing faster than the 400 m
freestyle world record's speed (ADR 0020's update). A window without such a pair yields 0, the value every reader
already discriminates on: its swims fall to heart rate, session-RPE or relative effort, else are unscored (`none`), and
an unscored one reports `unscored_reason_code: no_css`. A swim has a pace rung, so the median fill of ADR 0003 does not
apply to it. The threshold row `doctor` and `summary` show for swimming says why critical swim speed is absent from the
same window (`Health.css_absence`, by the next update's rule of one source): no swim, none with a distance stream, none
with heart rate, none holding a hard 400 m effort, only one, no separate hard 200 m, a 200 m no faster per metre than
the 400 m, or a pair past the world record. Every other sport's evidence, the 0.95 factor, the 60-day window and the
two-session rule are unchanged, and a marked test is still not judged.

## Update, 2026-12-11: an absent threshold says why (#924)

A threshold the evidence rule or the two-session rule leaves absent is reported with its cause, from one source
(`Health.absence`) reading the derivation's own window as `Db.threshold_window!` counts it: the population and the 60
days of `Db.derive_sport_ftp!` and `Db.derive_family_threshold_speed!`, the best column, and `best_20min_z4_s` against
`Thresholds.effort_hard_s`. The causes are `no_sessions`, `no_power`, `no_best`, `pace_unreadable` (sessions of 20
minutes or more held fewer than two unbroken 20-minute stretches of pace), `one_best`, `none_hard` (every best judged
and none hard, with the most seconds any spent above the Z3 ceiling), `no_hr_to_judge` (none of the judged bests hard,
and some bests unjudged) and `not_derived`, the state no count explains. Each carries a sentence and what sets the
threshold: the effort the rule reads, or the test of ADR 0020 that sets the population's threshold, or a power meter.
`doctor`, `summary`, `zones`, `power-curve` and `pace-curve` carry it. The rule itself is unchanged.

For an athlete with no threshold, `doctor` and `summary` show three markers read from numbers analyze already stores,
each absent rather than zero when there is too little to measure (ADR 0009): the efficiency trend, the median power or
speed per heartbeat on steady sessions (not hard, 20 minutes or more) of the window's earlier half against its later
half, each session's value the one `progress` scores (`Progress.lens_score`); durability, the stored aerobic decoupling
of the longest steady session, read against Friel's 5% mark of an aerobic base; and the zone check, the athlete's
second-highest session maximum heart rate of the last year (`Config.max_hr_estimate`) against the maximum the global
zones imply under setup's percentages, with where the zones came from. When the athlete gives an age (config `age`), the
check names Tanaka, Monahan and Seals (2001), maximum heart rate 208 - 0.7 x age, as the labelled population estimate,
and zones equal to that estimate's bounds read as coming from the age formula. None of the three feeds a threshold, a
load or a best.

## Update, 2026-12-12: durability reads only a session that held its output, after its warm-up (#939)

Aerobic decoupling (Friel's Pa:HR, a session's power or speed per heartbeat in its second half against its first) is
defined on a steady output, read on the steady portion after the warm-up. When the output changes between the halves,
the ratio changes with it whatever the heart did, so an easier second half at an unchanged heart rate reads as drift;
and while heart rate is still rising to meet the output in the first minutes, it lowers the first half's mean, so a
warm-up alone reads as drift too. The durability marker therefore reads its drift at read time from the stored streams
(`Analyze.durability_halves!`, `Durability.durability_halves`), over the series the session was scored from (measured
power, or a run's or swim's speed), on the session after its first 10 minutes, and reads the longest steady session
whose settled second half's mean output is within 5% of its settled first half's. Friel and TrainingPeaks' Pa:HR
guidance describe the measure on steady aerobic efforts with the warm-up left out, and Maunder et al. (2021) frame
durability as the deterioration of physiological characteristics over prolonged exercise; none of them fixes a warm-up
length for a session that does not mark one, or a number for how far the halves' output may differ. Both numbers are
labelled best approximations (ADR 0026). The 10 minutes are long enough to hold a warm-up of rising output and the
minutes heart rate takes to settle at a constant one, while a session of 20 minutes keeps 10 to split. The 5% is the
size of the mark the drift is read against, so the output change it lets through is never larger than that mark. When no
session qualifies the marker is absent with its reason (ADR 0009): `no_drift` when no steady session in the window has a
drift reading, `output_not_held` when none that has one held its output within the tolerance. The stored
`decoupling_pct` that `activity`, `progress` and the other surfaces read, and its computation, are unchanged.

## Update, 2026-12-12: a sparse recording's bests and the heart rate that judges them (#926)

A watch in Garmin's Smart recording mode "records key points where you change direction, pace, or heart rate"
(Forerunner 230 owner's manual, Data Recording Settings), so its samples fall 10 to 20 s apart on a steady stretch. The
1 Hz speed series bridges an interval of at most 10 s, so such a recording held no pace best, and a beginner's run of 30
minutes gave no 10- or 20-minute best and a threshold row that read `pace_unreadable`. A recording's time and distance
are exact at its samples and unknown between them, so the speed over a stretch that starts and ends on a sample is
measured while the speed inside one interval is not. A sparse recording, one whose median sample interval is over 5 s,
of any sport but a swim (whose stream steps by a length and keeps its own bound), therefore reads its 5-, 10- and
20-minute pace bests between samples (`Curves.sample_best`): the fastest stretch from one sample to the first sample at
least the window's moving seconds later, at the grade-adjusted distance between them over those seconds. Its span, the
window or more and less than one interval past it, is stored beside it (`best_300s_span_s`, `best_600s_span_s`,
`best_20min_span_s`) with the recording's median spacing (`best_spacing_s`), and is stated rather than scaled away: the
best is the speed held over that span, a published measurement of distance over time rather than an approximation. A
recording sampled every second or few reads its bests as before, each over exactly its window, and the two readings
agree on such a recording. The intervals follow the 1 Hz series' rules: a gap longer than the recording bridges, twice
its median interval between 10 and 30 s (the labelled approximation ADR 0003's working and resting reader uses), is a
pause no best spans, and a stop is left out of a best's seconds, stops in a row longer than 30 s ending it.

Heart rate and power on such a recording are held from each sample to the next across the same bridge, as the working
and resting reader holds them, so a best's window carries the heart rate the device recorded across it. That is the
evidence this ADR's rule reads, unchanged: the seconds of the best's window above the Z3 ceiling, judged when heart rate
covers half the window. Held only across the 1 Hz bound, a Smart recording's heart rate covers too little of any window
to judge, so every best on it was unjudged, and a window of unjudged bests derives as one with no heart rate at all: the
beginner's easy runs then set a threshold pace from her easy running speed, which is the result this ADR exists to
prevent. Read across the recording's bridge, her bests are judged, none is hard, and her running row reads `none_hard`.
Each crossing of the Z3 ceiling is placed to within one sample interval, which the 300 s line is far longer than.

A session whose median sample interval is longer than 30 s is too sparse for any best, since every interval is longer
than any gap a recording bridges. `Db.threshold_window!` counts such sessions of 20 minutes or more among those carrying
the signal (`too_sparse`), and when the window holds fewer than two bests and any such session, `Health.absence` names
the cause `too_sparse`, with what gives a session its bests: a device recording a sample at least every 30 s, or, for a
pace, a marked test, which is timed over the samples themselves. `activity` shows the pace bests, their spans and
spacing, or that the recording is too sparse for one. Wherever such a best feeds a threshold or a curve its span goes
with it: each threshold row carries `best_span_s`, the span of the highest best, and `pace-curve`'s points carry
`span_s` with a sentence naming every best that covers more than its rung (`bests_span_note`), which the window's curve
shows under its table. The critical speed fit reads each best at its rung's seconds. The evidence rule, the 0.95 factor,
the 60-day window and the two-session rule are unchanged.

## Update, 2026-12-13: a pace window without heart rate needs its own evidence (#876)

Point 5 let a window with no heart rate derive as it always did, so a runner who never wears a strap got a threshold
pace from whatever the 60 days held: a window of easy runs set it at easy pace, and every run in it then read moderate
or hard and scored about twice its load. Speed cannot judge itself against a threshold it is about to set, but a
window's sessions can be judged against one another. Friel's run pace zones put the top of easy running (zone 2) at 0.88
of threshold speed, the line the pace split of ADR 0025's update reads (`Intensity.run_easy_below`), so a threshold
derived from a window must read the window's easy runs as easy: at least a quarter of its continuous runs' 20-minute
bests, their lower quartile, must lie below 0.88 × 0.95 = 0.836 of the fastest of them, so the fastest stands about 1.2
times above them (`Thresholds.pace_contrast`, `pace_contrast_holds`, and its SQL twin `pace_contrast_sql`). Endurance
athletes run most of their sessions easy, about four in five (Seiler 2010,
[doi.org/10.1123/ijspp.5.3.276](https://doi.org/10.1123/ijspp.5.3.276)), so a quarter still finds the easy runs in a
short window after a break, where a hard and a moderate run can be half of it, while one slow jog among easy runs does
not make the easy pace a hard effort.

A run/walk stands for no easy pace, so the comparison reads continuous runs alone (`Thresholds.contrast_window`,
`continuous_sql`): the sessions the working and resting reader of ADR 0003's update of 2026-12-12 read as run/walks
(`work_run_walk`, schema v75) are left out, the fastest included, and a window with no continuous run holds no evidence.
A run/walk is a run that walks often or walks much, not one that walks once (`WorkRest.run_walk_of`): walk breaks, each
a resting stretch of 30 s or more mostly walked, lie in two or more of the gaps between its running stretches, or in one
gap that holds at least a twentieth of the seconds from its first running stretch to the end of its last. Structured
run/walk sessions walk more or more often: every run/walk session of the NHS Couch to 5K plan
([NHS](https://www.nhs.uk/better-health/get-active/get-running-with-couch-to-5k/couch-to-5k-running-plan/)) walks at
least twice but two, which walk once for 24% and 13% of their span (run 8, walk 5, run 8; run 10, walk 3, run 10), and
Galloway's run-walk-run ratios ([Galloway](https://www.jeffgalloway.com/training/marathon-training/)) walk at least a
tenth of every cycle and repeat it. A tempo run with one minute's walk break, or a run that walks one short hill, stays
in the comparison: a minute's walk is a twentieth of a 20-minute run, the window the comparison reads. The twentieth is
a labelled best approximation (ADR 0026), and `metrics_rev` 67 rereads every run under it. A run/walk's best 20 minutes
hold its walks, and the reader finds its walk breaks but reads a slow runner's running, close to her walking, a little
slow: running at 2.0 m/s between walks at 1.5, its working speed reads 1.67 to 1.73 m/s. By either number a Couch to 5K
run/walk reads slower than the same runner's continuous jog at 2.1, and the jog would stand as the hard effort and set
the threshold at easy pace. Comparing continuous runs alone needs only the reader's run/walk call, not its reading of
two close speeds.

A pace window none of whose bests heart rate judged derives only when the contrast holds
(`Thresholds.pace_evidence_sql`, in both arms of analyze's pace derivation and in `Db.derive_speed_threshold!`);
otherwise its threshold is unknown, as a window without evidence is under point 4. A window with any judged best keeps
point 5's rule: heart rate judges it. Power windows and swims are unchanged.

A run without a threshold is not scored on its pace against an invented one. It falls down ADR 0003's ladder to heart
rate, then session-RPE, then relative effort, so the athlete's rating of it (`stride rate <id> <1-10>`) scores it, and
with none of them it is unscored and says why: `activity`'s `unscored_reason_code` is `no_threshold_pace`, `doctor`
counts such runs (`runs_without_threshold`) apart from the sessions with nothing to score, and says what scores them.
`doctor` and every threshold row name the cause `no_hard_pace` with the window's `quartile_best` beside its fastest
best, and what sets the threshold: 20 minutes run well above the easy runs, a strap, or a marked `5k` test (ADR 0020),
which is not judged.

The quarter and the line are a labelled best approximation (ADR 0026), read from the athlete's own window rather than a
population figure, with two limits. A window holding fewer easy runs than a quarter of its sessions derives no
threshold. And the rule reads speed, not effort, so a tempo run that far above the easy runs stands as evidence, and the
threshold then derives from the tempo's pace, below the athlete's own. A detected work block (ADR 0008) was considered
as evidence and not used: the detector reads a block's contrast with the rest of its session, which a tempo block holds
as a threshold block does, so it adds no witness the window's contrast lacks. The `phone-runner` fake athlete holds a
spell of easy runs longer than a threshold window, and its build fails unless every run whose 60 days hold only easy
runs has no threshold pace, the two of them it rates score on their ratings, and every run whose 60 days hold a hard one
keeps the threshold it was built with; the `beginner`'s build fails unless her runs, their heart rate taken away, set no
threshold pace. `metrics_rev` 58 rescores history.

## Update, 2026-12-16: pace populations are split by setting (#1043)

Running's and swimming's pace populations are split by the session's setting (ADR 0003, update of the same date): a run
outdoors or on a treadmill, a swim in a pool or in open water. One function names a session's population,
`Sports.pace_population` and its SQL twin `Sports.pace_population_sql`, and both analyze's scoring and every threshold
read today (`Db.test_population`, behind `doctor`, `summary`, `pace-curve` and the plan's pricing) call it, so the row
doctor prints is the threshold the sessions it names are scored against. A run or a virtual run is its family at its
setting, so a virtual run, a treadmill by its name, shares the treadmill runs' population and a road run's population
holds road runs alone; a swim is its family at its setting; a trail run and an `OpenWaterSwim` keep populations of their
own, as they had, and every other type is its own. Treadmill runs now store their speed bests, so a treadmill run is a
best and evidence in its population's window, and only there; an open-water swim's 400 m and 200 m efforts are evidence
for open water's critical swim speed alone. Each arm of the pace derivation, its cold-start arm's first 60 days, its
evidence window and the tests in force compare a session's population with the scored one's (`Analyze.pace_peer_sql`),
as they split the rowing family's power by the water. A marked pace test on a treadmill run is no longer refused: it
sets the treadmill population's threshold alone (`Analyze.test_in_force_sql`, `Db.test_in_force_today!`), and
`test_speed_not_counted` is left for the sessions that store no speed best, a row on the water and an indoor ride. A
window with fewer than two bests or none hard has no threshold, as any window does; a session in it with usable heart
rate scores from its heart rate, and one without is scored against its family's threshold at the other setting under a
load model of its own (ADR 0003), never against an invented one. The evidence rule, the 0.95 factor, the 60-day window
and the two-session rule are unchanged, and power populations are not split by setting.

## Update, 2026-12-18: a run or a swim with no threshold fills from the athlete's median (#994)

A run or a swim without a threshold pace is still never scored on its pace against an invented one. When it also carries
no heart rate, rating or relative effort, it is no longer left unscored: ADR 0003's median fill scores it from the
athlete's own measured sessions of its sport type in the 90 days before it, labelled `imputed` at low confidence, and
only with fewer than five such sessions is it unscored, with `unscored_reason_code` `too_few_measured`. ADR 0003's
update of the same date records why. Every threshold row and `doctor` still say what sets the threshold, and the
athlete's rating still replaces the estimate.

## Update, 2026-12-23: a self-reported threshold fills a population with no evidence (#1119)

[ADR 0032](0032-a-told-effort-sets-a-threshold-until-a-measured-one-replaces-it.md) amends points 4 and 7. Without
evidence the derived threshold is still unknown, and evidence is judged as above. An activity of a population with
neither evidence nor a marked test scores against the athlete's self-reported threshold when one is in force for it,
labelled as such, from 60 days before the told effort to 90 days after, until the first evidenced derivation or marked
test in that population replaces it, faster or slower. A self-report is not a configuration key: it is a judgment-tier
row of the athlete's own words, and the derivation never reads it, so the gate cannot be satisfied by it.

A told effort also outranks a derivation heart rate judged none of the bests of, unless that derivation stands above it:
[ADR 0032's update of 2026-12-24](0032-a-told-effort-sets-a-threshold-until-a-measured-one-replaces-it.md) states the
rule and what "unjudged" means for each population.

## Update, 2026-12-26: the split against an unjudged threshold is not known (#1219)

Point 5 keeps a power window with no heart rate in it deriving as it always did, and the update of 2026-12-13 lets a
pace window with none derive on its runs' contrast; either threshold is `unjudged`. Its load stands, labelled, at medium
confidence. The easy, moderate and hard split read against it does not: ADR 0025's update of the same date holds it as
not known on every surface, says what settles it, and names what still stands on the threshold and why. The derivation
itself is unchanged.
