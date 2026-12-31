# Thresholds and tests

**Thresholds are derived, tested or told, never configured.** The `ftp` and `ftp_<sport>` config keys refuse with
`derived_key`. A power threshold (FTP) belongs to a power population: each sport family, with rows on the water apart
from the erg. An erg has one threshold, its FTP: Concept2's formula (watts = 2.80 / (seconds per metre)³) makes its
power and pace one quantity, so a row without power feeds that FTP, and the rowing threshold pace, which `/500m` targets
are priced against, is the pace whose watts are the FTP over the athlete's erg scale (a power test that raises the FTP
raises it too). A threshold pace exists only for running, rowing and swimming, the sports scored on speed, and analyze
derives it per exact sport type: a `TrailRun` is scored against trail runs alone. `pace-curve`'s `threshold_speed` is
the figure for the whole family, the one a pace target in a plan is priced against, so `pace-curve 60 Run` showing a
threshold does not mean a trail run has one; `threshold_pace_used` in the database ([diagnosis](diagnosis.md)) says what
one session was scored with.

The derived threshold is the best 20-minute power or grade-adjusted speed in the 60 days before each activity, times
0.95. It exists only when:

1. at least two sessions of the population in that window carry a 20-minute best, and
2. the window holds evidence (ADR 0024): at least one of those sessions spent five minutes or more of its best 20
   minutes above the sport's Z3 ceiling, or none of them was judged by heart rate at all (none had heart rate covering
   half its best 20 minutes).

With evidence, the threshold is the highest best in the window, however hard that session was. Without it the threshold
is unknown: `ftp_used` is 0, power and pace targets go unpriced, and sessions score by heart rate. A family trained only
easily therefore has no derived threshold, and that is the honest answer.

A run's grade-adjusted speed reads its grade over a short stretch of distance either side of each point, never between
neighbouring samples, so the altitude a watch or a phone without a barometer reads from GPS, which wanders by metres
within a minute, is not counted as climbing. Such a runner's threshold pace can still read up to 2% faster than a
barometer's would. A climb keeps its rise, and a long one its grade; a hill much shorter than the stretch is read at a
lower grade over a longer one.

A swim's threshold pace is critical swim speed (CSS), 200 / (t400 − t200), through the fastest 400 m effort and a
separate 200 m effort (a stretch between rests that ends before 400 m, never part of a longer swim) in the sport type's
swims over the 60 days, read from the swim's stream with recording faults removed, or for a swim read from its laps over
whole laps, since a lap's average belongs to the whole lap and a lap holding a warm-up and a hard set times no effort
inside it. Only swims whose heart rate shows a hard effort count (300 s above the Z3 ceiling over the swim), and in them
only efforts that end with heart rate above the Z3 ceiling, so an easy warm-up 400 never pairs with hard 200s. Two swims
must hold a 400 m effort, the 200 m must be the faster per metre, and it is never faster than the 400 m world record's
pace; a `css` test is held to the same rules. Training efforts are hard, not all-out: a 400 m short of all-out pulls the
derived CSS down and a 200 m short of it pulls it up, so treat it as an estimate and prefer a test. A swim whose stored
route holds positions is an open-water swim, with a CSS of its own apart from the pool's. A swim with no heart rate sets
no derived CSS: only a `css` test does. A run is the same: with no heart rate its window sets a threshold pace only when
its fastest 20 minutes stand about 1.2 times above a quarter of its runs, so a strapless runner of easy runs has none. A
swim or a run without a threshold pace and without heart rate, a rating or relative effort is never scored against an
invented threshold: it fills from the athlete's own median load per hour for its sport (`load_model: imputed`), an
estimate, once 5 measured sessions of its sport started in the 90 days before it, and with fewer it is unscored
(`activity`'s `unscored_reason_code: too_few_measured`, counted by `doctor`'s `swims_without_css` and
`runs_without_threshold`). A rating on its own day (`summary.ask_effort`) scores it on session-RPE, and a threshold pace
from a hard effort or a test scores it whenever it was. `summary`, `review`, `load` and `compare` state the part of each
total these sessions carry (`imputed_sessions` beside `imputed_load`); a total that is mostly estimate is the athlete's
median, not a reading, so do not read a trend from it until ratings or a threshold pace replace the estimates.

Where to read today's threshold: rides in `summary.ftp` (`estimated_ftp_w`, with `derived_ftp_w`, `best_20min_w_60d` and
`source`); any power family in `stride power-curve 60 <sport> --json` (`ftp_w`, `ftp_source`); pace in
`stride pace-curve 60 <sport> --json` (`threshold_speed` in m/s, `threshold_source`). A falling estimate is detraining
or a gap in the data; check `doctor` before you call it detraining.

**Tests.** A deliberate all-out session, marked as a test, sets the threshold for 90 days whenever it is higher than the
derivation: `stride mark <activity_id> <kind> [--apply-zones] --json`.

| Kind        | Protocol                                                    | Sets                                                              |
| ----------- | ----------------------------------------------------------- | ----------------------------------------------------------------- |
| `ftp20`     | 20 minutes all-out                                          | power, best 20 minutes × 0.95                                     |
| `ramp`      | ramp test                                                   | power, 75% of the best minute                                     |
| `cp3-12`    | all-out 3 and 12 minutes                                    | power, two-point critical power                                   |
| `5k` / `3k` | run time trial                                              | threshold pace, the trial carried to an hour by Riegel's equation |
| `css`       | swim 400 m and a separate 200 m all-out, each between rests | threshold pace (critical swim speed)                              |
| `tt30`      | 30-minute time trial, any sport                             | threshold heart rate from its best 20 minutes                     |

A test is never judged by heart rate: marking it is the athlete's statement that they went all out, so mark only a real
test. The newest test of a population replaces an older one. `--apply-zones` (tt30 only) writes all four heart-rate zone
keys for every sport type in the test's family from that threshold. Run `stride analyze --json` afterwards; it rescores
the sessions the test moves. `stride unmark <activity_id> --json` unmarks one. Refusals: `test_wrong_sport`,
`test_speed_not_counted` (a trail run or a swim recorded with Strava's indoor flag, whose speed sets no pace; a road run
on that flag sets the treadmill threshold), `test_needs_power`, `test_needs_hr`, `test_needs_distance`,
`test_distance_not_covered` (a stream with no 400 m and separate 200 m between rests, as in a yards pool),
`test_implausible`, `zones_need_lthr`, `bad_test_kind`.

**A rower's test is `ftp20`.** Suggest an all-out 20 minutes on the erg, or a 6,000 m row that lasts at least 20
minutes, then `stride mark <id> ftp20 --json`. It reads the row's power stream, so the erg's monitor must record power.
A row under 20 minutes is refused with `test_needs_power`, and a test rowed on the water sets only the rows on the
water. Tell the rower that the 0.95 factor comes from cycling and that no rowing study was found behind it. If a rower
offers a 2,000 m result, say it does not set a threshold by itself: published studies put rowing threshold power
anywhere from about 0.6 to 0.93 of 2,000 m power, so no single factor is honest. Their 2,000 m still counts in their
power curve.

**Told efforts.** An athlete with no test and no threshold heart rate judged in a sport can tell stride one recent best
effort, which sets that sport's threshold until a session proves more (ADR 0032). Ask for it in the words
[first-run](first-run.md) gives, never press, never invent one, and keep it with
`stride tell <run|ride|row|swim> <effort|none> [--date=YYYY-MM-DD] [--open-water] --json` (or setup's `<sport>_effort=`
keys on a first run). The relations: a run of 1.5 km to a half marathon, at least 3.5 minutes, carried to an hour by
Riegel's equation, the one a `5k` or `3k` test reads; a ride's 20-minute average × 0.95 or an hour's average as it is;
an erg piece of 20 minutes or more through Concept2's watts × 0.95, cycling's factor, for which no rowing study was
found, or the monitor's average watts × 0.95; a swim's all-out 400 and 200 through critical swim speed, by the rules a
`css` test passes. `--date` is the day the effort was made; `--open-water` puts a swim's times on the open-water swims.
`none` keeps a sport declined, and setup asks no more. `stride untell <sport> --json` forgets one. Refusals:
`bad_effort` (words in no sport's form), `effort_out_of_range` (outside the relation's range, with the reason in
`error.message`), `effort_implausible` (past a world record, or a 200 no faster per length than the 400), `bad_sport`,
`bad_date`, `told_effort_not_found`.

What a told effort scores, and when it stops:

- It fills sessions of its population that neither a marked test nor a derivation heart rate judged sets, from 60 days
  before its date to 90 days after. A test or a judged derivation always wins, higher or lower.
- It outranks an unjudged derivation (source `unjudged`): one whose 60 days hold bests heart rate judged none of, as an
  athlete with no strap who trains easy has, on power (rides, erg rows, rows on the water) and on pace through the runs'
  contrast; never on swims. The unjudged one wins only when it stands above the told threshold.
- The first session of its population on or after its date that proves more retires it for good: one scored against a
  test or a judged derivation, faster or slower, or an unjudged derivation above the told threshold. It does not come
  back when the derivation lapses.
- Every surface names its source `self_reported` (`summary.ftp.source`, `zones.source`, `power-curve`'s `ftp_source`,
  `pace-curve`'s `threshold_source`, threshold rows with `told_effort`, `told_relation`, `told_date`), `activity` names
  the `threshold_source` its load was scored against, and a load it scored reads medium confidence, not high.
- An athlete who told nothing keeps an unjudged threshold, and every one of those surfaces names it `unjudged`; a load
  it scored reads medium confidence; a threshold row's `next` says what settles it (heart rate on one hard session, a
  marked test, or a best effort told to stride). Setup still asks for an effort in that sport. Say the number may stand
  on easy sessions, offer those three, and never call it measured. A session split against an unjudged threshold, an FTP
  or a threshold pace alike, has no known easy, moderate or hard time (`split_unjudged`), is no hard session and no
  steady one, and every share leaves it out; hard-day counts beside it are a floor (`hard_days.unjudged_d28`). Tell the
  athlete in plain words, naming the sport: stride knows of no hard effort in that sport (`split_unjudged_sports`) to
  compare those sessions with, though it may know of hard efforts in another; one recent best effort told to stride
  settles the last two months, heart rate on one hard session the two months after it. `doctor` marks the THRESHOLDS
  item `reason_code: unjudged` and the area `check`.
- Remembered efforts err optimistic, which sets the threshold too high and scores sessions low; on a rower's remembered
  time the watts formula triples the error. `doctor`'s THRESHOLDS area checks it: `told_exceeded` (a session harder than
  it allows: the told number is too low, or the athlete got fitter), `told_above_effort` (sessions the heart rate calls
  hard sat under its easy line: it is likely too high), `told_unjudged` (no heart rate to check it), and for 28 days
  after it is replaced `told_retired`, with the measured threshold, the difference and how many sessions it scored. On
  the first two, say what doctor measured and offer a test or telling a recent effort again; never adjust it yourself.

**Settings.** Every curve, best, efficiency and durability reading is keyed by (sport, setting): a ride outdoor or
indoor, a run outdoor or on a treadmill (a VirtualRun is a treadmill run), a row on an erg or on the water, a swim in a
pool or in open water. Name the setting after the sport: `stride pace-curve 30 Run treadmill --json`,
`stride power-curve 90 Ride indoor --json`; `setting` in the payload says which every block read. Only pace thresholds
split by setting: running and swimming have a row per pace population in `doctor` (`running` is road runs alone,
`treadmill running` holds treadmill and virtual runs, `trail running` and `open water swimming` their own), the same
populations every session is scored against. A session whose population has no threshold scores from its heart rate, and
only one without heart rate is scored against the other setting's threshold, `rtss_cross_setting`, a low-confidence
approximation. A row with `reason_code` `other_setting`, or a curve with a `split_note`, means the window's sessions
were all at the other setting: say so and read that curve, rather than telling the athlete they stopped training. An
indoor ride and a row on the water store no speed best. Power has one FTP per sport indoors and out; `ftp_setting` says
where the sessions behind it were recorded, which is worth naming, since riders usually hold more power outdoors.
