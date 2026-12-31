# 0020. threshold tests anchor a family's threshold

Accepted 2026-11-11 (#639). Amends ADR 0005 (thresholds in force when an activity happened) and ADR 0002 (derived FTP).

## Context

Every threshold the engine scores by is derived from a rolling window: a sport family's best 20-minute power × 0.95 over
60 days, and a sport type's best 20-minute speed × 0.95 over the same span. The derivation only sees whatever efforts
happened. An athlete whose training is steady class work never produces a maximal 20 minutes, so the estimate sits below
their real threshold, and the window's critical-power fit has no maximal points to fit through. A deliberate test is the
best evidence an athlete can produce, and nothing in the engine could tell it apart from any other session.

## Decision

1. **A test is a judgment-tier row.** `stride mark <activity_id> <kind>` stores the session, the kind and the threshold
   it yields in `threshold_tests`. The value is computed once, when the test is marked, from the session's stored
   streams with the filters analyze scores by, so a later stream re-pull cannot move a number the athlete accepted.
   `stride unmark` deletes the row.

2. **Kinds per signal, for every sport.** `ftp20`, `ramp` and `cp3-12` read a measured power stream and set a power
   threshold for the session's sport family, whatever the family. `css` is a swim protocol and `5k` / `3k` run
   protocols; they read the distance stream and set a threshold speed for the session's sport type, the same population
   the derived threshold pace uses. `tt30` reads the heart-rate stream and yields a lactate-threshold heart rate. A kind
   on a sport its protocol does not belong to, or on a session missing the stream it reads, is refused by name.

3. **Higher of the two, for 90 days.** For an activity on or after a test's date and inside 90 days of it, the threshold
   in force is the higher of the derivation and the newest test of the activity's population. A later test replaces an
   earlier one, even when it is lower. A higher derivation still wins, since it is newer evidence of fitness. Past 90
   days the derivation alone returns, so an old test cannot hold a detrained athlete's threshold up. analyze applies
   this through the same SQL in its SELECT and its recompute WHERE, so marking or unmarking a test rescores exactly the
   sessions it moves.

4. **Heart rate changes zones only on request.** A `tt30` threshold changes no scoring by itself. `--apply-zones` writes
   the per-sport zone ceilings for every sport type in the session's family from Friel's percentages of LTHR (85, 89,
   94, 99), and the zone signature analyze already compares rescores the family.

5. **The surfaces say which number they show.** `summary.ftp` and `zones` carry `source` (`test` or `derived`) and the
   test's kind and date; `power-curve` and `pace-curve` carry the test in force for the named sport's family. The
   window's power and pace curves draw a test's threshold when the window's own fit is not usable, and the career spine
   marks the months tests set.

## Consequences

- The tested threshold scores every session of its population for 90 days, so a test done badly holds a low threshold
  that long, unless a higher derivation overrides it or the athlete removes the test.
- A test row whose activity is later deleted from Strava drops out with it: every read joins `activities`.
- The 90-day span is a constant, `Thresholds.test_in_force_days`, spliced into analyze's SQL, so changing it rescores
  every affected activity on the next analyze.

## Not doing

- Fitting CP or CS through a test's own efforts. The window draws the test's threshold instead of an unusable fit;
  refitting is a separate change.
- Pace tests on walk or row families. `5k` and `3k` are running protocols, and `css` a swimming one; a protocol for
  another family needs its own kind.

## Update, 2026-12-11: a swim's threshold is critical swim speed, tested or derived from intervals (#886)

Critical swim speed (CSS) is the slope of the distance-time line through maximal swims, d = CS × t + D′, and in
competitive swimmers it tracked their 400 m speed and the speed at 4 mmol/l of lactate (Wakayoshi et al. 1992,
[doi.org/10.1007/BF00717953](https://doi.org/10.1007/BF00717953)). Computed from an all-out 400 m and 200 m alone, CSS =
(400 − 200) / (t400 − t200), and swimming at it held blood lactate steady (Wakayoshi et al. 1993,
[doi.org/10.1007/BF00863406](https://doi.org/10.1007/BF00863406)). TrainingPeaks scores swims against the same quantity,
CV = 200 / (T400 − T200)
([TrainingPeaks](https://www.trainingpeaks.com/learn/articles/calculating-swimming-tss-score/)), and Swim Smooth defines
CSS as "the pace you can sustain over 1500m at max effort", calculated "using a 400m and 200m time trial"
([Swim Smooth](https://blog.swimsmooth.com/p/understanding-training-zones)).

**The published method is the `css` test.** The athlete marks a session holding an all-out 400 m and a separate all-out
200 m, and `Thresholds.css_speed` stores (400 − 200) / (t400 − t200) as the sport type's threshold speed, by the rules
above. Each time is the session's fastest effort over that distance in the series analyze reads it by
(`Analyze.pace_input`): its laps when they mark a rest, else its stream, never across a hole longer than the series' own
break, and the 200 m from a stretch that ends before 400 m (`Thresholds.effort_cover_s`), so neither swim holds the
other or a rest. A stretch reaches 400 m within a millimetre of it, since a 400 m lap's per-second speeds sum a fraction
of a millimetre either side of 400 m, and a 200 m inside a 400 m lap would otherwise be timed as the test's 200 m.
Marking the session is the athlete's statement that both swims were all-out, so no part of it is judged by heart rate,
and the pair is held to the rules every CSS passes (`Thresholds.css_pair`, below): a 200 m no faster per metre than the
400 m, or a CSS past the 400 m world record's speed, is refused with `test_implausible`. A session whose stream holds no
such pair is refused with `test_distance_not_covered`, which says the stream exists and covers no 400 m and separate 200
m (a yards pool's 400 yd is 365.76 m), apart from `test_needs_distance` for a session with no distance stream.

**The derived swim threshold is that formula's approximation from training,** and it replaces 0.95 × the best 20-minute
speed for every swim type. A pool swimmer trains in sets with rests at the wall and swims no 20 minutes between them, so
the 20-minute derivation found no threshold for a swimmer who trains only in sets, and it approximates a 60-minute pace,
a different quantity from the CSS a test sets. The derivation reads the fastest 400 m effort and the fastest 200 m
effort in the sport type's swims over the same 60 days and the same cold-start window as every other derivation, and
applies the same formula (`Thresholds.css_window`, `Thresholds.css_window_sql`). Both swims of the published method are
maximal: the line runs through all-out efforts, Wakayoshi's swimmers swam each distance all-out, and CSS protocols swim
the 400 m and the 200 m all-out with a rest between them, usually in one session. Training efforts stand in for them
only when each is hard on its own (below), and a hard effort is not an all-out one: a 400 m short of all-out lowers the
derived CSS and a 200 m short of it raises it, so the approximation can read on either side of the swimmer's CSS. It is
labelled `derived` wherever the threshold's source is shown (`pace-curve`'s `threshold_source`, the window's card), and
a test above it sets the threshold for 90 days, as before. Analyze and today's estimate
(`Db.derive_family_threshold_speed!`, which prices the plan and answers `pace-curve`) both read one population, the
sport type, so an `OpenWaterSwim` derives from its own efforts or reports none. Strava records every swim as `Swim`,
pool or open water, so on Strava data a pool swim's and an open-water swim's efforts share one population.

A swim whose heart rate shows a hard effort stores its fastest 400 m effort and its fastest 200 m effort
(`activity_metrics.best_400m_s`, `best_200m_s`, schema v72, a step any database below 72 runs and that adds each column
only where it is missing), read from the series its pace bests read: its laps when they mark a rest, else its stream, by
ADR 0003's update of 2026-12-11, whose `rests_from` flags a stream's rests as the approximation. A swim read from its
laps times its efforts over whole laps (`Thresholds.lap_effort_s`): a lap's distance and elapsed time are what the
device recorded of it and how fast each of its lengths went is not, so a lap's average belongs to the lap as a whole and
is never spread over its seconds. A device's interval is every length between two rests, so a warm-up swum straight into
a hard set reaches Strava as one lap, and its average spread over its seconds would read a 400 m or a 200 m inside it
that was never swum. An effort from laps is a run of consecutive interval laps with no rest between them whose distances
add to 400 m or 200 m to the centimetre, timed by their elapsed seconds; a lap that holds more than its effort measures
none. This is the measurement itself, not an approximation (ADR 0026): it reads only what the laps recorded. The
derivation reads that one source for every swim. A 200 m effort is a stretch between breaks that covers 200 m and ends
before 400 m, so it is never a part of a 400 m or of any longer swim. The hard swim is ADR 0024's rule, the one every
other sport's derived threshold stands on: at least 300 s of the swim above its Z3 ceiling (`Thresholds.swim_hard`), its
heart rate held across a length's interval since a pool stream records it once a length. A steady 1,500 m's best 400 m
and a separate best 200 m from the same or another steady swim come out at one easy pace, and without the gate that pace
would stand for critical speed; with it, a steady swim stores no effort. Within a hard swim each effort is judged on its
own, since a 200 m lasts too little for ADR 0024's 300 s: it counts only when it ends with heart rate above the Z3
ceiling, the last valid sample at or before its final second and no more than a length's interval before it
(`Thresholds.swim_effort_ends`). Heart rate rises through a hard swim and falls through an easy one, so an effort swum
hard ends above the ceiling, and a 400 m warm-up at CSS + 12 before 4 × 200 at CSS − 3 ends below it; paired with those
200s it would put CSS at 0.847 m/s for a swimmer whose CSS is 1.10, slower than the warm-up itself, and every swim would
score above threshold. A swim with no heart rate is unjudged and stores none either: for a swimmer without a strap only
a marked `css` test, which ADR 0024 leaves unjudged, sets the threshold, and otherwise the threshold is absent with its
reason (below).

A swim's speed series has its recording faults taken out before anything reads it (`Thresholds.swim_clean_1s`), by
physical limits alone, as heart rate outside 35 to 220 bpm is. The fastest swimming on record is the men's 50 m
freestyle world record, 20.88 s by Cameron McEvoy in 2026 (World Aquatics records, as
[listed](https://en.wikipedia.org/wiki/List_of_world_records_in_swimming)), 2.39 m/s with its dive. A second faster than
2.5 m/s is dropped, and so is a second faster than 2.39 m/s inside any 21 seconds whose mean is faster than 2.39 m/s,
which no swimmer has held: what an open-water watch writes when its GPS fix lands after the arm was under water, in one
second or spread over a few. Nothing slower is dropped, so a sprint length out of easy swimming and the repeats of a set
with rests at the wall keep every second and their load, however slow the seconds around them.

**A window derives CSS only from hard intervals.** It needs two swims holding a 400 m effort, the two-session rule of
every derivation, and a 200 m effort, and the pair passes the rules a test's pair passes (`Thresholds.css_pair`): the
200 m faster per metre than the 400 m by at least a second over the 400 m, t400 − 2 × t200 ≥ 1 s
(`Thresholds.css_pace_gap_s`). On the line, t400 − 2 × t200 is D′ / CS, the seconds critical speed takes to cover the
distance swum above it, which maximal swims at two distances always have; efforts swum at one pace give that pace back
as if it were CSS, whether the pace was easy or hard, and a lap's elapsed time is whole seconds, so two efforts within a
second of one pace are that clock's rounding of one pace. No published ratio between maximal 200 m and 400 m speeds is
applied: no source for one, nor for swimmers' D′ in metres, could be read, and the line's D′ varies by swimmer; the
separate-efforts rule, this gate and the heart-rate judgement of each swim and each effort (above) stand in for one. A
derived CSS is always slower than its 400 m effort's own speed, since the 400 m is CS plus D′ over its time, so that
speed bounds nothing. And no CSS faster than the men's 400 m freestyle world record's speed is derived or tested, 400 m
in 3:39.96 (Lukas Märtens, 2025; the records above), 1.82 m/s: an all-out 400 m is faster than its swimmer's critical
speed, so a CSS past it was read from a recording fault (`Thresholds.css_max_speed`). Such a window yields 0, the
absence readers discriminate on, and its swims fall to heart rate, session-RPE or relative effort, else are unscored. A
swimmer whose sets are all swum at one pace, CSS included, who swims only continuously, or whose swims carry no heart
rate showing a hard effort, therefore has no derived threshold; a `css` test sets one. A swim left with no load for want
of it says so, as a ride without power does: `activity` reports `unscored_reason_code: no_css`, `doctor` counts such
swims (`swims_without_css`) and names what sets a threshold pace, and the window's swimming page with no threshold says
its swims go unscored and what sets one, all in one text (`Sports.css_how`), with `Thresholds.unscored_reason_sql` the
one definition the engine reads.

Not done here: efforts are in metres, so a yards pool's 400 yd (365.76 m) holds no 400 m and a yards swimmer derives
from what the metre efforts hold, if any; an open-water swim whose watch loses its fix for longer than a turn has its
stretches ended there, so it rarely holds a 400 m; pool and open-water swims recorded as Strava's one `Swim` type share
one population, though the data could tell them apart by a pool length or a GPS track; pools of different lengths share
one population (ADR 0003's caveat); a marked test in force is still read for the sport family.

Measured before and after on every fake athlete, each built once by this change's generator through the mock and then
scored by the engine before this change and after it, comparing every metrics column, segment and daily-load row. The
`swimmer` shape's sets hold a 400 m warm-up at CSS + 12, 4 × 200 at CSS − 3 and 2 × 400 at CSS − 1, its repeats faster
than CSS ending above the Z3 ceiling (`tools/fake-athletes.sh` says which paces are Swim Smooth's and which are
assumed). Before, all 90 of its swims were scored against 1.045 m/s, 0.95 × the monthly 1,500 at CSS, 5% below the 1.10
m/s it is built at; after, against 1.087 to 1.105 m/s: 1.105 where a test's all-out 400 and 200 are in the window, 1.087
from the sets' efforts alone. Its 78 pool swims' load moved from 6,024.0 to 5,196.4, 2.0% above TrainingPeaks' formula
at the threshold in force. Its 12 open-water swims' load moved from 2,176.1, 2.6 times the formula, to 691.0, 3.4% below
it: the GPS jumps are dropped with the distance they carried. Its fitness today moved from 38.3 to 30.1; every swim
keeps the pace rung and every segment. The `rich` shape's 52 swims are continuous 1 Hz streams with no laps, their pace
drifting as a distance swim's does, half with easy heart rate and half with none: none shows a hard effort, so none
stores an effort and no CSS derives, and every row is kept, its swims with heart rate scored on it and the rest unscored
and now reported as `no_css`. `hr-only`'s 60 swims have no distance and keep every column, and `new`, `nopower`,
`phone-runner`, `strength-only`, `rower`, `flat`, `gaps`, `single-sport` and `beginner`, which hold no swim, keep every
metrics, segment and daily-load row. A real history with no swim keeps every row.

`tools/fake-athletes.sh` holds the swimmer to it (`css_check`): every swim scored against a CSS no more than 3% below
and 1% above the speed the shape is built at, a 200 m effort stored on every set with heart rate in a metres pool, and
none on a steady swim or a swim without heart rate; and the `rich` shape's continuous swims to storing no effort and to
being reported unscored by `doctor` and `activity`. `metrics_rev` 53 rescores history.

## Update, 2026-12-20: a pair two all-out swims could not give is refused, and one swim's own pair comes first (#961)

The derived CSS stands in for two all-out swims, and on the line through them the ratio of their speeds is fixed by D′
alone: v400 / v200 = 2 × t200 / t400 = 2 × (200 − D′) / (400 − D′). Scott, Burden and Dekerle 2023 (J Hum Kinet
90:239–251, [doi.org/10.5114/jhk/170882](https://doi.org/10.5114/jhk/170882)) timed three all-out 200 m and three
all-out 400 m in each of 32 national-level swimmers in their own stroke. In the ten front crawl swimmers D′ averaged
23.6 ± 4.6, 17.9 ± 8.8 and 18.9 ± 6.8 m over the three pairs, a speed ratio of 0.93 to 0.95, and one swimmer's D′ moved
by 8.5 m (typical error, a CV of 42%) from one pair to the next, while the 200 m and 400 m times themselves varied by
under 2%. The largest mean plus two standard deviations, 35.4 m, rounded to 36 m, is a ratio of 0.90
(`Thresholds.css_min_ratio`). This replaces the statement above that no published ratio could be read.

**A window's pair below 0.90 is refused** (`Thresholds.css_all_out`, in `Thresholds.css_derived_pair` and its SQL twin
`Thresholds.css_derived_pair_sql`): its 400 m is too slow beside its 200 m for two all-out swims. The warm-up pair
above, a 400 m at CSS + 12 beside 200 m repeats at CSS − 3, is a ratio of 0.854, and a 400 m at CSS + 8 beside the same
repeats 0.889; each would derive a CSS low enough to score every swim above threshold, the failure ADR 0024 guards
against. A pair between 0.90 and the all-out average stays admitted, such as a 400 m pull at CSS + 6 beside the same
repeats (0.907, a CSS of 0.944 m/s for a 1.10 m/s swimmer): one swimmer's all-out pairs vary that far from pair to pair,
so the published variation cannot tell such a pair from an all-out one. A real all-out pair with typical variation
derives: a front crawl swimmer of CSS 1.10 m/s and D′ 20 m whose 400 m is one typical error slow (1.25%) and whose 200 m
one typical error fast (1.85%), the directions that lower the ratio, holds 0.918 and derives 1.057 m/s. The floor is the
front crawl figure. Strava records every stroke as one swim, and the same study's butterfly swimmers averaged a D′ of 30
to 32 m (a ratio near 0.914), so a butterfly set can sit near the floor; a marked `css` test, the athlete's statement
that both swims were all-out, is held to `Thresholds.css_pair` alone and never to the floor.

**One swim's own pair comes first** (`Thresholds.css_window_pair`). A CSS protocol swims both distances in one session
with a rest between them, so both are swum on one day's form, where the window's fastest 400 m and fastest 200 m may lie
up to 60 days apart. Among the window's swims whose own 400 m and 200 m pass every rule, the one giving the fastest CSS
is read, and that CSS is never faster than the swim's own 400 m, since the pace gap makes t400 − t200 at least half of
t400. Only with no such swim does the window read its fastest 400 m and fastest 200 m, which the rules then pass or
refuse. The two-swim rule is unchanged: a window still needs two swims holding a 400 m effort.

**The refusal names the pair and its reason** wherever CSS status is shown: `doctor`'s and `summary`'s swimming row
carries `reason_code: not_all_out` and the sentence "the fastest 400 m (6:36) is too slow beside the fastest 200 m
(2:56) for two all-out swims: its speed is 0.88 of the 200 m's, under the 0.90 all-out pairs reach", the ratio rounded
down so it never reads as the floor; `pace-curve` and the window's swimming page show the same sentence. A set row names
the pair it was read from (`pair_400_s`, `pair_200_s`, `pair_same_session`), and `doctor` says "from your 400 m (6:00)
and 200 m (2:56) in one swim within 60 days" for a swim's own pair.

Measured before and after on every fake athlete, each built once through the mock and scored by the engine before this
change and after it, comparing every metrics column but the revision and every daily-load row. No row moved on any
shape. The `swimmer` shape's pairs hold a ratio of 0.95 to 0.98, above the floor, and the swim it reads its pool CSS
from holds both its fastest 400 m and its fastest 200 m, so its 78 pool swims keep 1.081 and 1.105 m/s and its 12
open-water swims stay without a CSS; its doctor row now says the pair is one swim's own. `easy-swimmer`'s and `rich`'s
swims hold no hard 400 m and keep their reasons (`no_hard_400`, `too_sparse`). A real history of 833 sessions with no
swim keeps every row. `metrics_rev` 63 rescores history.

## Update, 2026-12-23: a rower tests with `ftp20`, and there is no 2,000 m or 6,000 m kind (#880)

Rowers benchmark on an all-out 2,000 m and 6,000 m on the erg, and a test kind for each would need a stated factor from
the test's average power to the threshold. The published numbers give no single factor. They differ first by what the
threshold is taken to be. In rowing, maximal lactate steady state (MLSS) sits far below critical power (CP), where in
cycling and running the two lie about 10% apart. Possamai et al. 2022 (Eur J Sport Sci,
[doi.org/10.1080/17461391.2021.1874541](https://doi.org/10.1080/17461391.2021.1874541), abstract only) measured 14
regional and national male rowers on a rowing ergometer: MLSS 187 ± 25 W against a CP of 257 ± 38 W fitted from all-out
500, 1,000, 2,000 and 6,000 m trials, a mean difference of 37%. Trevisol et al. 2026 (Physiol Rep,
[doi.org/10.14814/phy2.70872](https://doi.org/10.14814/phy2.70872)) put MLSS in trained male rowers at 185 ± 24 W, about
61% of the peak power of an incremental test, against about 75% in cycling and running, and about 30% below CP. CP
itself then depends on the trials it is fitted from:

Each quantity below gives its multiple of the 2,000 m mean power, its source and population, and how the figure was
read.

- **CP from all-out 400 to 1,000 m trials**: 0.93 × 2,000 m mean power. Source and population: Shirai, Hiura and
  Nabekura 2015, BMC Sports Sci Med Rehabil 7(Suppl 1):P1,
  [doi.org/10.1186/2052-1847-7-S1-P1](https://doi.org/10.1186/2052-1847-7-S1-P1): 9 male collegiate rowers, CP 302.7 ±
  35.2 W, 2,000 m 326.9 ± 29.3 W. How the figure was read: a conference abstract; the ratio of the two means is our
  arithmetic.
- **CP from a 3-minute all-out row**: 0.91 × 2,000 m mean power. Source and population: Holmes et al. 2020, Sports
  8:136, [doi.org/10.3390/sports8100136](https://doi.org/10.3390/sports8100136): 31 female collegiate rowers on a
  Concept2, CP 231.6 W, 2,000 m in 444.96 s, 6,000 m in 1,432.73 s. How the figure was read: the 2,000 m and 6,000 m
  powers (254 W and 206 W) are our arithmetic from the mean times through Concept2's watts = 2.80 / pace³; the paper's
  2,000 m split of 115.16 s does not match its own mean time, which is 111.24 s a 500 m. This CP sits above the group's
  6,000 m power, so the 3-minute test reads high here.
- **CP from a 2,000 m and a 6,000 m**: about 0.72 × 2,000 m mean power, and 0.89 × 6,000 m power. Source and population:
  Holmes et al. 2020, the same group means. How the figure was read: our arithmetic: the two-trial work-time line
  through the group's mean 2,000 m and 6,000 m, not a figure the paper reports.
- **MLSS**: about 0.6 × 2,000 m mean power. Source and population: Possamai et al. 2022, Trevisol et al. 2026. How the
  figure was read: inferred: both report MLSS against incremental peak power, neither against 2,000 m power.
- **CP from 500 m and a 5,000 or 6,000 m**: its multiple of 2,000 m mean power is not read. Source and population: Dwyer
  et al. 2025, Int J Sports Physiol Perform, [doi.org/10.1123/ijspp.2024-0416](https://doi.org/10.1123/ijspp.2024-0416):
  38 national and international rowers, CP 311 ± 67 W. How the figure was read: abstract only, which gives no 2,000 m
  power.

The candidates run from about 0.6 to 0.93 of 2,000 m power, and against 6,000 m power the same figures run from about
0.74 (MLSS, inferred) to 1.13 (the 3-minute CP), our arithmetic through Holmes et al.'s 6,000 m power being 0.81 of
their 2,000 m power. Rowers' rule of thumb, about 5 s a 500 m slower for each doubling of distance, puts one-hour power
near 0.72 of 2,000 m power, but it is a forum rule, not a published one. A single factor chosen from that range would be
a default rather than the best approximation ADR 0026 asks for, so neither kind exists.

**A rower sets a threshold with `ftp20`,** which reads any family's power stream: an all-out 20 minutes on the erg, or a
6,000 m that lasts at least 20 minutes, whose best 20 minutes × 0.95 sets the rowing FTP by the rules above. The 0.95 is
the cycling factor, the one the derived rowing FTP already uses, and no rowing study behind it was found; the coach says
so when suggesting the test. A row with no 20 unbroken minutes of measured power, a 6,000 m under 20 minutes among them,
is refused with `test_needs_power`. A test rowed on the water sets the threshold of the rows on the water, the power
population ADR 0003 keeps apart from the erg's. A 2,000 m sets no threshold by itself; its bests still count in the
power curve.

**The alternative considered** is CP from two all-out distances, a 2,000 m and a 6,000 m (or a 500 m and a 6,000 m, as
Dwyer et al. fitted), through the linear work-time model, as `css` reads two swims and `cp3-12` two durations. It needs
no factor. Fitted from trials as long as those, it reads low, near the 0.72 of 2,000 m power above, and it would carry
that statement with it. It is left for after 1.0.0.

No engine behaviour changed and no metrics row moved, so `metrics_rev` stays where it was. The e2e check headed "an
ftp20 test on a 6,000 m erg row of over 20 minutes sets a power threshold of 95% of its best 20 minutes", with the
checks after it, holds the rowing path: the row is scored against the test, the rowing power curve carries it, and a
6,000 m of under 20 minutes is refused. `doctor`'s rowing row and the window's rowing power page, which read one
sentence (`Health.next`), point a rower without an FTP at `stride mark <id> ftp20`.

## Update, 2026-12-23: a swim best read from a longer lap says how long it covers (#973)

A swim read from its laps reads every second of an interval lap at that lap's average (ADR 0003's update of 2026-12-11),
and its 5-, 10- and 20-minute speed bests are the fastest windows over those seconds. A lap records only its distance
and elapsed time, as the update of 2026-12-11 above says of its efforts, so a window inside a longer lap reads the lap's
average, which the whole lap covers; how fast the minutes inside it went is not recorded. A warm-up swum straight into a
1,500 m reaches Strava as one lap, and its 20-minute best is that lap's average over all of it. Such a best keeps its
value and carries the time it rests on, as a best read between a sparse recording's samples carries its span (ADR 0024's
update of 2026-12-12): the elapsed seconds of every interval lap holding one of its seconds (`Laps.covered_s`), stored
in `best_300s_span_s`, `best_600s_span_s` and `best_20min_span_s`, so a best of whole laps covers its own seconds and no
more. `pace-curve` names each best covering more than its rung, with the time it covers, in its sentence
(`bests_span_note`, "Read from a swim's laps, which record only their average: the 20-minute best over 29:35 of moving
time."), which its screen and the window's curve show, and `activity`'s pace-bests line gives each best's span. A pool
stream's lengths are not read for this: the laps decide a swim's bests, as they decide its efforts.

A critical speed fit reads each best at its rung's seconds, as it reads a sparse recording's, and a best inside a longer
lap the same way. That best is the lap's average, usually slower than what the swimmer held for the rung itself, so read
at its rung it pulls critical speed down, and the 10- and 20-minute bests of one lap are one speed, which flattens the
curve and leaves D′ small. A swim's rungs enter the fit only beside a hard heart rate over its best 20 minutes, which no
fake athlete's lap-read swims carry, so no swim fit reads such a best today; the choice stands until one does.

## Update, 2026-12-23: a run test reads Riegel's hour, the relation a told run reads (#1119)

[ADR 0032](0032-a-told-effort-sets-a-threshold-until-a-measured-one-replaces-it.md) amends point 2. The `5k` and `3k`
kinds no longer set 94% and 90% of the trial speed: they set the speed Riegel's endurance equation carries the trial to
for an hour (`Thresholds.run_hour_speed`), the relation an athlete's told run reads, so a told 5 km and a marked one of
the same time give one threshold. The factor now depends on the trial's time, 0.9397 for a 20-minute 5 km and 0.9615 for
a 30-minute one. A stored test keeps the value it was marked with (point 1). Point 3 is unchanged, and a self-reported
threshold is not a test: it fills only a population with neither a test nor a derivation, and the first of them replaces
it.

## Update, 2026-12-30: whether a test is due is the engine's answer, over 90 days

Whether a new test is due for a threshold had two answers. The window's power page decided it from the curve's critical
power or speed fit over the 30, 60 or 90 days on screen, and doctor, which the health and settings pages read, never
computed that fit, so the same threshold read "test due" on one page and as set and sound on another.

**One rule, one source.** A set threshold is due a new test when no marked test of its population is in force and the
evidence of its population over the last 90 days does not set it. For an FTP or a threshold pace that evidence is the
critical power or speed fit core Fit accepts (ADR 0013), and the fit refuses when fewer than two of the 5-, 10- and
20-minute rungs hold a best, when fewer than two of them were hard by the heart rate over their own windows, or when the
hard ones fall on no curve an athlete holds (`fit_status`, ADR 0004); the reason names the rungs heart rate judged not
hard apart from those with too little heart rate to judge, and a fit's own refusal names only the rungs it read.
Critical swim speed stands on a hard 400 m and a hard 200 m, not on 5- to 20-minute bests, so its evidence is the 400 m
and 200 m efforts of the 90 days, held to the rule a derived one is (`Thresholds.css_window`): too few of them, a pair
too even to be two all-out swims, a 400 m too slow beside its 200 m, or a pair giving a speed no swimmer holds. A
threshold derived from bests heart rate judged none of (`unjudged`, ADR 0024's update) is due one too, since nothing
confirms it. A told threshold stands until a measured one replaces it (ADR 0032), a marked test in force is the evidence
the rule asks for, and an absent threshold has its own reason, so none of them is due one. `Health.test_due` states the
rule and `ReportHealth.test_due!` reads its evidence. doctor's and summary's `thresholds` rows carry `test_due`,
`test_due_code` and `test_due_reason`, and a due row's `next` says what sets a new one; `power-curve` and `pace-curve`
carry the same four fields for the named sport. The window reads them on the power, health and settings pages and
decides none.

**The days are fixed, not the reader's.** The 90 days are a curve's default window (ADR 0004, point 2) and the days a
marked test stays in force (point 3 above), so the rule asks the fit the same question over the span a test would answer
it for. A window the reader chooses cannot decide it: the same threshold would be due at 30 days and not at 90. The
power page's 30- and 60-day curves still draw their own fit; only its test-due line reads the engine's 90 days. This is
a labelled rule, not a published threshold (ADR 0026): it says when the evidence a test supplies is missing, and claims
nothing about fitness.

**What changes.** No stored number moves: scoring, thresholds and every load stay as they were, and `metrics_rev` does
not move. The test-due answer is read on each fake athlete's doctor payload in CI's `viz-shapes` artifacts; the pull
request that makes this change lists, per athlete, the thresholds that now read "test due" on health and settings.
Before it, every derived threshold read as set and sound there.
