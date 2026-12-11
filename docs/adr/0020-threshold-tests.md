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
- The 90-day span is a constant, `Metrics.test_in_force_days`, spliced into analyze's
  SQL, so changing it rescores every affected activity on the next analyze.

## Not doing

- Fitting CP or CS through a test's own efforts. The window draws the test's threshold
  instead of an unusable fit; refitting is a separate change.
- Pace tests on walk or row families. `5k` and `3k` are running protocols, and `css` a
  swimming one; a protocol for another family needs its own kind.

## Update, 2026-12-11: a swim's threshold is critical swim speed, tested or derived from intervals (#886)

Critical swim speed (CSS) is the slope of the distance-time line through maximal swims, d = CS × t + D′, and in competitive swimmers it tracked their 400 m speed and the speed at 4 mmol/l of lactate (Wakayoshi et al. 1992, [doi.org/10.1007/BF00717953](https://doi.org/10.1007/BF00717953)). Computed from an all-out 400 m and 200 m alone, CSS = (400 − 200) / (t400 − t200), and swimming at it held blood lactate steady (Wakayoshi et al. 1993, [doi.org/10.1007/BF00863406](https://doi.org/10.1007/BF00863406)). TrainingPeaks scores swims against the same quantity, CV = 200 / (T400 − T200) ([TrainingPeaks](https://www.trainingpeaks.com/learn/articles/calculating-swimming-tss-score/)), and Swim Smooth defines CSS as "the pace you can sustain over 1500m at max effort", calculated "using a 400m and 200m time trial" ([Swim Smooth](https://blog.swimsmooth.com/p/understanding-training-zones)).

**The published method is the `css` test.** The athlete marks a session holding an all-out 400 m and an all-out 200 m, and `Metrics.css_speed` stores (400 − 200) / (t400 − t200) as the sport type's threshold speed, by the rules above. Each time is the fastest the session covered the distance in over the series analyze reads it by (`Analyze.pace_input`): its laps when they mark a rest, else its stream, never across a hole longer than the series' own break (`Metrics.series_cover_s`), so a rest at the wall is inside neither swim.

**The derived swim threshold is that formula's approximation from training,** and it replaces 0.95 × the best 20-minute speed for every swim type. A pool swimmer trains in sets with rests at the wall and swims no 20 minutes between them, so the 20-minute derivation found no threshold for a swimmer who trains only in sets, and the 20-minute derivation approximates a 60-minute pace, a different quantity from the CSS a test sets. The derivation reads the fastest 400 m and the fastest 200 m covered between rests in the sport type's swims over the same 60 days and the same cold-start window as every other derivation, and applies the same formula (`Metrics.css_window`, `Metrics.css_window_sql`). Training efforts are rarely all-out, so the times are slower than a test's and the derived CSS reads at or below the swimmer's CSS; it is labelled `derived` wherever the threshold's source is shown (`pace-curve`'s `threshold_source`, the window's card), and a test above it sets the threshold for 90 days, as before.

Every swim stores its covers (`activity_metrics.best_400m_s`, `best_200m_s`, schema v68), read from the series its pace bests read: its laps when they mark a rest, else its stream, by ADR 0003's update of 2026-12-11, whose `rests_from` flags a stream's rests as the approximation. The derivation reads that one source for every swim, so a swim without laps is read by the rule its bests already follow, and a stretch ends wherever its bests' stretches do.

**A window derives CSS only from hard intervals.** It needs two swims holding a 400 m, the two-session rule of every derivation, and a fastest 200 m faster per metre than its fastest 400 m, by at least a second over the 400 m: t400 − 2 × t200 ≥ 1 s (`Metrics.css_pace_gap_s`). On the line, t400 − 2 × t200 is D′ / CS, the seconds critical speed takes to cover the distance swum above it, which maximal swims at two distances always have. Covers swum at one steady pace put both points on one line through the origin and give that pace back as if it were CSS, whether the pace was easy or hard; a lap's elapsed time is whole seconds, so two covers within a second of one pace are that clock's rounding of one pace. Such a window is refused (ADR 0024, update of the same date) and the swims fall to heart rate, session-RPE or relative effort. A swimmer whose sets are all swum at one pace, CSS included, therefore has no derived threshold; a `css` test sets one. A swim left with no load for want of it says so, as a ride without power does: `activity` reports `unscored_reason: no_css`, `doctor` counts such swims (`swims_without_css`) and names what sets a threshold pace, and the window's swimming page with no threshold says its swims go unscored and what sets one (`Metrics.unscored_reason_sql` is the one definition the engine reads).

Not done here: covers are in metres, so a yards pool's 400 yd (365.76 m) holds no 400 m between rests and a yards swimmer derives from what the metre covers hold, if any; an open-water swim whose watch loses its fix for longer than a turn has its stretches ended there, so it rarely holds a 400 m; pools of different lengths share one population (ADR 0003's caveat).

Measured before and after on every fake athlete, each built once by this change's generator through the mock and then scored by the engine before this change and after it, comparing every metrics column, segment and daily-load row. The `swimmer` shape's sets now hold 4 × 200 at CSS − 3 and 2 × 400 at CSS − 1 (`tools/fake-athletes.sh` says which paces are Swim Smooth's and which are assumed). Before, all 90 of its swims were scored against 1.045 m/s, 0.95 × the monthly 1,500 at CSS, 5% below the 1.10 m/s it is built at; after, against 1.071 to 1.105 m/s: 1.105 where a test's all-out 400 and 200 are in the window, 1.087 from the sets' fastest 400 and 200 alone, and 1.071 where the fastest 200 m lies inside an all-out 400 yd of a yards test. Its 78 pool swims' load moved from 6,024.0 to 5,341.4, 2.0% above TrainingPeaks' formula at the threshold in force both before and after (5,905.9 and 5,236.9), the 12 open-water swims' from 2,176.1 to 1,893.2, and its fitness today from 38.3 to 33.4 (at most 7.5 on any day); every swim keeps the pace rung and every segment. The `rich` shape's 52 swims are continuous 1 Hz streams with no laps, heart rate, rating or relative effort, each a steady swim around one block at one pace: they were scored against 0.95 × their 20-minute bests (1.235 to 1.320 m/s), and now each stores a 400 m and a 200 m at one pace (t400 − 2 × t200 between −0.03 and 0.12 s), no hard pair, so no CSS derives and `threshold_pace_used` is 0; a swim has a pace rung, so the median fill does not apply, and with nothing else to read they are unscored (3,443.9 became 0), moving its fitness today from 30.9 to 27.3 (at most 4.1 on any day). `hr-only`'s 60 swims have no distance and keep every column, and `new`, `nopower`, `phone-runner`, `strength-only`, `rower`, `flat`, `gaps` and `single-sport`, which hold no swim, keep every metrics, segment and daily-load row. A real history of 827 sessions with no swim keeps every row.

`tools/fake-athletes.sh` holds the swimmer to it (`css_check`): every swim scored against a CSS no more than 3% below and 1% above the speed the shape is built at, and a 200 m stored on every swim in a metres pool. `metrics_rev` 52 rescores history.
