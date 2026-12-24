# 0032. A told effort sets a threshold until a measured one replaces it

Accepted 2026-12-23 (#1119). Applies to running, cycling, rowing and swimming. Amends ADR 0020 (threshold tests) and ADR
0024 (a derived threshold stands on a hard effort) where they say otherwise, as the section of that name below states.

## Context

A threshold is derived from a window of hard efforts (ADR 0024) or set by a marked test (ADR 0020). An athlete who has
never trained hard, or who is new to stride, has neither, so little of their first weeks is scored against a threshold.
The established apps let the athlete supply one. The athlete is asked for one recent best effort per sport, in the terms
that sport uses, and the engine turns it into that sport's threshold through a published relation (ADR 0026). The number
is human input that nothing can re-derive, and it is a memory, whose likely error is optimism.

Every relation below was read before it was used, and each source is listed with what of it was read. A source read only
as an abstract says so; so does a book that could not be read at all.

## Sources

Each source below gives what of it was read, its population, the range and error it states, the words relied on, and
whether it supports the use made of it here.

### Running sources

- **Riegel 1981**, "Athletic records and human endurance", Am Sci 69:285–290. Read: not read; the journal page is behind
  JSTOR, and the one copy found online refused automated reads. It is read here through the three full texts that
  follow. Population: world records in running, swimming, walking and other sports. Range: the "endurance range", about
  3.5 to 230 minutes, as secondary sources give it. Error: none stated for an individual. Supports: yes, through the
  texts below.
- **Vickers and Vertosick 2016**, BMC Sports Sci Med Rehabil 8:26,
  [doi.org/10.1186/s13102-016-0052-y](https://doi.org/10.1186/s13102-016-0052-y). Read: full text (PMC5000509).
  Population: 2,303 recreational runners from an internet survey; 3 men and 4 women met an Olympic standard. Range:
  races from 5 km to the marathon. Error: for the marathon, Riegel's mean squared error was 380.7 against 227.6 for a
  model on one prior race, and its median prediction 10:09 too fast. Words: Riegel's formula "was well-calibrated for
  races up to a half-marathon, but dramatically underestimated marathon time"; for the half marathon and 10 km there was
  "no evidence of a difference" from good calibration (p = 0.3 and 0.9); "Riegel cited a k of 1.08 for elite runners and
  1.05 to 1.06 for male recreational runners aged 40 to 70 [...] while the Runner's World online calculator uses a
  constant of 1.06". Supports: yes, the exponent and the ceiling at the half marathon.
- **Drake, Finke and Ferguson 2024**, Eur J Appl Physiol 124:507–526,
  [doi.org/10.1007/s00421-023-05274-5](https://doi.org/10.1007/s00421-023-05274-5). Read: full text (PMC10858092), a
  modelling review. Words: the power-law model "was popularised in running by Riegel"; race calculators estimate only
  the speed "whilst the endurance parameter is fixed to F = 1.06"; F "is likely to be different for different athletes".
  Supports: yes, the form and the fixed exponent, and that one runner's exponent differs from it.
- **Emig and Adam 2024**, Front Physiol 15:1372092,
  [doi.org/10.3389/fphys.2024.1372092](https://doi.org/10.3389/fphys.2024.1372092). Read: full text (PMC10965763).
  Population: world records, men and women, and the personal bests of two record holders. Words: Riegel's exponent β
  "varies between 0.054 and 0.083, depending on age and gender"; "a modified, broken power law yielded a crossover
  duration t c between 3 min and 4 min which is too short to be consistent with direct laboratory measurements"; in
  their own model the time maximal aerobic speed is held "has approached a value which is slightly less than 6 min" for
  men's records and about 5.5 min for women's, and 8 and 10 minutes for the two record holders. Supports: yes, the
  spread of the exponent. It weakens the floor at 3.5 minutes (Decision 1).
- **Daniels and Gilbert**, *Oxygen Power* (1979), and Daniels, *Daniels' Running Formula*. Read: not read; both are
  books, the publisher's own calculator refused automated reads, and only third-party calculators and a coach's copy of
  the tables were found. Supports: not used.
- **McGehee, Tanner and Houmard 2005**, "A comparison of methods for estimating the lactate threshold", J Strength Cond
  Res (PubMed 16095403). Read: abstract. Population: 27 competitive distance runners and triathletes. Error: the
  velocity at 4 mmol/l of lactate was estimated from VDOT with an SEE of 0.41 m/s, and from a 30-minute time trial with
  0.21 m/s. Words: both estimates "did not differ (P>0.05) from the criterion". Supports: a bound on what any threshold
  read from a race can do.

### Cycling sources

- **Borszcz et al. 2018**, Int J Sports Med 39:737–742,
  [doi.org/10.1055/s-0044-101546](https://doi.org/10.1055/s-0044-101546). Read: full text, the authors' accepted
  manuscript (kar.kent.ac.uk/69657). Population: 23 trained male cyclists, VO2max 59.4 ± 5.9 ml/kg/min. Range: a
  20-minute and a 60-minute time trial. Error: FTP20 236 ± 38 W against FTP60 231 ± 33 W, a bias of −4 W with 95% limits
  of −40 to 32 W. Words: Allen and Coggan define FTP "as the highest PO a cyclist can maintain in a quasi-steady state
  for approximately 60 min", and "suggested FTP60 could be determined as 95% of the mean PO in a 20-min TT"; "these
  measures should not be used interchangeably unless their relationship is tested on an individual basis". Supports: yes
  for a group, with an individual error near ±15%.
- **Borszcz et al. 2019**, Int J Sports Physiol Perform,
  [doi.org/10.1123/ijspp.2018-0572](https://doi.org/10.1123/ijspp.2018-0572). Read: abstract; the repository copy did
  not load. Population: 15 cyclists, 7 trained and 8 well trained. Error: against MLSS, a bias of 1.4% ± 9.2% and a
  typical error of 4.7%; 1.4% ± 11.8% in the trained, 1.3% ± 7.4% in the well trained. Words: "trained and well-trained
  cyclists can use FTP as a noninvasive and practical alternative to estimate MLSS". Supports: yes.
- **MacInnis, Thomas and Phillips 2019**, Int J Sports Physiol Perform 14:38–45,
  [doi.org/10.1123/ijspp.2018-0100](https://doi.org/10.1123/ijspp.2018-0100). Read: abstract. Population: 8 trained male
  cyclists, VO2max 71 ± 5 ml/kg/min. Range: 4-, 20- and 60-minute time trials. Error: 20-minute mean power of 342 and
  344 W against a 60-minute mean power of 309 W. Words: "The mean power output (MPO) from a 60-min time trial (TT)-also
  known as functional threshold power, or FTP". Supports: yes for the hour as FTP; it weakens the 0.95 (Consequences).
- **Tramontin, Borszcz and Costa 2022**, Int J Sports Med,
  [doi.org/10.1055/a-1524-2312](https://doi.org/10.1055/a-1524-2312). Read: abstract. Population: 21 trained cyclists.
  Error: 256 and 257 W over 20 minutes after the protocol's warm-up with a 5-minute effort, 270 W after the shorter
  ones. Words: "the resultant functional threshold power may be different depending on whether the original protocol
  with a 5-min time trial is followed or not". Supports: it weakens the 0.95 for a remembered effort (Consequences).

### Rowing sources

- **Concept2, watts calculator**,
  [concept2.com/training/watts-calculator](https://www.concept2.com/training/watts-calculator). Read: the whole page.
  Words: "watts = 2.80/pace³", "where pace is time in seconds over distance in meters"; its example, a 2:05 split, is
  about 179.2 W. Supports: yes. The 0.95 on top of it is cycling's, as ADR 0020's update for rowers records.

### Swimming sources

- **Wakayoshi et al. 1992**, Eur J Appl Physiol, [doi.org/10.1007/BF00717953](https://doi.org/10.1007/BF00717953). Read:
  abstract. Population: 9 trained college swimmers, in a flume. Words: critical velocity correlated with the velocity at
  the onset of blood lactate accumulation (r = 0.949) and with mean 400 m freestyle velocity (r = 0.864). Supports: yes,
  as ADR 0020 reads it.
- **Wakayoshi et al. 1993**, Eur J Appl Physiol, [doi.org/10.1007/BF00863406](https://doi.org/10.1007/BF00863406). Read:
  abstract. Population: 8 swimmers. Range: an all-out 200 m and 400 m. Words: "vcrit [...] is calculated as the slope of
  the line connecting the two times required to swim 200 m and 400 m"; at 100% of it, lactate held near 3.2 mmol/l.
  Supports: yes.
- **Scott, Burden and Dekerle 2024**, J Hum Kinet 90:239–251,
  [doi.org/10.5114/jhk/170882](https://doi.org/10.5114/jhk/170882). Read: full text (PMC10875687). Population: 32
  national-level swimmers, 10 of them front crawl, each swimming three 200 m and three 400 m trials. Error: critical
  speed from a 200 m and a 400 m repeated with a typical error of 0.04 m/s or less, a CV under 4%. Words: 200 m and 400
  m performances had a "coefficient of variation of < 2%" and the derived critical speed was reliable "for all strokes".
  Supports: yes, the error of the two-time CSS itself.
- **Zacca, Fernandes, Pyne and Castro 2016**, J Strength Cond Res 30:1365–1372,
  [doi.org/10.1519/JSC.0000000000001239](https://doi.org/10.1519/JSC.0000000000001239). Read: abstract. Population: 10
  age-group swimmers, 14 to 16 years old. Range: a single all-out 400 m front crawl. Error: an RMSE of 0.02 m/s against
  a four-parameter critical velocity. Words: "CV4par = 0.92 × v400". Supports: not used (Decision 1).

## Decision

### 1. One relation per sport, with its range and its refusals

Each relation is a pure function in `src/cli/Thresholds.roc` and returns a typed refusal outside its range. Its worked
numbers and the edges of its range are pinned by expects there.

**Running: Riegel's endurance equation carried to an hour** (`Thresholds.run_threshold_from_effort`, through
`Thresholds.run_hour_speed`). Riegel's equation is t = a × d^k. Solved for the distance an hour covers, an effort of d
metres in t seconds gives the hour's speed as (d / t) × (3600 / t)^(1/k − 1). stride's threshold pace is the hour's
speed, the running counterpart of FTP, which the derivation reads as 0.95 × the best 20 minutes (ADR 0024, ADR 0025);
carried from a 20-minute effort, Riegel's equation gives 0.940 of its speed against the derivation's 0.95, so the told
and the derived number name one quantity. k is 1.06, Riegel's figure for recreational runners and the one race
calculators fix.

- Range: from 1,500 m and at least 3.5 minutes, the floor of Riegel's endurance range, up to the half marathon's
  21,097.5 m, the longest race Vickers and Vertosick found it calibrated for. Below it the refusal is `TooShort`, past
  it `TooLong`. The floor is the weakest edge: Emig and Adam put the time a runner holds maximal aerobic speed near 6
  minutes and call a bend at 3 to 4 minutes too short, which would place the relation's lower end nearer 6 minutes. A
  1,500 m takes a beginner 7 minutes or more and a trained runner under 5, so the floor matters for trained runners'
  shortest efforts, whose hour is read across the widest spread of the exponent (below). A run faster than the men's
  world record at the longest standard distance it covers (1,500 m, the mile, 3,000 m, 5,000 m, 10,000 m, the half
  marathon, ratified by World Athletics) is `PastRecord`, the same kind of physical bound as `Thresholds.css_max_speed`.
- Error: the exponent of one runner is not known. Riegel's figures run from 1.05 to 1.08 by age, sex and level, which
  moves the hour read from a 25-minute effort by +0.8% to −1.5%, and from a 13-minute one by +1.4% to −2.6%; the spread
  grows with the effort's distance from an hour. Against a lactate criterion, a threshold read from VDOT missed with an
  SEE of 0.41 m/s and one read from a 30-minute time trial with 0.21 m/s (McGehee et al., abstract); no such figure was
  found for Riegel's hour. A time remembered 5% short raises the threshold 5.0%, and 10% short 10.5%.
- **Daniels' threshold pace is not used.** His tables and the Daniels and Gilbert equations are in books that could not
  be read, and the only copies found were third-party calculators. Riegel to an hour is the relation of record. On the
  widely reproduced form of the Daniels and Gilbert equations, VO2 = −4.60 + 0.182258 v + 0.000104 v² and a fraction of
  VO2max of 0.8 + 0.1894393 e^(−0.012778 t) + 0.2989558 e^(−0.1932605 t), threshold pace at 88% of VDOT reads 0.1% to
  0.7% slower than Riegel's hour for efforts of 13 to 36 minutes. That is our arithmetic, on equations not checked
  against the book.
- **The `5k` and `3k` test kinds read the same function** over the session's fastest 5 km or 3 km, in place of the fixed
  factors 0.94 and 0.90, so a told 5 km and a marked one of the same time give one threshold. The factor now depends on
  the trial's time, as the section on tests below states.

**Cycling: a 20-minute or a 60-minute average power** (`Thresholds.ftp_from_effort`). FTP is the highest power held for
about an hour, so a told hour's average is FTP itself. A told 20-minute average sets 0.95 of it
(`Thresholds.ftp_from_best_20min`), the relation a marked `ftp20` test and the derivation read.

- Range: exactly 20 minutes or exactly an hour. Every other duration, a ramp's last minute and a 5-minute effort among
  them, is `UnpublishedDuration`: no factor for it was found. No watts is `NoEffort`. No upper bound on watts is set
  here; one needs a published record and is not decided.
- Error: against MLSS the 20-minute FTP is off by 1.4% on average and by up to ±9% for one rider (Borszcz et al. 2019);
  against the hour's own average it is off by −4 W on average and by about ±15% for one rider (Borszcz et al. 2018).
  Power remembered 5% high raises the FTP 5%.
- A rider whose watts come from a speed or a heart rate, Strava's estimated power, has no power to tell. The engine
  cannot tell such watts from a power meter's; the coach asks.

**Rowing: an erg piece of 20 minutes or more** (`Thresholds.erg_ftp_from_effort`, and `Thresholds.erg_ftp_from_watts`
for the monitor's average watts). A distance and a time become watts through Concept2's watts = 2.80 / pace³
(`Scoring.concept2_watts`), times the athlete's erg scale (`Scoring.erg_scale`, 1 when it is not known, as every erg
row's pace then reads Concept2 watts), and an FTP through the 0.95 a marked `ftp20` on an erg reads (ADR 0020's update
for rowers). The 0.95 is cycling's factor; no rowing study behind it was found, and every surface that shows a rowing
self-report says so. Monitor watts are on the monitor's own scale, as a measured erg row's are, and are not scaled.

- Range: 20 minutes or more; under it, a 2,000 m among them, is `TooShort`, since no single factor turns a 2,000 m into
  a threshold (ADR 0020's update for rowers). An average faster than `Scoring.erg_record_speed`, which no stroke of the
  fastest sprint on record reaches, is `PastRecord`; it is a loose bound. A time on the water sets no erg threshold (ADR
  0003, ADR 0024): the parser that reads the answer refuses it.
- Error: a piece's mean pace understates its best 20 minutes, and the cube of a mean speed understates the mean of the
  cubed speeds, so both read low; a longer piece reads lower. The cube triples a remembered time's error: 5% short is an
  FTP 16.6% high, 10% short 37.2%. A logged piece, from the monitor's memory or Concept2's logbook, is the answer to ask
  for.

**Swimming: an all-out 400 and 200, in one answer** (`Thresholds.css_from_times`). Critical swim speed is the slope of
the distance-time line through both, the method ADR 0020 already reads for a `css` test, by the same rules
(`Thresholds.css_pair`): the 200 faster per length than the 400 by at least `Thresholds.css_pace_gap_s` over the 400,
else `NotHard`, and no CSS past the 400 m world record's speed, else `PastRecord`. The line holds in any unit, so a
yards pool's 400 yd and 200 yd give (365.76 − 182.88) / (t400 − t200). Telling both times is the athlete's statement
that both were all-out, as marking a test is, so `Thresholds.css_min_ratio`, which judges a derived pair, does not
apply. One time alone is `OneTime`.

- Error: the two-time CSS of national-level swimmers repeats within 0.04 m/s (Scott et al.). Both times remembered 5%
  short raise CSS by 1/0.95, so an hour at the true CSS scores 86. One time remembered short moves CSS twice as far,
  either way, since CSS divides by the gap between the times; a 400 remembered short enough to be faster per length than
  the 200 is refused as `NotHard`.
- **Zacca et al.'s single 400 m is not used.** Their critical velocity is fitted through six distances with a
  four-parameter model, a different quantity from the two-time CSS, and was measured on ten swimmers aged 14 to 16. On
  the two-time line, CSS = v400 × (1 − D′ / 400), 0.94 to 0.955 of v400 at the D′ of 18 to 24 m Scott et al. measured,
  against Zacca's 0.92: for a 400 m in 7:00 and a 200 m in 3:20, 3.6% below the swimmer's own CSS (our arithmetic).

### 2. What replaces it

A self-report fills only what tests and derivations leave empty, and the first of them replaces it, faster or slower.
For an activity of the self-report's population, a marked test in force wins (ADR 0020 point 3, the higher of the test
and the derivation), then a derived threshold with evidence (ADR 0024), and only then the self-report. The self-report
retires on its retirement date: the first date on or after its effort date on which a marked test or an evidenced
derivation gives the population a threshold. From that date it scores nothing more, even if the derivation lapses later,
and it does not come back. Each sport's population, and what retires it:

| Sport    | Population                                                              | Retired by the first                                               |
| -------- | ----------------------------------------------------------------------- | ------------------------------------------------------------------ |
| Running  | road runs (`Sports.pace_population`)                                    | marked `5k` or `3k`, or a derived threshold pace with evidence     |
| Cycling  | the ride family's power, indoors and out                                | marked `ftp20`, `ramp` or `cp3-12`, or a derived FTP with evidence |
| Rowing   | the erg's power, never the rows on the water                            | marked `ftp20` on an erg, or a derived erg FTP with evidence       |
| Swimming | pool swims, or open water if the athlete says the times were swum there | marked `css`, or a derived CSS                                     |

The replacement never reads the self-report: evidence is a heart rate against zones, a contrast within the athlete's own
window, or the athlete's mark. So a wrong self-report cannot keep itself in force. The rows scored before the retirement
date keep the threshold they were scored with, which is ADR 0005's period accuracy; the rows from it on rescore through
the existing comparisons.

### 3. How far back it scores

From 60 days before its effort date, the derivation's own window (ADR 0005), to 90 days after it
(`Thresholds.test_in_force_days`), or to its retirement date if that comes first. The effort date is the date the
athlete gives, the day it was told when they give none. Older history keeps what scored it before.

### 4. Confidence

`load_model` is unchanged. Confidence is derived at read time from it and the source of the threshold, as ADR 0000 §4
derives every tier: a row scored against a self-reported threshold is medium, not high. The `source` fields that name
`test` or `derived` gain the value `self_reported`, an addition under ADR 0000 §9c.

### 5. The checks `doctor` makes

Each is read from numbers analyze already stores, states a measurement beside the threshold (ADR 0012), and feeds no
threshold.

1. **Harder than it allows.** A session whose best 20 minutes beats what the self-report allows for 20 minutes: for
   power, above FTP / 0.95; for running, faster than Riegel's equation gives for 20 minutes from the told effort; for
   swimming, a hard 400 m effort faster than the told 400.
2. **Easier than the heart rate says.** A session whose heart rate judged its best 20 minutes hard (ADR 0024's 300 s)
   while that best sat below the self-report's line: 0.88 of the threshold speed for running (Friel's top of zone 2,
   `Intensity.run_easy_below`) and 0.91 of FTP for power (the power split's hard line, below which it reads tempo); for
   swimming, a hard swim whose 400 m effort was slower than the told CSS, which an all-out 400 never is. An athlete with
   no strap gets no such check, and the item says so.
3. **Retired.** For 28 days after its retirement date, a line naming the told threshold, the one that replaced it, the
   difference, and how many sessions before the date were scored against the self-report.

### 6. Where it is kept

The athlete's words, not the computed value, in a judgment-tier table of its own (ADR 0000 §3): the sport, the distance
and time or the watts and duration, the effort date, the date told, and the relation. The value is computed when read,
so the erg's follows the erg scale in force, and a change to a relation is a `metrics_rev` change that moves exactly the
rows it scored. `threshold_tests` cannot hold it: every read of that table joins an activity, and a told effort has
none.

## What it does not cover

- **A runner who cannot yet run 1,500 m without walking.** Every relation above describes a continuous maximal run, and
  ADR 0024's update for strapless windows already reads a run/walk as standing for no pace. Their runs score from heart
  rate, then a rating, then the median fill (ADR 0003), and the first continuous run of 1,500 m or more, told or marked,
  sets a threshold.
- **A rider without a power meter.** There is no power to tell. Rides score from heart rate, then a rating, then
  relative effort, then the median fill, as they do today (ADR 0003: rides never score on speed).
- **A swimmer who knows only a 25 m time, or cannot swim 400 m without stopping.** A 25 m lasts seconds and lies far
  outside any critical-speed model. Swims score from heart rate, a rating or the median fill, and `doctor` says what
  sets CSS.
- **A rower who has never rowed 20 minutes hard.** There is nothing to set; the derivation or a marked `ftp20` sets the
  FTP once the erg records such a piece.
- **A marathon, an effort under 3.5 minutes, a ramp test, a 2,000 m, a single swim time.** Each is refused with its
  reason.

## What this amends

- **ADR 0020, point 2.** The `5k` and `3k` kinds no longer set 94% and 90% of the trial speed. They set Riegel's hour
  from the trial (`Thresholds.run_hour_speed`), the relation a told run reads. Point 3, the higher of a test and the
  derivation for 90 days, is unchanged and does not apply to a self-report, which only fills a population with neither.
- **ADR 0024, points 4 and 7.** Without evidence the derived threshold is still unknown, but the activity is no longer
  left without a threshold when a self-report in force covers it: it scores against the self-report, labelled as such.
  No configuration key sets a threshold; a self-report is not one, but a judgment-tier row of the athlete's own words,
  read only where nothing measured exists.

## Marked tests after this change

A test's value is computed once, when it is marked, and stored (ADR 0020 point 1), so no stored test moves and no
athlete's threshold moves until they mark a test again. A test marked from now on stores Riegel's hour instead of the
fixed factor, which moves it by the trial's time:

| Trial         | Old factor | Riegel's hour | Change |
| ------------- | ---------- | ------------- | ------ |
| 5 km in 15:00 | 0.94       | 0.9245        | −1.6%  |
| 5 km in 20:00 | 0.94       | 0.9397        | 0.0%   |
| 5 km in 25:00 | 0.94       | 0.9517        | +1.2%  |
| 5 km in 30:00 | 0.94       | 0.9615        | +2.3%  |
| 5 km in 35:00 | 0.94       | 0.9700        | +3.2%  |
| 5 km in 40:00 | 0.94       | 0.9773        | +4.0%  |
| 3 km in 9:00  | 0.90       | 0.8982        | −0.2%  |
| 3 km in 12:00 | 0.90       | 0.9129        | +1.4%  |
| 3 km in 15:00 | 0.90       | 0.9245        | +2.7%  |
| 3 km in 20:00 | 0.90       | 0.9397        | +4.4%  |

A slower runner's test sets a faster threshold than before, so their runs score up to about 8% less load; a 15-minute 5
km sets a slower one. The e2e check headed "a 5k test sets the hour's speed Riegel's equation reads from the trial"
holds the stored value at 4.650 m/s for 5 km in 1,000 s, where the fixed factor stored 4.700.

## Worked numbers

Each is pinned by an expect in `src/cli/Thresholds.roc`. "Optimistic" is a time remembered 5% or 10% short, or a power
5% or 10% high; the load is that of an hour held at the true threshold, scored against the told one.

| Sport    | Athlete      | Told                             | Threshold               | 5% optimistic             | 10% optimistic |
| -------- | ------------ | -------------------------------- | ----------------------- | ------------------------- | -------------- |
| Running  | beginner     | 2 km in 13:00                    | 2.351 m/s, 7:05 a km    | +5.0%, 91                 | +10.5%, 82     |
| Running  | intermediate | 5 km in 25:00                    | 3.172 m/s, 5:15 a km    | +5.0%, 91                 | +10.5%, 82     |
| Running  | trained      | 10 km in 36:00                   | 4.498 m/s, 3:42 a km    | +5.0%, 91                 | +10.5%, 82     |
| Cycling  | beginner     | 20 minutes at 130 W              | 123.5 W                 | 129.7 W, 91               | 135.9 W, 83    |
| Cycling  | intermediate | 20 minutes at 230 W              | 218.5 W                 | 229.4 W, 91               | 240.4 W, 83    |
| Cycling  | trained      | 20 minutes at 320 W              | 304.0 W                 | 319.2 W, 91               | 334.4 W, 83    |
| Rowing   | beginner     | 4,000 m in 20:00, a 2:30.0 split | 98.5 W                  | refused, under 20 minutes | refused        |
| Rowing   | intermediate | 6,000 m in 24:00, 2:00.0         | 192.4 W                 | 224.4 W, 74               | 263.9 W, 53    |
| Rowing   | trained      | 6,000 m in 20:30, 1:42.5         | 308.8 W                 | refused, under 20 minutes | refused        |
| Swimming | beginner     | 400 m in 10:00, 200 m in 4:40    | 0.625 m/s, 2:40 a 100 m | 0.658 m/s, 86             | 0.694 m/s, 73  |
| Swimming | intermediate | 7:00 and 3:20                    | 0.909 m/s, 1:50         | 0.957 m/s, 86             | 1.010 m/s, 73  |
| Swimming | trained      | 5:00 and 2:24                    | 1.282 m/s, 1:18         | 1.350 m/s, 86             | 1.425 m/s, 73  |

An easy run at 0.75 of the true threshold scores 51 an hour against a 5% optimistic one and 46 against a 10% one,
instead of 56; an easy ride at 0.65 of FTP scores 38 and 35 instead of 42. A swimmer's 200 alone remembered 5% short
scores the hour 114; their 400 alone scores it 74 for the beginner, and for the intermediate and the trained swimmer is
refused as faster per length than their 200.

## Consequences

- A slower runner's newly marked `5k` or `3k` test stores a faster threshold than before; a stored test keeps its value.
  The pure relations change no other stored number, and `metrics_rev` stays where it is until the self-report scores
  rows.
- **The 0.95 is weaker than a single figure suggests.** MacInnis et al.'s eight well-trained cyclists held 309 W for an
  hour after 343 W for 20 minutes, a ratio of 0.90 (our arithmetic on the abstract's means), so 0.95 read their hour
  5.5% high, where Borszcz et al.'s 23 trained cyclists put it 2% high and not significantly. And Allen and Coggan's
  0.95 assumes their warm-up with a 5-minute effort, which lowered the 20 minutes by about 5% (Tramontin et al.); a
  remembered best 20 minutes without it reads that much higher. Both errors read a told FTP high, the direction
  `doctor`'s second check watches.
- Rowing's FTP rests on cycling's factor, and its error is tripled by the cube; rowers are the first population
  `doctor`'s checks matter for.
- A told threshold is the athlete's statement. Nothing in the engine checks it except the records and the swim pair's
  rules, until a session in its span measures more.

## Update, 2026-12-24: a told effort outranks an unjudged threshold (#1169)

ADR 0024 lets a window with no heart rate in it derive as it always did, so an athlete who never wears a strap still
scores by power. Such a window holds evidence only because heart rate judged none of its bests, and nothing in it says
its fastest best was hard: an athlete with power and no strap who only trains easy, on a smart bike or a rowing machine,
derives an FTP from easy sessions, which then score as hard. Section 2 counted that derivation as evidenced, so it
replaced the athlete's told effort and setup stopped asking for one.

**What is unjudged.** A derived threshold is unjudged when heart rate judged none of the bests on its signal in the
window it derives over and no marked test sets it (`Thresholds.unjudged_sql`, the one definition). Power reaches it
whenever no best in the window carries heart rate over half its window: rides indoors and out, rows on an erg, measured
or read from their pace as Concept2 watts, and rows on the water. Pace reaches it through the contrast of ADR 0024's
update for strapless windows: a window heart rate judged none of derives only when its continuous runs hold the
contrast, and a threshold derived so is unjudged, since the contrast cannot tell a tempo run from a threshold effort.
Swims never reach it: critical swim speed counts only the efforts of swims heart rate judged hard. The derivation's sign
carries it (`Thresholds.signed_factor_sql`), and every scored row stores the source `unjudged` where `derived` was.

**The rule** (`Told.resolve`, which analyze applies to each session at its date and every surface reads through
`Db.threshold_today!`):

1. A marked test in force and a derivation heart rate judged win over a told effort, faster or slower, as before.
2. A told effort in force outranks an unjudged derivation whose threshold is no higher than the told one, compared in
   whole watts or thousandths of a m/s, the units a scored row stores; a tie keeps the told one.
3. An unjudged derivation above the told threshold wins, as does one beside a test in force or with nothing told.
4. A told effort is retired by the first session of its population on or after its effort date that proves more
   (`Told.retires_sql`): one scored against a marked test or a derivation heart rate judged, faster or slower, or
   against an unjudged derivation above the told threshold. An easy-only athlete's low FTP therefore never replaces a
   truthful told one, and one who told too low is corrected by her own sessions. The retirement reads each row's stored
   source and, for an unjudged row, its value against the told threshold, never a source a told effort set, so the order
   in which an effort is told, a test marked and sessions synced does not change which row retires it.

**An athlete who told nothing** keeps every number she had: the unjudged derivation scores her sessions at the value it
had, and only its label changes. Every surface that shows a threshold names the source `unjudged` (`doctor`'s and
`summary`'s threshold rows, `summary.ftp.source`, `zones.source`, `power-curve`'s `ftp_source`, `pace-curve`'s
`threshold_source`, `activity`'s `threshold_source`, the window's curves), and each threshold row's `next` says in plain
words what settles it (`Health.settle`): heart rate on one hard session, a marked test of the population's kind, or a
recent best effort told to stride, where a told effort sets the population's threshold. A row on the water names no
telling, since no told effort sets the water's threshold. `doctor`'s THRESHOLDS summary names the populations an
unjudged threshold sets.

**Setup keeps asking.** `setup`'s owed efforts and the window's pointer to tell one read one definition
(`Sports.unmeasured_told_sports_sql`): a sport is measured when a session of it was scored against the source `test` or
`derived`, so a sport only an unjudged derivation scored is still asked.

Section 2's table and the amendment of ADR 0024's points 4 and 7 read with "a derived threshold with evidence" meaning
one heart rate judged. `metrics_rev` 68 rescores every row once; no column is added.
