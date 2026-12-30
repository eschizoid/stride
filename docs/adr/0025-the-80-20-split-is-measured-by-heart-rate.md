# 0025. the 80/20 split is measured by heart rate

Accepted 2026-12-04 (#805). Supersedes ADR 0002's decision that the easy/moderate/hard split comes from power for any
sport that has it. ADR 0002 still holds for load: TSS, IF, NP, the CP fit and interval detection keep power and pace,
and so does the activity detail's power split under its own names.

## Context

The easy/moderate/hard split answers one question, whether training is polarized, and the 80% line it is judged against
comes from research that measured heart-rate time in zone or counted sessions. The split read second-by-second power
(rides, rows) or grade-adjusted pace (runs, swims) against a derived threshold: easy under 0.76 ×, hard at 0.91 × or
more. That measure classes every short surge as moderate or hard, and heart rate does not rise for a surge that short; a
structured indoor class is full of them. An athlete polarized by the research's own measure therefore read under the
line every week. The bar also added seconds measured in watts on rides to seconds measured in pace on runs, two rulers
in one stack.

ADR 0002 moved the split to power because heart rate under-reads a threshold effort whose HR hovers at the Z3/Z4
boundary. That is a statement about how hard one session was, which the load (TSS, IF) and the activity detail answer
from power. The share of a week spent easy is a different quantity, and heart rate is the measure the 80/20 rule is
stated in.

## Decision

1. **Heart-rate zones first, for every sport.** The `activity_intensity` view classifies a session as easy Z1+Z2,
   moderate Z3 and hard Z4+Z5 under the sport's own zones (`hr_z<n>_max_<sport>`, the global `hr_z<n>_max` where
   absent), whenever zones are set and the session's heart-rate stream is representative: `avg_hr_stream` is not NULL,
   so its in-band samples span at least half the session. A reading at a ceiling is in the lower zone
   (`Metrics.zone_of`).

2. **The power or pace split is the fallback.** A session whose heart rate cannot carry the split (no stream, or one
   covering under half the session) reads the stored pi_* split when it holds any seconds, so a strapless ride or a dead
   strap still counts. A session with neither reads whatever zone seconds a partial stream holds, as before. The view's
   `split_by` names the source: `hr`, `power_pace` or `none`.

3. **No zones set means no heart-rate split.** The new `hr_zone_config` view states, once, whether zones are set: all
   four global ceilings hold a positive number, the set analyze requires. Without them the stored zone seconds were
   classified by zones that are no longer configured, so the view reads the power or pace split alone and a session with
   heart rate alone holds no split, never a measured 0% or 100%.

4. **One hard-session rule, in the view.** `hard_session` is 1 at 300 hard seconds or more of the split. `summary`'s
   `hard_days` and `last_hard_session_date`, `review`'s hard days and the window's session count read it.

5. **Every surface moves together.** `summary` (`easy_pct`, `moderate_pct`, `hard_pct`, `hard_days`,
   `last_hard_session_date`), `season`, `review`, `activities`' `hard_s` and `plan`'s recent sessions read the view, so
   they all move to the heart-rate-first measure. `compare` summed raw HR zones with no fallback, so its `easy_pct` and
   `hard_min` could differ from `summary` on the same sessions; it now reads the view's classes too, and a strapless
   session counts in it.

6. **The window shows what it measured.** The weeks view's zones mode names each class's zones and the bpm the global
   zones bound it by (`easy  Z1-Z2  <= 147 bpm`), says the split is HR zones for every sport and names each sport with
   zones of its own, or says plainly that no zones are set and the split is power and pace. Each finished week shows how
   many of its sessions were easy, under five hard minutes, which is the session-goal reading of the same rule and does
   not depend on how heart rate lags a surge.

## Consequences

- No stored row changes: the zone seconds and the pi_* split were both already stored, so `metrics_rev` stays. The
  schema version bumps (v59) so every database recreates the views.
- A zone edit reaches the split at the next analyze: each row's zone seconds were classified under the zones its
  `zones_used` signature names, and analyze rescores the rows whose signature no longer matches. `stride analyze` runs
  it, and so does every sync once it reaches Strava, the window's `U` update included. Until then the `hr_zone_config`
  view and the window's key read the new ceilings while the bars still hold seconds classified by the old ones.
- A per-sport zone key names the sport in lowercase, the way analyze reads it; `config set` refuses one spelled with
  capitals and names the lowercase key, and `hr_zone_config` lists only lowercase keys.
- A threshold session whose heart rate stays at the Z3/Z4 boundary now reads moderate in the split. Its load still reads
  its power or pace, and the activity detail still shows its power split.
- On the maintainer's data the 12-week easy share moved from 72.8% to 79.2%, and weeks with real excess intensity still
  fall below the line.
- With no heart-rate zones set, `summary` and `plan` refuse as before (`missing_config`), while `compare`, `season`,
  `review` and the window report the power and pace split, and the window labels it as such.
- `compare`'s payload keeps its fields; `easy_pct` and `hard_min` now mean the view's split, and `polarization_known`
  means the polarized activities hold any easy, moderate or hard second.

## Not doing

- A per-session choice between heart rate and power by which reads harder. The split would then move with whichever
  signal is noisier on the day.
- Recording which zones were in force when a session happened. Zones carry no history (ADR 0024), so every session is
  classified against the zones configured today.

## Update, 2026-12-12: a run's pace split reads running pace bands over its held pace (#877)

A run whose heart rate cannot carry the split (point 2) was split on the power split's bands, easy under 0.76 of its
threshold speed and hard from 0.91, each second read on its own. Neither part fits a run. Running zones sit higher
against threshold than cycling's power zones: Friel's run pace zones, in the speed terms TrainingPeaks publishes them
([Joe Friel's quick guide to setting zones](https://www.trainingpeaks.com/learn/articles/joe-friel-s-quick-guide-to-setting-zones/)),
put zone 2 at 78 to 88% of threshold speed, zone 3 at 88 to 94% and zone 4 from 95%, so an easy run at 0.80 of threshold
read moderate and a steady run at 0.92 read hard. And a watch's or a phone's GPS samples every 1 to 3 s and steps its
distance a few metres at a time, so one second's speed is one step over the second or three it arrived in, far above or
below the pace run: an easy run's fast seconds crossed the hard line, and enough of them made it a `hard_session`.

1. **Friel's run pace zones, named as the heart-rate split names its zones.** A session of the run family (Run,
   TrailRun, VirtualRun) is easy in zones 1 and 2, below 0.88 of its threshold speed; moderate in zone 3, from 0.88 to
   below 0.95; hard in zone 4 and up, from 0.95 (`Intensity.run_pace_band`). This is the published method, applied to
   the derived threshold speed. Friel's threshold pace is the mean of a 30-minute solo time trial, while stride's is the
   one-hour pace TrainingPeaks defines for rTSS (0.95 × the best 20 minutes, ADR 0024), a few percent slower, so against
   stride's threshold each line sits that much lower in absolute speed. Daniels' threshold (T) pace is the one-hour
   pace, and his intensities give the same lines on it: by the Daniels and Gilbert oxygen cost of running speed, the top
   of easy running (74% of VO2max) is 0.87 of the speed of T pace (88%), and T pace's slowest end (83%) is 0.95 of it,
   at every VDOT from 30 to 70.

2. **The bands read the pace held over 30 samples, within each segment of the run, and a hard second counts only in a
   stretch as long as the hold.** Each second of the run's graded 1 Hz speed is read as the mean of the 30 samples
   ending at it, and a segment's first 29 seconds as the mean of its first 30 (`Intensity.held_speeds`). Thirty samples
   is the window normalized graded pace reads the same series through for the run's load (TrainingPeaks' NGP, after
   Coggan's normalized power, `Scoring.np_window`), so the split and the load read the run at one resolution. Over 30 s
   one GPS step is a small part of the distance covered, which keeps an easy run at 0.80 of threshold below the easy
   line.

   The hold never reaches across the start of a segment the run's pace was read as (ADR 0008's detector, or a run/walk's
   running stretches; `Intensity.segment_cuts`). A mean that straddles a change of pace reads neither pace, and since
   the hard line sits nearer a hard block's pace than an easy run's, a hold across a block's edges rises past the line
   well after the block starts and falls back soon after it ends, so a block of exactly the 300 s of point 4 read short
   of it. Held within its segment, a block reads its own seconds, placed to within the recording's samples: a block of
   exactly five minutes reads within a few seconds of 300 either way, the way heart rate places a block's edges to
   within its own lag, so a block run at exactly the line sits on it. No tolerance is added at the line, which would
   change point 4 and the evidence line of ADR 0024.

   A second whose held pace is above the hard line counts as hard only inside a stretch of such seconds at least as long
   as the hold, 30 samples; a shorter stretch reads moderate (`Intensity.held_hard`). One GPS step moves a 30 s mean by
   more than the few percent a zone 3 run sits under the hard line, so a steady run at marathon pace crosses the line
   again and again, each time for less than a window: a step entering the window and leaving it again makes the whole
   crossing. A run held at hard pace for a window or longer keeps its stretch, so a one-minute repeat still reads hard.

   **A short rep counts hard on a run without heart rate (#1025).** A hard effort shorter than the hold, a hill repeat
   or one of a set of strides, holds no held stretch as long as the hold. On a run whose heart rate cannot carry the
   split (the decision's point 1, the stream that leaves `avg_hr_stream` NULL), each second of a short rep counts hard
   (`Intensity.short_reps`). A short rep is read on the graded 1 Hz speed itself: a stretch of 15 s or more and shorter
   than the hold whose speed, smoothed over 11 s, stands at or above the hard line, a dip shorter than that window
   inside it (a turn) read as part of it. Two tests keep GPS noise out, each by one 7 m step, the most a step moves a
   mean: its own mean speed stands above the hard line by more than a step over its length, and the 30 samples before it
   and the 30 after it each run below the easy line by more than a step over 30 s. ADR 0008's detector requires the same
   of a structure, easy recoveries; its pace hold of 90 samples absorbs any piece shorter than that, so it finds no rep
   this short, and the split reads them itself. A steady run in zone 3 has no easy running beside its fast moments and
   cannot clear the line by a step, so it gains no hard second. The 15 s is the working and resting reader's shortest
   stretch (ADR 0003's update of 2026-12-12), under which a GPS jump or a turn joins its neighbour; the 11 s smoothing
   is that reader's too. Twelve 25 s hill repeats and six 20 s strides at 1.2 of threshold between easy running read
   about 300 s and 120 s hard on twelve GPS recordings in `phone-runner`'s and `gaps`' habits, any of the strides that a
   turn cuts under 15 s reading moderate, and a steady hour at 0.92 of threshold stays under 300 s with the road's GPS
   jumps (the expects headed `Twelve 25 s hill repeats` and `A steady hour at 0.92` in `src/cli/Intensity.roc`). A run
   whose heart rate carries the split keeps the hold alone: heart rate judges its short efforts, and the view reads it,
   not the stored pace split. A run with heart rate on an athlete with no zones set, whose view reads the stored pace
   split (the decision's point 3), therefore keeps the hold alone too. `metrics_rev` 67 rescores history.

3. **Scope.** Only the run family's speed split changes. A swim's speed and its laps keep the power split's bands, and a
   run with measured running power is split on its watts as before. Thresholds, critical speed and the evidence rule do
   not read the split (ADR 0024 judges a best by its heart rate), and the heart-rate split of point 1 is unchanged.
   `metrics_rev` is bumped so every run rescores; the bands and the window are code, not configuration, so no `*_used`
   input is added.

Measured on every fake athlete, each built in full by the binary before and after, and on a copy of real data, with the
counts in the pull request: the runs of `gaps` and `phone-runner`, recorded by GPS without heart rate, keep a hard
session where they hold threshold work and lose it where they are easy or held in zone 3, and a block of exactly five
minutes sits on the line, as point 2 says. Runs the heart rate splits (`rich`, `beginner`, the real run) keep their
class. No other stored number moved on any shape or on the real data: every other metrics column, every threshold, every
critical speed fit and fitness are unchanged, and so is every judgment table.

## Update, 2026-12-26: a split against an unjudged threshold is not known (#1219)

A window no heart rate judged can derive a threshold from whatever its 60 days hold, and a threshold derived so carries
the source `unjudged` (`Thresholds.unjudged_sql`). A power window derives one unconditionally (ADR 0024, point 5): the
`strapless-easy` fake athlete rides at 60% of a 200 W threshold and rows at 60% of a 180 W one with watts alone, and
derives 114 W and 103 W. A pace window derives one when a quarter of its continuous runs' bests sit under the easy line
the threshold sets (ADR 0024, update of 2026-12-13), and slower recovery jogs alone satisfy that: the `strapless-runner`
fake athlete runs two easy runs at 6:48 a kilometre for every jog at 8:28 and derives a threshold pace of about 7:10,
slower than her easy runs. Point 2 read the stored split against such thresholds, so easy sessions read as hard: every
week of the rider's 0% easy, three in four of the runner's runs hard sessions. More easy sessions cannot correct it,
since each derives the same threshold again, and no heart rate is there to judge it.

1. **A split against an unjudged threshold is not known.** Analyze stores beside each split the source of the threshold
   it was read against (`split_source_used`): the FTP's for measured watts and for an erg, whose threshold speed
   restates its FTP (`Scoring.split_source`); the threshold speed's otherwise; and the other setting's for a session
   scored across settings (ADR 0003's update of 2026-12-16), whose source the cross threshold's code carries
   (`Told.source_of_code`). Where heart rate cannot carry the split (point 2) and that source is `unjudged`, the
   `activity_intensity` view's `split_by` is `unjudged`: its easy, moderate and hard seconds are 0 and it is no
   `hard_session`. A heart-rate split (point 1) is unchanged, so an athlete whose sessions carry a usable heart-rate
   stream reads exactly as before, and so does one whose threshold a marked test, a told effort or one hard session
   heart rate judged sets. A row a release before this one scored holds no `split_source_used` until analyze rescores
   it, and the view reads such a row by the sources it did store: the FTP's where it kept watts or is an erg off the
   water, the threshold speed's otherwise. Analyze stores the other setting's source as well (`pace_cross_source_used`)
   and compares the other setting's threshold as a code, value and source together, as it does a session's own, so a
   cross threshold that turns from unjudged to derived at the same value rescores the sessions scored against it, and
   what a home reads does not depend on the order its sessions arrived in.

2. **Every surface says it is not known and leaves it out.** `summary` (`last_7d`, `last_28d`), `compare`, `review` and
   `season` leave such sessions out of their shares and hard time, and count them in `split_unjudged_sessions` with
   their moving time in `split_unjudged_s`; a window holding nothing else has `polarization_known` false, never a
   measured 0%. Such a session is no hard day and sets no last hard session: `summary`'s `hard_days` carries
   `unjudged_d14` and `unjudged_d28` and `review`'s intensity `hard_days_unjudged_sessions`, so a hard-day count beside
   them reads as a floor, and the screens say so. It is no steady session for the efficiency and durability markers,
   which give `split_unjudged` when every session of 20 minutes or more is so split. `activities` and `plan` read its
   hard time as `?` with `split_unjudged` true and `hard_known` false; `activity` reads its split as not known, with
   `power_intensity` and `hard_by_power_s` at 0. A curve's window counts it as unsplit. The window's weeks view marks a
   share that leaves such time out with `*` and a week holding nothing else with `?`, explained on the note row, and
   gives the hours left out in its headline, tiles and focus line, or, with nothing else split, in the card's line. Each
   says, in words for an athlete who has not met the term, which sports lack a hard effort (an athlete who rides hard
   and rows without a strap is told of no hard rowing effort, through `split_unjudged_sports` and
   `Sports.no_hard_effort`), and what settles which weeks: a told effort (ADR 0032) fills the 60 days before it and the
   days after; heart rate recorded through one hard session makes heart rate the judge of the windows that hold it (ADR
   0024, point 5); a marked test (ADR 0020) holds from its date. Older weeks stay not known. `doctor` gives the
   threshold's item the code `unjudged` beside what settles it, marks THRESHOLDS for attention, and its verdict counts
   the threshold set and says it may stand on easy sessions, so its tile and the threshold's dot agree with the curve
   tabs, which call it unjudged.

3. **What still stands on an unjudged threshold.** The load scored against it (TSS, the intensity factor), and fitness,
   fatigue and form built from that load, stand as ADR 0024's point 5 and its update of 2026-12-13 keep them, each
   session labelled: `activity`'s `threshold_source` is `unjudged` with a line saying the threshold may stand on easy
   sessions, and `doctor` names it and what settles it. When the threshold is easy output that load is overstated, an
   easy hour scoring near 100. It stays because the ladder's other rungs hold no more evidence for such an athlete:
   without heart rate, a session falls to a rating, relative effort or the median fill, and the load's day-to-day
   changes still follow the work done. The split is different: it is read directly as a verdict on how training is
   distributed, and against a threshold at the athlete's easy output it inverts that verdict rather than scaling it.
   Interval detection (ADR 0008) reads contrast within a session and no threshold, and a curve's bests read none either,
   so neither changes.

`split_source_used` and `pace_cross_source_used` are new stored columns (schema v89), so `metrics_rev` 73 rescores every
row once; the view reads it, and no other stored number moves. Measured on the fake athletes, each built once and read
with the rule and without it, with the counts in the pull request: `strapless-easy`'s sessions, `gaps`' rides and runs,
`phone-runner`'s strapless runs, `strapless-runner`'s runs, and `rich`'s and `rower`'s erg rows without a strap go from
a split read against an unjudged threshold to not known; every athlete whose sessions heart rate splits reads as before,
and so do runs and rides whose threshold heart rate judged.
