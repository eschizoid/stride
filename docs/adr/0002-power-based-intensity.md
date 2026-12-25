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

## Update, 2026-12-24: no check of an FTP against the best hour (#1121)

The honesty caveat above names the failure that costs most: an FTP set too low inflates the hard share and the load. FTP
is the highest power an athlete holds in a quasi-steady state for about an hour, and the time an athlete holds it before
exhaustion runs from about 30 to 70 minutes (Coggan, quoted in Cycling Weekly, 16 July 2020). A check in `doctor`
comparing the FTP in force with the best 60 minutes its population held (`best_3600s_w`, which analyze stores) was
considered and is not built, because no form of it both stays silent when the FTP is right and names an action that
moves the FTP when it is not.

- **Margin.** An athlete whose FTP is exactly their critical power holds CP + W′/3600 for an hour, about 6 W at a W′ of
  20 kJ, so only an hour above the FTP by more than that says the FTP is low. A 45-minute best says less still: an
  athlete who holds the FTP for 70 minutes holds more than it for 45. The reverse proves nothing, since most athletes
  never ride an hour all-out.
- **A derived FTP** is 0.95 of the best 20 minutes in its 60 days. Marking the hour's own session as an `ftp20` test
  gives 0.95 of a best 20 minutes the derivation already read, so it moves nothing. A new all-out 20 minutes sets 0.95 ×
  (CP + W′/1200), which reaches the hour's CP + W′/3600 less the margin only when W′ is at least about 63 times CP in
  joules, 15.8 kJ at a CP of 250 W: for an athlete with a smaller W′ the advised test leaves the FTP where it was,
  although the hour shows it low. Stride has no test that sets an FTP from an hour.
- **A told FTP** is in force only where no test or judged derivation is (`Told.resolve`). Telling the hour would move
  it, but a told ride's check already reads its sessions' best 20 minutes against the told value / 0.95 (ADR 0032 §5,
  `told_exceeded`), and since a session's best 20 minutes is at least its best hour, the hour adds a finding only for an
  hour between told + W′/3600 and told / 0.95: 5.6 to 10.5 W above a told FTP of 200 W at a W′ of 20 kJ, and nothing
  when no W′ is fitted and a margin must assume a large one. A told row converts the hour through `erg_ftp_from_watts`,
  95% at any duration, so telling it could lower the FTP.
- **An FTP derived from unjudged bests** stands on bests that may be easy, which THRESHOLDS already says; an athlete who
  rides only steadily holds for an hour more than 0.95 of her best 20 minutes, so the check would restate that as a
  fault. `strapless-easy` holds 120 W for an hour against an unjudged FTP of 114 W.

On the fake athletes with power no FTP sits under its best hour by any margin (the trained athletes' hours lie 16 to 37%
under their FTPs), so the check would have said nothing to any of them; its value lies in the cases above, where it
would either repeat `told_exceeded` or advise a test that may not move the number.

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
