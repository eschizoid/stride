# ADR 0002. Intensity is power-based and per-sport

Status: accepted Date: 2026-08-01

The decision here is a companion to [ADR 0000 §4](0000-architecture.md), which covers the mixed-model load. ADR 0002
covers intensity instead, meaning the easy, moderate and hard split, polarization, and "hard minutes", and it records
why intensity must come from power rather than from heart rate for sports that have power.

## Context

For most of the project, intensity was derived purely from HR zones. Hard meant time in HR Z4 plus Z5, and polarization
came from HR-zone seconds. For an athlete whose training is power-based, that method systematically mislabels hard
efforts as moderate. The failure was observed rather than theorized, on 2026-07-31.

A 45-min ride the athlete rode hard showed 1 minute hard by HR and 38 minutes at or above threshold by power, with NP
239W ≈ FTP and IF around 0.99. The coach called the ride moderate because of the HR label, the athlete insisted it was
hard, and the athlete was right. Over 28 days, polarization read 8% hard by HR against roughly 30% or more hard by
power.

HR-only intensity fails here for three reasons that compound. First, threshold HR sits on a zone boundary, so a genuine
threshold effort hovers at the Z3/Z4 line and logs mostly as Z3, which reads as moderate. Second, power-zone rides are
ridden at threshold power while the athlete's HR does not always climb to match, because of fatigue, individual response
or a dropped strap. Third, HR data has artifacts, and one example is a cluster of phantom 200-209 bpm samples with a gap
at 190-199, which is physiologically impossible and so points to optical or strap noise. Never trust a raw max-HR
reading, and when power and HR conflict while power is near FTP, trust power.

## Decision

Intensity comes from power for any sport that has a power stream, judged against that sport's own FTP.
`Intensity.time_in_power_intensity` splits stream time into easy (<76% FTP), moderate (76-90%) and hard (≥91%). Summary
polarization, the "hard" column in activities and week, and the activity detail all read power-intensity when it is
present. They fall back to the pace split for any endurance-class distance sport without watts, and to HR zones only
when there is neither. TSS and IF are likewise judged against the sport's own FTP, so a rowing effort is not scored
against a cycling number.

Per-sport FTP is generic and data-driven, with no hardcoded sport list. A hardcoded list was explicitly rejected during
design, because it silently drops swimming, soccer and paddleboard. The threshold key is per sport and never global,
because a rowing watt is not a cycling watt.

> Amended 2026-08-06. The text here originally described `ftp_<sport>` as a config key that is "auto-derived when
> unset", which left the door open to configuring it. The door is now closed. FTP is always derived from that sport's
> own best-20-min power × 0.95 and is never read from config, and `stride config set ftp_ride` is refused outright
> rather than stored and ignored. ADR 0005 additionally anchors the derivation window to each activity's own date. A
> no-power sport derives 0 and falls back to HR or RPE, which is unchanged.

## The honesty caveat

Do not drop this section, because the rest of the intensity story rests on it. The numbers are only as good as the FTPs
feeding them, and the FTPs are estimated from non-maximal efforts, since the athlete rides controlled Power-Zone
sessions and rarely tests all-out. An FTP that is too low inflates both the hard percentage and the load.

Trust the direction rather than the decimals. A statement like "You're doing too much hard work" holds even if the true
figure is 25% and not 33%, but a percentage should not be presented as precise. Real FTP tests, one per sport, tighten
the absolute numbers, and until those tests exist the coach reasons on direction and defers specific power-zone
prescriptions.

The caveat corrects the mistake that started the whole episode, which was the coach stating soft, derived numbers as
fact. The engine may compute, and the coach must caveat.

## Consequences

- Never regress to HR-only intensity, because it re-introduces the mislabeling. HR zones stay only as the fallback for
  no-power sports such as strength work or a ride with no strap, and as a way to compare across sports.
- Adding a sport needs no code and no config. Its FTP derives from its own power history the moment that history exists.
- Confidence tiers (ADR 0000 §4) annotate how much of the load is measured, from power or distance-measured pace,
  against how much is estimated from HR or RPE. `doctor` surfaces the split, and `measured_pct` carries it on the
  fitness number.
- Recompute invalidation is per-sport. A change in one sport's derived FTP recomputes only that sport's rows, because a
  generated `CASE` maps each sport to its FTP in the analyze filter.

## Amended 2026-08-16. The power population is the sport family (#151, PR #169)

Three statements above are superseded. FTP is no longer derived from that sport's own best 20-min power, because the
derivation population is now the sport family. `Sports.families` pools Ride, VirtualRide, GravelRide and
MountainBikeRide together, and pools the other families the same way, because within a family the meter and the muscles
are the same. A GravelRide judged against gravel-only history scored itself against a near-empty window, and on the real
database eleven gravel rides carried `ftp_used` 0 while the athlete's ride FTP was in the 240s. "Intensity judged
against that sport's own FTP" therefore now reads "against its family's FTP", and "recompute invalidation is per-sport"
now operates per family member through the same `*_used` value comparison, so an edit to the family table self-detects
on the next analyze.

Pace thresholds deliberately stay exact-match per sport_type. Surface changes what a speed means, as trail differs from
road and a pool differs from open water, so collapsing pace thresholds into families would manufacture a comparability
that power has and pace does not.

Mechanically the family lives as an `activities.sport_family` column with its own `(sport_family, start_local)` index:
stored and kept by triggers from schema v23, and from schema v70 a VIRTUAL column SQLite generates from `sport_type`, so
no writer sets it and no row can lose it. A query-time CASE over `sport_type` was measured 8.5× slower per analyze,
because it defeats every sport index. ADR 0005's "not doing: changing the derivation itself" is amended by exactly this
much and no further, so the window math, the anchoring and the cold-start forward-fill are all untouched.

## Amended 2026-12-04. The easy/moderate/hard split is measured by heart rate (ADR 0025)

The split, polarization and hard minutes no longer come from power first. The 80/20 rule they are judged against is
stated in heart-rate time in zone, and second-by-second power classes every short surge as harder while heart rate does
not rise for one, so the `activity_intensity` view reads heart-rate zones first for every sport with a representative
heart-rate stream and falls back to the power or pace split only for a session whose heart rate cannot carry it. "Never
regress to HR-only intensity" now applies to load: TSS, IF, NP, the CP fit, interval detection and the activity detail's
power split keep power and pace, and the split keeps them as its fallback.

## Update, 2026-12-24: doctor checks an FTP against the best hour (#1121)

The honesty caveat above names the failure that costs most: an FTP set too low inflates the hard share and the load. FTP
is the highest power an athlete holds in a quasi-steady state for about an hour, and the time an athlete holds it before
exhaustion runs from about 30 to 70 minutes (Coggan, quoted in Cycling Weekly, 16 July 2020); the 20-minute best times
0.95 is a protocol for estimating it. So a best 60 minutes held above the FTP in force is direct evidence that the FTP
is low, whatever set it.

`doctor`'s THRESHOLDS area reads each power threshold stride scores by today beside the best 60 minutes its population
held in the threshold's 60-day window (`best_3600s_w`, which analyze already stores), and when that hour is above the
FTP in whole watts it adds an item, `reason_code` `ftp_below_hour`, naming the hour, its day and how far above it sits,
with a test or telling stride the hour (`stride tell ride 60m/<watts>W`) as what sets a truer one; the area then reads
`check`. Three cases say nothing:

- A best hour at or below the FTP. Most athletes never ride an hour all-out, so the reverse proves nothing by itself,
  and no FTP is ever called too high for want of a long effort that backs it.
- A best 45 minutes above the FTP, which is why the check reads the hour and not a 45-minute best. An athlete who holds
  the FTP for 70 minutes holds more than it for 45, by the capacity above critical power spread over the effort, so a
  45-minute best above the FTP is what a correct FTP predicts.
- An FTP derived from unjudged bests (heart rate judged none of them, ADR 0024 §5). THRESHOLDS already says such an FTP
  may stand on easy sessions, and an athlete who only rides steadily holds for an hour more than 0.95 of her best 20
  minutes, so the item would restate that as a fault. An athlete who never trains hard and records heart rate has no
  derived FTP at all (ADR 0024), so the check never reaches her.

On the fake athletes with power, rescored on this build, no FTP sits under its best hour: the trained athletes' best
hours lie 16 to 37% under their FTPs, since their long sessions are easy with one hard block, and the beginner has no
FTP. `strapless-easy`, who rides steadily with no heart rate, holds 120 W for an hour against an unjudged FTP of 114 W,
and that is the case the third exception keeps silent. The item itself is tested in Health's expects and in the e2e
suite, on a ride whose stored best hour is set above and below its FTP.

## Update, 2026-12-24: running power from different devices is not told apart (#1122)

Running power meters differ in scale: a foot pod, a watch's own estimate and a model from GPS give different watts for
the same run, and the running audit (#866) found Stryd and Polar closest to physics models and Garmin's running power
and RunScribe furthest (Cerezuela-Espejo et al. 2020, doi.org/10.1016/j.physbeh.2020.112972). A run family's FTP is the
highest 20-minute best of every run with measured power in its window, so two devices on different scales pool into it,
and `doctor` could say when a window mixes them. It does not, because no stored field names the device. The engine
stores `device_watts`, whether a session's watts were measured, and nothing else about the device: Strava's activity
list carries no device, and its activity detail's `device_name`, which sync's detail read could keep, names the device
that recorded the session, not the meter its watts came from: a foot pod reaches Strava through the watch it pairs with.
No fake athlete and no history at hand records a run with power, so a check written now would be checked against
nothing. The work belongs with the first real runner who records power, beside a fake athlete who records it from two
devices as the audit describes.
