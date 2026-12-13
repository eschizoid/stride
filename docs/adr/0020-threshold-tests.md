# 0020. threshold tests anchor a family's threshold

Accepted 2026-11-11 (#639). Amends ADR 0005 (thresholds in force when an activity happened) and ADR 0002 (derived FTP).

## Context

Every threshold the engine scores by is derived from a rolling window: a sport family's
best 20-minute power × 0.95 over 60 days, and a sport type's best 20-minute speed
× 0.95 over the same span. The derivation only sees whatever efforts happened. An
athlete whose training is steady class work never produces a maximal 20 minutes, so the
estimate sits below their real threshold, and the window's critical-power fit has no
maximal points to fit through. A deliberate test is the best evidence an athlete can
produce, and nothing in the engine could tell it apart from any other session.

## Decision

1. **A test is a judgment-tier row.** `stride test <activity_id> <kind>` stores the
   session, the kind and the threshold it yields in `threshold_tests`. The value is
   computed once, when the test is marked, from the session's stored streams with the
   filters analyze scores by, so a later stream re-pull cannot move a number the athlete
   accepted. `stride test remove` deletes the row.

2. **Kinds per signal, for every sport.** `ftp20`, `ramp` and `cp3-12` read a measured
   power stream and set a power threshold for the session's sport family, whatever the
   family. `css` is a swim protocol and `5k` / `3k` run protocols; they read the
   distance stream and set a threshold speed for the session's sport type, the same
   population the derived threshold pace uses. `tt30` reads the heart-rate stream and
   yields a lactate-threshold heart rate. A kind on a sport its protocol does not
   belong to, or on a session missing the stream it reads, is refused by name.

3. **Higher of the two, for 90 days.** For an activity on or after a test's date and
   inside 90 days of it, the threshold in force is the higher of the derivation and the
   newest test of the activity's population. A later test replaces an earlier one, even
   when it is lower. A higher derivation still wins, since it is newer evidence of
   fitness. Past 90 days the derivation alone returns, so an old test cannot hold a
   detrained athlete's threshold up. analyze applies this through the same SQL in its
   SELECT and its recompute WHERE, so marking or removing a test rescores exactly the
   sessions it moves.

4. **Heart rate changes zones only on request.** A `tt30` threshold changes no scoring
   by itself. `--apply-zones` writes the per-sport zone ceilings for every sport type in
   the session's family from Friel's percentages of LTHR (85, 89, 94, 99), and the zone
   signature analyze already compares rescores the family.

5. **The surfaces say which number they show.** `summary.ftp` and `zones` carry
   `source` (`test` or `derived`) and the test's kind and date; `power-curve` and
   `pace-curve` carry the test in force for the named sport's family. The window's
   power and pace curves draw a test's threshold when the window's own fit is not
   usable, and the career spine marks the months tests set.

## Consequences

- The tested threshold scores every session of its population for 90 days, so a test
  done badly holds a low threshold that long, unless a higher derivation overrides it
  or the athlete removes the test.
- A test row whose activity is later deleted from Strava drops out with it: every read
  joins `activities`.
- The 90-day span is a constant, `Thresholds.test_in_force_days`, spliced into analyze's
  SQL, so changing it rescores every affected activity on the next analyze.

## Not doing

- Fitting CP or CS through a test's own efforts. The window draws the test's threshold
  instead of an unusable fit; refitting is a separate change.
- Pace tests on walk or row families. `5k` and `3k` are running protocols, and `css` a
  swimming one; a protocol for another family needs its own kind.

## Update, 2026-12-11: a swim's threshold is critical swim speed, tested or derived from intervals (#886)

Critical swim speed (CSS) is the slope of the distance-time line through maximal swims, d = CS × t + D′, and in competitive swimmers it tracked their 400 m speed and the speed at 4 mmol/l of lactate (Wakayoshi et al. 1992, [doi.org/10.1007/BF00717953](https://doi.org/10.1007/BF00717953)). Computed from an all-out 400 m and 200 m alone, CSS = (400 − 200) / (t400 − t200), and swimming at it held blood lactate steady (Wakayoshi et al. 1993, [doi.org/10.1007/BF00863406](https://doi.org/10.1007/BF00863406)). TrainingPeaks scores swims against the same quantity, CV = 200 / (T400 − T200) ([TrainingPeaks](https://www.trainingpeaks.com/learn/articles/calculating-swimming-tss-score/)), and Swim Smooth defines CSS as "the pace you can sustain over 1500m at max effort", calculated "using a 400m and 200m time trial" ([Swim Smooth](https://blog.swimsmooth.com/p/understanding-training-zones)).

**The published method is the `css` test.** The athlete marks a session holding an all-out 400 m and a separate all-out 200 m, and `Thresholds.css_speed` stores (400 − 200) / (t400 − t200) as the sport type's threshold speed, by the rules above. Each time is the session's fastest effort over that distance in the series analyze reads it by (`Analyze.pace_input`): its laps when they mark a rest, else its stream, never across a hole longer than the series' own break, and the 200 m from a stretch that ends before 400 m (`Thresholds.effort_cover_s`), so neither swim holds the other or a rest. A stretch reaches 400 m within a millimetre of it, since a 400 m lap's per-second speeds sum a fraction of a millimetre either side of 400 m, and a 200 m inside a 400 m lap would otherwise be timed as the test's 200 m. Marking the session is the athlete's statement that both swims were all-out, so no part of it is judged by heart rate, and the pair is held to the rules every CSS passes (`Thresholds.css_pair`, below): a 200 m no faster per metre than the 400 m, or a CSS past the 400 m world record's speed, is refused with `test_implausible`. A session whose stream holds no such pair is refused with `test_distance_not_covered`, which says the stream exists and covers no 400 m and separate 200 m (a yards pool's 400 yd is 365.76 m), apart from `test_needs_distance` for a session with no distance stream.

**The derived swim threshold is that formula's approximation from training,** and it replaces 0.95 × the best 20-minute speed for every swim type. A pool swimmer trains in sets with rests at the wall and swims no 20 minutes between them, so the 20-minute derivation found no threshold for a swimmer who trains only in sets, and it approximates a 60-minute pace, a different quantity from the CSS a test sets. The derivation reads the fastest 400 m effort and the fastest 200 m effort in the sport type's swims over the same 60 days and the same cold-start window as every other derivation, and applies the same formula (`Thresholds.css_window`, `Thresholds.css_window_sql`). Both swims of the published method are maximal: the line runs through all-out efforts, Wakayoshi's swimmers swam each distance all-out, and CSS protocols swim the 400 m and the 200 m all-out with a rest between them, usually in one session. Training efforts stand in for them only when each is hard on its own (below), and a hard effort is not an all-out one: a 400 m short of all-out lowers the derived CSS and a 200 m short of it raises it, so the approximation can read on either side of the swimmer's CSS. It is labelled `derived` wherever the threshold's source is shown (`pace-curve`'s `threshold_source`, the window's card), and a test above it sets the threshold for 90 days, as before. Analyze and today's estimate (`Db.derive_family_threshold_speed!`, which prices the plan and answers `pace-curve`) both read one population, the sport type, so an `OpenWaterSwim` derives from its own efforts or reports none. Strava records every swim as `Swim`, pool or open water, so on Strava data a pool swim's and an open-water swim's efforts share one population.

A swim whose heart rate shows a hard effort stores its fastest 400 m effort and its fastest 200 m effort (`activity_metrics.best_400m_s`, `best_200m_s`, schema v72, a step any database below 72 runs and that adds each column only where it is missing), read from the series its pace bests read: its laps when they mark a rest, else its stream, by ADR 0003's update of 2026-12-11, whose `rests_from` flags a stream's rests as the approximation. A swim read from its laps times its efforts over whole laps (`Thresholds.lap_effort_s`): a lap's distance and elapsed time are what the device recorded of it and how fast each of its lengths went is not, so a lap's average belongs to the lap as a whole and is never spread over its seconds. A device's interval is every length between two rests, so a warm-up swum straight into a hard set reaches Strava as one lap, and its average spread over its seconds would read a 400 m or a 200 m inside it that was never swum. An effort from laps is a run of consecutive interval laps with no rest between them whose distances add to 400 m or 200 m to the centimetre, timed by their elapsed seconds; a lap that holds more than its effort measures none. This is the measurement itself, not an approximation (ADR 0026): it reads only what the laps recorded. The derivation reads that one source for every swim. A 200 m effort is a stretch between breaks that covers 200 m and ends before 400 m, so it is never a part of a 400 m or of any longer swim. The hard swim is ADR 0024's rule, the one every other sport's derived threshold stands on: at least 300 s of the swim above its Z3 ceiling (`Thresholds.swim_hard`), its heart rate held across a length's interval since a pool stream records it once a length. A steady 1,500 m's best 400 m and a separate best 200 m from the same or another steady swim come out at one easy pace, and without the gate that pace would stand for critical speed; with it, a steady swim stores no effort. Within a hard swim each effort is judged on its own, since a 200 m lasts too little for ADR 0024's 300 s: it counts only when it ends with heart rate above the Z3 ceiling, the last valid sample at or before its final second and no more than a length's interval before it (`Thresholds.swim_effort_ends`). Heart rate rises through a hard swim and falls through an easy one, so an effort swum hard ends above the ceiling, and a 400 m warm-up at CSS + 12 before 4 × 200 at CSS − 3 ends below it; paired with those 200s it would put CSS at 0.847 m/s for a swimmer whose CSS is 1.10, slower than the warm-up itself, and every swim would score above threshold. A swim with no heart rate is unjudged and stores none either: for a swimmer without a strap only a marked `css` test, which ADR 0024 leaves unjudged, sets the threshold, and otherwise the threshold is absent with its reason (below).

A swim's speed series has its recording faults taken out before anything reads it (`Thresholds.swim_clean_1s`), by physical limits alone, as heart rate outside 35 to 220 bpm is. The fastest swimming on record is the men's 50 m freestyle world record, 20.88 s by Cameron McEvoy in 2026 (World Aquatics records, as [listed](https://en.wikipedia.org/wiki/List_of_world_records_in_swimming)), 2.39 m/s with its dive. A second faster than 2.5 m/s is dropped, and so is a second faster than 2.39 m/s inside any 21 seconds whose mean is faster than 2.39 m/s, which no swimmer has held: what an open-water watch writes when its GPS fix lands after the arm was under water, in one second or spread over a few. Nothing slower is dropped, so a sprint length out of easy swimming and the repeats of a set with rests at the wall keep every second and their load, however slow the seconds around them.

**A window derives CSS only from hard intervals.** It needs two swims holding a 400 m effort, the two-session rule of every derivation, and a 200 m effort, and the pair passes the rules a test's pair passes (`Thresholds.css_pair`): the 200 m faster per metre than the 400 m by at least a second over the 400 m, t400 − 2 × t200 ≥ 1 s (`Thresholds.css_pace_gap_s`). On the line, t400 − 2 × t200 is D′ / CS, the seconds critical speed takes to cover the distance swum above it, which maximal swims at two distances always have; efforts swum at one pace give that pace back as if it were CSS, whether the pace was easy or hard, and a lap's elapsed time is whole seconds, so two efforts within a second of one pace are that clock's rounding of one pace. No published ratio between maximal 200 m and 400 m speeds is applied: no source for one, nor for swimmers' D′ in metres, could be read, and the line's D′ varies by swimmer; the separate-efforts rule, this gate and the heart-rate judgement of each swim and each effort (above) stand in for one. A derived CSS is always slower than its 400 m effort's own speed, since the 400 m is CS plus D′ over its time, so that speed bounds nothing. And no CSS faster than the men's 400 m freestyle world record's speed is derived or tested, 400 m in 3:39.96 (Lukas Märtens, 2025; the records above), 1.82 m/s: an all-out 400 m is faster than its swimmer's critical speed, so a CSS past it was read from a recording fault (`Thresholds.css_max_speed`). Such a window yields 0, the absence readers discriminate on, and its swims fall to heart rate, session-RPE or relative effort, else are unscored. A swimmer whose sets are all swum at one pace, CSS included, who swims only continuously, or whose swims carry no heart rate showing a hard effort, therefore has no derived threshold; a `css` test sets one. A swim left with no load for want of it says so, as a ride without power does: `activity` reports `unscored_reason: no_css`, `doctor` counts such swims (`swims_without_css`) and names what sets a threshold pace, and the window's swimming page with no threshold says its swims go unscored and what sets one, all in one text (`Sports.css_how`), with `Thresholds.unscored_reason_sql` the one definition the engine reads.

Not done here: efforts are in metres, so a yards pool's 400 yd (365.76 m) holds no 400 m and a yards swimmer derives from what the metre efforts hold, if any; an open-water swim whose watch loses its fix for longer than a turn has its stretches ended there, so it rarely holds a 400 m; pool and open-water swims recorded as Strava's one `Swim` type share one population, though the data could tell them apart by a pool length or a GPS track; pools of different lengths share one population (ADR 0003's caveat); a marked test in force is still read for the sport family.

Measured before and after on every fake athlete, each built once by this change's generator through the mock and then scored by the engine before this change and after it, comparing every metrics column, segment and daily-load row. The `swimmer` shape's sets hold a 400 m warm-up at CSS + 12, 4 × 200 at CSS − 3 and 2 × 400 at CSS − 1, its repeats faster than CSS ending above the Z3 ceiling (`tools/fake-athletes.sh` says which paces are Swim Smooth's and which are assumed). Before, all 90 of its swims were scored against 1.045 m/s, 0.95 × the monthly 1,500 at CSS, 5% below the 1.10 m/s it is built at; after, against 1.087 to 1.105 m/s: 1.105 where a test's all-out 400 and 200 are in the window, 1.087 from the sets' efforts alone. Its 78 pool swims' load moved from 6,024.0 to 5,196.4, 2.0% above TrainingPeaks' formula at the threshold in force. Its 12 open-water swims' load moved from 2,176.1, 2.6 times the formula, to 691.0, 3.4% below it: the GPS jumps are dropped with the distance they carried. Its fitness today moved from 38.3 to 30.1; every swim keeps the pace rung and every segment. The `rich` shape's 52 swims are continuous 1 Hz streams with no laps, their pace drifting as a distance swim's does, half with easy heart rate and half with none: none shows a hard effort, so none stores an effort and no CSS derives, and every row is kept, its swims with heart rate scored on it and the rest unscored and now reported as `no_css`. `hr-only`'s 60 swims have no distance and keep every column, and `new`, `nopower`, `phone-runner`, `strength-only`, `rower`, `flat`, `gaps`, `single-sport` and `beginner`, which hold no swim, keep every metrics, segment and daily-load row. A real history with no swim keeps every row.

`tools/fake-athletes.sh` holds the swimmer to it (`css_check`): every swim scored against a CSS no more than 3% below and 1% above the speed the shape is built at, a 200 m effort stored on every set with heart rate in a metres pool, and none on a steady swim or a swim without heart rate; and the `rich` shape's continuous swims to storing no effort and to being reported unscored by `doctor` and `activity`. `metrics_rev` 53 rescores history.
