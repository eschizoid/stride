# 0024. a derived threshold stands on a hard effort

Accepted 2026-12-04 (#804). Amends ADR 0002 (derived FTP), ADR 0005 (the threshold in
force when an activity happened) and ADR 0020 (threshold tests): it narrows which
20-minute bests the derivation reads. The 0.95 factor, the 60-day window, its anchor,
the populations and the two-session rule are unchanged.

## Context

A derived threshold is the best 20-minute power of a sport family, or the best
20-minute grade-adjusted speed of a sport type, over the 60 days before an activity,
× 0.95. The formula assumes the best was a threshold effort. For an athlete who does a
sport only easily, the 20-minute best is their Z2 output, so the threshold lands just
above Z2. The easy/moderate/hard split (hard at 0.91 × threshold) then classes easy
sessions as hard, and every intensity factor, TSS, CTL, ATL and form figure built on
that threshold is overstated. More easy sessions cannot correct it, because each one
re-derives the same low threshold. Nothing in the derivation could tell a hard best
from an easy one, although the heart rate the session recorded over the same window
can.

## Decision

1. **Each 20-minute best is judged by the heart rate over its own window.** When
   analyze scores a session, it finds where the power best and the speed best sit
   and reads the session's valid HR, resampled to one sample per second, over those
   seconds, under the sport's own zones (per-sport `hr_z<n>_max_<sport>` keys, the
   global set where absent). `Metrics.judge_effort` states the rule:
   - **hard** when at least `Metrics.effort_hard_s` seconds (300, a quarter of the
     window) of HR sit above the Z3 ceiling, which is Z4 or Z5 by `zone_of`'s
     boundaries, so HR exactly at the ceiling counts as Z3;
   - **not hard** when fewer do;
   - **unjudged** when HR covers less than half of the window's seconds, or there is
     none.

   The judgement is stored per session as `best_20min_w_hard` and
   `best_20min_speed_hard`: 1, 0, or NULL for unjudged and for a session with no best.

2. **Seconds above the line, not a mean.** Heart rate trails work by a minute or
   more. Over an interval-shaped best, HR reaches Z4 late in each rep and falls
   between them, so a genuinely hard window can hold a mean in Z3 while its seconds
   above the line accumulate rep by rep. Steady easy or moderate work does not take
   HR above the Z3 ceiling at all. Five minutes is more than one surge holds HR up
   for, so a single sprint inside an easy session does not qualify it. The lag can
   only remove seconds from the count, so it can make a hard window read as not hard
   and never the reverse; a family whose every window misses keeps the one honest
   fallback below.

3. **Only candidates enter the derivation.** `Metrics.threshold_candidate_sql` is the
   one predicate every derivation applies: the scoring SQL in `Analyze.roc` (both
   arms of the power and the pace derivation), `Db.derive_sport_ftp!`,
   `Db.derive_family_threshold_speed!` and `summary`'s estimate. A best judged hard
   counts and one judged not hard never does. The two-session rule counts
   candidates, so a family with fewer than two in its window has no derived
   threshold.

4. **No candidate means no derived threshold.** The stored `ftp_used` and
   `threshold_pace_used` are then 0, the value every reader already discriminates on
   (ADR 0009). The intensity split falls to HR zones, because the stored power and
   pace splits are all zero and the `activity_intensity` view reads HR in that case,
   and the load ladder falls past the power and pace rungs to HR, RPE or relative
   effort, as it does for any session without a usable threshold.

5. **A session without HR over its best stays eligible.** An unjudged best counts as
   a candidate. Without heart rate nothing shows the effort was easy, and the
   derivation takes the MAX, so an unjudged best only matters when it is higher than
   every judged-hard best in its window, where it raises the threshold rather than
   lowering it. Refusing it would take every strapless athlete off the power and pace
   rungs entirely and score measured power by relative effort or not at all. The
   cost is that a strapless athlete who only trains easily keeps the low threshold
   this ADR removes for everyone else.

6. **A marked test is not judged.** A test (ADR 0020) is the athlete's statement that
   the session was all-out; it is raised over the derivation as before, whether or
   not any derived candidate exists. No configuration key sets a threshold:
   `ftp_*` keys are refused (ADR 0002's 2026-08-06 amendment) and no
   `threshold_pace_*` key is read.

7. **Normalized power keeps its provenance when the load does not.** The EF lens of
   `progress` compares NP per heartbeat and needs no threshold, but it decided
   whether `np_w` is normalized power from the load model, which names the rung that
   scored the LOAD. A power session without a threshold scores its load by HR, so it
   would have dropped out of its own EF trend. The ladder now also reports the power
   rung its NP came from, stored as `np_source`, and the lens reads that.

## Consequences

- `metrics_rev` is bumped, so every row rescores once and the judgements are filled
  in. The schema gains three nullable columns (v57).
- A zone edit rescores the sport's rows through the zone signature they already
  carry, which re-judges their bests, so the derived thresholds follow the zones.
- Families trained only easily lose their derived threshold and score by HR. Their
  weekly hard time moves toward their HR Z4+Z5 time, and CTL, ATL and form move with
  the lower load. Families with real hard efforts derive the same threshold as
  before whenever their highest best was one of them.
- `Metrics.effort_hard_s` is not part of any row's provenance, so a change to it
  needs a `metrics_rev` bump to re-judge the stored bests.

## Not doing

- A different estimate from easy sessions, such as an HR-to-power regression. An
  easy-only family has no threshold evidence, and its load is honest on the HR rung.
- Judging a best by its power alone, for example against the family's last known
  threshold. That is the circular derivation this ADR breaks.
