# ADR 0008. Interval detection: a reporting-only detector, segments as computed tier

Status: Accepted Date: 2026-08-09 Note: it unblocks #95. The parameters under "Parameters (initial, expect tuning)" are
a starting point rather than settled numbers, and the validation bar below governs whether they ship.

## Context

The engine trusts session names and free-text prescriptions, and it never reads the stream to see what actually
happened. Whether a VO2 session reached its target range is judged today by a human reading `activity` output. Detection
turns that judgment from a claim into a measurement. Detection is also the largest item on the roadmap's foreground
track, so its boundaries are fixed in an ADR before any code is written.

## Decision

### Decision 1. The detector reports and never acts

The output is structure, such as `5×[3:01 @ 258W / 3:04 easy]`, surfaced on `activity` in both the human table and the
JSON. Matching structure to a prescription and completing it remains an act for the coach or the human. Auto-completing
was considered and rejected, and so was emitting match candidates. Prescriptions are free text, so matching structure
against them means parsing prose, which is judgment, and judgment belongs to the coach under ADR 0000. If structured
prescription targets ever ship, re-argue the decision then.

### Decision 2. Power and pace place edges, and HR never does

One signal-agnostic detector runs over a 1 Hz series. First it smooths the series. Second it finds sustained level
shifts. Third it drops segments shorter than a minimum duration. Fourth it labels work and recovery relative to the
session's own distribution. The detector is deterministic, uses no machine learning, and returns the same output for the
same input.

Power covers rides and rows, because both carry meters here.

Pace covers runs and swims through the existing 1 Hz grade-adjusted speed stream, which is the same series rTSS already
consumes. Pace uses more smoothing and longer minimum durations, because GPS wobble must not invent efforts.

Edges derived from HR would be inaccurate, because HR lags effort by 30 s or more, and they are permanently out of
scope. Sessions recorded without a sensor detect nothing, and `hard_s` and the zone numbers already describe them.

### Decision 3. HR enriches detected segments

Within edges placed by power or pace, per-rep HR is computed. The computed values are peak and average HR per work rep,
drift across reps, which is the fatigue signature, and the 60 s recovery drop after each rep, which is a validated
fitness marker. HR also corroborates the power reading. Work reps at target watts that never raise HR past Z3 are
visible evidence of a mis-set FTP or a wrong zone configuration, and they are reported as numbers rather than as a
verdict.

### Decision 4. Segments are computed-tier data

A new `activity_segments` table holds activity_id, ordinal,
kind (work|recovery|warmup|cooldown), start_s, dur_s, avg_signal, signal (power|pace), and
the HR enrichment columns. `analyze` rebuilds the table, and it can be deleted at any time, exactly like
`activity_metrics`. Segments join the existing invalidation story, because stream arrival and Strava edits already
delete metrics and will delete segments the same way. The detection parameters are versioned by `metrics_rev`, so a
tuning change recomputes history honestly.

## Parameters (initial, expect tuning)

Smoothing uses a 15 s rolling mean for power and a 30 s rolling mean for pace. A level shift counts when the smoothed
mean moves ≥ 20% of the session's interquartile spread and holds for ≥ 60 s in power or ≥ 90 s in pace. Segments are
gap-bridged across pauses under the existing `max_sample_gap_s` rules. The constants live in `Intervals.roc` beside
their expects, and every change to them bumps `metrics_rev`.

## Risk and the acceptance bar

The description above will meet conditions it does not cover, such as traffic stops mid-interval, Peloton resistance
drift, and irregular fartlek noise. The acceptance bar is validation against sessions where the truth is known, meaning
the athlete's own recent VO2 and threshold rides, before the feature ships in any release. A detector that mislabels an
athlete's own workout removes the trust it exists to build.

## Not doing

- There are no match candidates against prescriptions, as decision 1 states.
- There is no HR-only detection, ever.
- There are no bespoke per-sport detectors, because there is one algorithm with per-signal parameters.
- There are no natural-language workout summaries in the engine, such as "great 5×3!", because structure is numbers and
  prose belongs to the coach.

## Amendment of 2026-08-16, structure gates replace the distribution gate (#170, PR pending)

The v1 `min_spread` IQR gate judged the ride's global value distribution and failed in both directions on real rides. A
textbook 3×12 threshold session is about 80% work samples, so its IQR sat inside the work band and the gate reported
zero segments. A progressive endurance ride's ramp inflated IQR past the gate, and the ride's harder second half was
sliced into seven consecutive pseudo-reps. The v1 work and recovery labeling threshold, which was the quantile midpoint,
had the same fault. On the 3×12 it landed above the reps and labeled everything recovery.

Detection is now judged on structure, after segmentation. Five changes make that judgment.

First, the edge threshold keeps its adaptive `shift_frac × IQR` term and gains a `min_shift` floor of 30 W in power and
0.3 m/s in pace, so steady rides produce no edges.

Second, the work and recovery threshold is a two-cluster Otsu split over segment level means, gated on cluster-mean
separation, and it is never a global quantile. Largest-adjacent-gap was tried first and failed on real rowing intervals,
whose dense levels sort quasi-continuously.

Third, adjacent work pieces merge into one effort, so a sliced continuous block cannot read as reps.

Fourth, a contrast gate requires the easy parts to be easy. The gate is median(non-work)/median(work) ≤ 0.80 for
multi-rep structure and ≤ 0.65 for a single sustained effort, because a weaker structural claim needs stronger
separation. The measured anchors are 0.53 for the 3×12, 0.75 for a real surge ride, and 0.83 for the "recoveries" in the
false-positive reproduction.

Fifth, a work-fraction ceiling requires the work to be a fraction of the ride, at `work_frac ≤ 0.93`. Rescoring history
surfaced dozens of steady rides reporting one 44-minute "rep" covering 0.98 of the session.

The three cases are frozen as pins in Intervals.roc. One is a real ride at 15 s resolution, whose behavior was verified
identical to full resolution, and it is the anchor because no synthetic reproduced the false negative. The other two are
synthetics built at 1 Hz. The 3×12 must detect three reps of about 12 minutes, the progressive ride must report nothing,
and the surge ride must stay detected. `metrics_rev` 31 rescores history under the new gates.

## Update, 2026-12-10

The single-effort contrast limit is now per signal: 0.65 for power and 0.75 for pace, as `single_contrast` in each
signal's parameters. An easy run is commonly paced at two thirds of threshold speed or more, so on speed the power limit
refused a single threshold block inside an easy run. The multi-rep limit stays 0.80 for both, a progressive session's
levels still sit above either single limit, and `metrics_rev` 43 rescores history under it.

## Update, 2026-12-10: pace on a GPS stream

Pace detection reads its own series. A watch's GPS moves its distance a few metres at a time, about 7 m, with samples
one to three seconds apart, so every sample that comes before the next step repeats the last distance, about a quarter
of them on an easy run. The graded speed the stored numbers read drops each second without distance gained as a stop,
which credits every step to its last second alone. The slower the pace, the more seconds pass between steps, so that
speed reads easy running nearly as fast as threshold, and the contrast between them falls past the gate: a threshold
block inside an easy run, and a set of repeats, go undetected.

The detector's series collapses those repeats first: a stretch without distance gained, up to the stream's fill bound
from the sample that last gained to the one that next gains, keeps only its first sample, so the resampler spreads the
next step over the whole stretch the way it bridges a missing sample. A longer stretch is a stop at a light or a turn,
and it stays out of the series as before, where the detector bridges it. Edges and segment levels read this series.
Splits, bests, thresholds, load and every other stored number read the stream as recorded. The `phone-runner` fake
athlete records its runs this way, with stops recorded and paused, and its build fails unless each threshold block and
each of five repeats is found where it is and no steady run finds any. `metrics_rev` 44 rescores history under it.

## Update, 2026-12-10: the stored pace numbers collapse too (#863)

The previous section's last rule no longer holds: every stored pace number, bests, derived thresholds and load included,
now reads the stream with the same collapse (ADR 0003's update of the same day), and only splits, distances and the
values displayed from the stream read it as recorded. The stored series bridges a swim's stretch without distance gained
only up to a turn, so a rest at the wall stays a rest in its bests. The detector's series keeps the fill bound for both
the stretch and the resampler, so to the detector a swim's rests still read as slow lengths.

## Update, 2026-12-11: a pool swim's laps are its segments (#887)

A swim whose Strava laps mark a rest is not detected: its laps are its segments, each interval lap as work at its
distance over its elapsed time and each rest lap as a recovery, where the device put them (ADR 0003's update of the same
day). The detector never found a pool set's intervals: a 100 m repeat is shorter than the pace hold, and the pool stream
spreads each rest over the next length.

## Update, 2026-12-12: a run/walk's running stretches are its segments (#926)

A run that walks between its running stretches is not detected: its running stretches are its segments, each a work
segment at its speed over its recorded seconds, the walks between them recoveries, and the first and last resting
stretch the warm-up and cool-down. The stretches come from the session's working and resting reading (ADR 0003's update
of the same day): by cadence, 70 strides a minute and over is running, and without cadence by speed, 2 m/s and over. A
run qualifies when it is a run/walk: walk breaks, resting stretches of 30 s or more that were mostly walked rather than
stood, lie in two or more of the gaps between its working stretches, or in one gap holding at least a twentieth of the
seconds from its first working stretch to the end of its last (ADR 0024's update of 2026-12-13). A steady run with stops
at lights, and a run with one short walk break, are still detected. The detector never found a run/walk's intervals: a
minute's running is shorter than the pace hold, and depending on the GPS noise it read a 10 x 1 min run/walk between a
walking warm-up and cool-down as no work, one block at the average of the running and the walking speed, or two.
`metrics_rev` 54 rescores history under it.

## Update, 2026-12-24: a sparse recording's blocks lie where they were run (#1189)

The detector counts samples of a 1 Hz series and reads each one's clock second afterwards, so a series missing most of
its steps places its edges wrong. A sampled pace stream now bridges its recording's own bound (ADR 0003's update of the
same day), so a recording of a point every ten or twenty seconds gives the detector its whole session. A recording whose
samples lie more than 30 s apart is not detected at all, on pace or on power. `metrics_rev` 70 rescores history under
it.

## Update, 2026-12-24: a run's own laps are not read (#1122)

A run's laps on Strava are the athlete's statement of where a rep starts only when the athlete pressed the lap button or
ran a structured workout; on every other run they are the device's automatic laps, one each kilometre or mile, which
mark distance and say nothing of the effort. Strava serves them one read per activity (`GET /activities/{id}/laps`),
against a read limit of 100 requests every 15 minutes and 1,000 a day (ADR 0021), and sync reads them for pool swims
alone, where a lap is the published unit of the session. Reading them for runs would add a read for every run of the
history, the largest population most athletes have, to show beside the detected segments a boundary that is usually an
automatic kilometre, and the detector already finds every block and repeat on the fake athletes built to test it (#862)
without them. So runs keep the detector's segments alone. The case to revisit is a real runner whose structured sessions
the detector misreads, and the read would then be for the sessions Strava marks as workouts (`workout_type`), not for
every run.
