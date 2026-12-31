# Missing or wrong numbers

Contents: the five diagnosis steps, Why a threshold is absent, What easy training shows, and the common causes with what
to tell the athlete.

Diagnose before you coach around a number. `doctor` and `summary` name why a threshold is absent (below); work down this
list and stop at the first step that explains what the reason means.

1. **`stride doctor --json`** reads the whole dataset:
   - thresholds: `ftp_derived_sports` counts the power populations with a session scored against an FTP anywhere in the
     history, so a threshold lost recently still counts; `ftp_setting` describes the ride family's FTP only.
   - scoring: `scored_by` counts sessions per `load_model`, and `coverage` counts every session of the history and its
     `moving_time` (seconds) by confidence tier, in `total` and per sport family in `families`, the unscored ones
     included. High is measured power, or pace on a run, a row or a swim (`erg_pace` included), against a threshold
     neither told nor unjudged; medium is heart rate, a rating, or power or pace against a told or an unjudged
     threshold; low is relative effort, the athlete's own median (`imputed`), a strength session's heart rate alone
     (`hr_strength`) or scaled by the athlete's ratings (`calibrated_hr`), an erg's watts read on another scale
     (`erg_unverified`), pace against the other setting's threshold (`rtss_cross_setting`) or pace on any other sport;
     none is unscored. Read `unscored.moving_time` against `moving_time` before trusting fitness built from a history of
     long sessions with no load, since a load share cannot see a session that carries none. `estimated` is the part of
     `low` the fill scored at the athlete's median; those sessions are scored, not unscored. `runs_without_threshold`
     and `swims_without_css` count the unscored runs and swims that have pace and lack a threshold pace, anything else
     to score on and the 5 measured sessions of their sport in 90 days the fill reads; a rating scores each on
     session-RPE (`stride rate <id> <1-10>`), and an effort is told truly on its own day, so ask about the sessions
     `summary.ask_effort` lists and leave older ones unscored rather than read their pace against a guessed threshold.
     The SCORING area names each group of unscored sessions as an item whose `reason_code` is the reason `activity`
     gives (`too_few_measured`, `no_css`, `no_threshold_pace`, `no_signal`), with the sports it holds and what scores
     one. `too_few_measured` is a session with nothing the ladder reads, a swim or a run with no threshold pace
     included, whose 90 days before it hold fewer than 5 measured sessions of its sport to fill its load from; a rating
     scores it and counts as measured. An item with `reason_code` `imputed` counts the sessions the fill scored at the
     athlete's median: their load is an estimate, which a rating replaces, and for a swim or a run a threshold pace. The
     `ratings` item says whether unrated lifts are scaled by the athlete's ratings (`calibrated_hr`) or scored on heart
     rate alone (`hr_strength`), which is what an athlete who has rated none gets. The `workouts` item says whether
     Workouts with no recorded sets count in the easy/moderate/hard split or, with `workout_is_lifting` on, are read as
     lifting and left out of it.
   - load model: `rung_ratios.families` gives, per sport family, the heart-rate, relative-effort and rating load as a
     share of power or pace load (`ratio`) on the sessions scored on power or pace that carry the other signal too, with
     `sessions` counting them; a ratio is `known` only from `min_sessions` such sessions, else `reason_code` is
     `too_few_sessions`, and `known` false at the top means too few sessions carry two signals to read any. A ratio
     above 1 means that signal scores a session higher than its power or pace would, so a session scored on that signal
     alone (`hr_zones`, `session_rpe`, `relative_effort`) carries that much more load than a measured one. Read it as a
     property of the load model when comparing sessions scored on different signals; it is not a fitness marker, and
     stride never rescales a signal by it.
   - zones: `zones_set` says whether global zones exist and `sport_zone_overrides` counts per-sport zone keys.
     `global_zones.families` lists the families that share one set of global zones, each with `refused` (sessions left
     without a threshold by the evidence rule) and `keys` (the exact per-sport keys still unset).
   - signals: `with_hr`, `with_power` (measured), `with_estimated_power` (Strava's estimate, never scored as power),
     `hr_missing_streak` (recent endurance sessions in a row without usable heart rate), `junk_filtered_pct_30d` (the
     share of heart rate and power samples dropped as out of range).
   - data still owed: `pending_streams`, `pending_laps`, `streams_retry_capped`, `laps_retry_capped`, `unanalyzed`,
     `awaiting_metrics` (with `awaiting_metrics_known` and `config_error`).
   - Strava's fields: `strava_fields` counts the activities carrying Strava's indoor flag (`trainer`), power-meter flag
     (`device_watts`) and workout type, which come from the activity list, and the moving, grade and cadence streams.
     Scoring reads the indoor flag: an indoor session's speed stays out of the outdoor speed bests and thresholds
     (treadmill runs keep their own setting, `treadmill`), and a session without the flag counts as outdoors. A
     `trainer` count well below `activities` means activities listed before Stride stored the flag, so an unflagged
     treadmill run can shape the road threshold pace. `stride sync --all` re-lists every activity and fills the flag and
     workout type; the three streams fill only for streams fetched from now on.
   - the day boundary: `time_ok` and `timezone_known`.
2. **For one sport's threshold**, read `ftp_w` from `stride power-curve 60 <sport> --json` or `threshold_speed` from
   `stride pace-curve 60 <sport> --json`. Empty `points` with `estimated_sessions` above 0 means estimated power only
   (no power meter). Empty `points` for a pace sport means no session carried a usable speed best: indoor sessions, or
   samples too far apart (below).
3. **Check the evidence.** `stride activities 30 <sport> --json` lists recent sessions with their zone seconds. A
   session with under five minutes in Z4 and Z5 together cannot be the hard session the rule needs. If none reaches Z4,
   the athlete trains easily or the zones are too high; compare `summary.hr_zones` with `max_hr` in
   `stride activity <id> --json`. A session recorded without a heart-rate strap has no zone seconds
   (`zones_known: false`; its easy and hard split comes from power or pace), and the rule treats it as unjudged, not as
   easy: a window holding only such sessions derives its threshold as if the rule did not exist.
4. **For one session**, `stride activity <id> --json`: `load_model`, `ftp_used`, the `_known` flags and
   `streams_unreadable`.
5. **When the commands do not explain it,** read the database read-only:
   `sqlite3 -cmd 'PRAGMA query_only=1' "<database_path>"`, with the path `doctor` names, which refuses every write and
   reads the write-ahead log, where `-readonly` cannot open the database once no other program holds it open. Useful
   columns, which are internal and may change: `activities.sport_type` and `sport_family` (a session whose family is
   empty or does not match its sport is a Stride bug), and in `activity_metrics` `load_model`, `ftp_used`,
   `threshold_pace_used` and `best_20min_z4_s`, the seconds of a session's best 20 minutes above its Z3 ceiling.

**Why a threshold is absent.** `doctor` and `summary` carry `thresholds`, one row per power population and pace family
trained in the 60 days, and `power-curve` and `pace-curve` carry the same reason for the named sport (`ftp_reason_code`,
`ftp_reason`, `ftp_next`; `threshold_reason_code`, `threshold_reason`, `threshold_next`). Read `reason_code`:
`none_hard` means every 20-minute best was easy by heart rate (the most any spent above Z3 is `max_z4_s`, against
`needed_s`), so tell the athlete their training never reached the hard zones and plan the test `next` names;
`no_hr_to_judge` means some bests had no heart rate; `no_hard_pace` means no run carried heart rate and the fastest 20
minutes stand less than 1.2 times above a quarter of them (`quartile_best`), as easy runs alone do, so plan a hard 20
minutes or the test `next` names; `one_best`, `no_best`, `pace_unreadable`, `too_sparse` (recordings whose samples lie
more than 30 s apart), `no_pace` and `no_power` are data gaps `next` says how to close, and `awaiting_streams` means a
`stride sync` is still owed; `no_sessions` means no session of the row's sport in the 60 days; `not_derived` means the
window holds what a threshold needs and none was derived, which no count explains: run `stride analyze --json`, and if
it stays, tell the athlete it comes from Stride, not from their training; `export_only` means the sessions came from a
Strava export with no Strava account connected (`exported` counts them; `doctor`'s `strava_connected` is false), so none
will ever hold a stream: never suggest a sync, and offer the told effort `next` names. `other_setting` means the row's
own setting holds no session while the other setting holds `other_setting_sessions` of them (running's row when every
run was on a treadmill, `treadmill running`'s when every run was outdoors, and swimming's likewise for pool and open
water): the athlete kept training, so read the other row. Swimming's pace row is critical swim speed, judged by its own
rules: `no_hr_to_judge` means no swim carries heart rate, `no_hard_400` that none holds a 400 m effort ending above Z3,
`one_best` that one does, `no_200` that no separate hard 200 m was swum, `one_pace` that the fastest 200 m is no faster
per metre than the fastest 400 m, `not_all_out` that the fastest 400 m is too slow beside the fastest 200 m for two
all-out swims (no swim's own pair passed either), and `past_record` a recording fault; `efforts_400`, `efforts_200`,
`best_400_s` and `best_200_s` hold the counts, and a set row names the pair it was read from in `pair_400_s`,
`pair_200_s` and `pair_same_session`. An erg's one threshold is its FTP, so rowing has a power row and no pace row.

**What easy training shows.** `markers.efficiency` compares power or speed per heartbeat on steady sessions of one sport
and setting (`setting`: indoor and outdoor are never pooled), the 90 days' earlier half against the later (`delta_pct`,
`since`); `markers.durability` is the heart-rate drift on the longest steady session whose two halves held the same
output within 5% (`output_change_pct`), `held` under 5%, both read after the session's first 10 minutes so a warm-up's
rising heart rate is not drift; a session whose second half was easier or harder is never read, since its drift would
measure the change of output. Both read rides, runs, rows and swims only; walks and hikes are not read, since a walk's
cost a metre follows its pace and grade more than the walker's fitness. With `known: false` each carries `reason_code`
and `reason`: `too_few` (efficiency: no sport holds two readable sessions in each half), `no_drift` and
`output_not_held` (durability), or, when no ride, run, row or swim carries heart rate and power or speed, the same cause
on both: `no_sessions` (nothing steady), `sport_not_read` (steady walks or hikes with heart rate and speed), `no_output`
(heart rate with no power or speed: an elliptical, a class, a lift), `no_hr`, or `split_unjudged` (every session of 20
minutes or more split against an unjudged threshold, so whether any was steady is not known). Relay the reason; it names
what gives the marker a reading. This drift can differ from the session's stored `decoupling_pct`, which covers the
whole session; `markers.work_share` is a beginner's progress, for an athlete who began the 90 days with no threshold in
the sport (none of the earlier half's sessions scored against an FTP or a threshold pace); a threshold set mid-window
keeps the line, every session read. In the sport trained with rests (run/walk, an erg with pauses) it gives the median
share of each session spent working, the earlier half against the later (`early_pct`, `late_pct`, `since`), and the
longest continuous working stretch in each half (`early_longest_s`, `late_longest_s`); with `known: false`,
`reason_code` says why (`threshold` names the date) and `next` names the sessions that would measure it, empty for
`threshold`, which no session measures. A run's `markers.efficiency` reads its running stretches alone, so less walking
is never read as running more efficiently. `markers.zone_check.finding` is `recorded_above_max` when zones built from a
maximum (an age formula, or one heart rate through setup) have been passed by the athlete's recorded maximum, and
`zone4_never_reached` when no session in 90 days reached zone 4, which the data cannot tell from an athlete who has not
trained hard: do not blame the zones for it. `measured` (zones from a marked test) and `unjudged` (zones set by hand)
are never judged against the recorded maximum. ZONES' zone-check item with `reason_code` `zones_unreadable` means the
config holds zones analyze cannot read: DATA's config item names the fix, so set that key again rather than proposing
new zones. `basis` says where the zones came from (`age_formula` is Tanaka's 208 - 0.7 x age, from config `age`).
`summary.easy_only` is true with endurance time, no hard session in 28 days and no threshold set: her missing zone 5
time is how she trains, not a gap, so never read it as one. `summary.zones_estimated` is true when heart rate split
sessions under zones from an age formula or one heart rate given at setup, read sport by sport as analyze split them;
`summary.zones_estimate.sports` names the sports whose boundary that is (`all` when every one; `partial` when only their
zone 2 ceiling came from the formula, the rest set by hand), since a sport with zones of its own set by hand is not an
estimate. The easy/moderate boundary is then an estimate for those sports, so a week just under 80% easy because of time
near the top of zone 3 is not a polarization problem until a `tt30` test measures the zones. `power-curve` and
`pace-curve` carry `bests_reading`, how hard the sessions behind each window's bests were (`bests_effort` holds the
counts): with `easy` the bests are easy riding, not a gain in what she can do, and with `hard_now_only` or
`hard_before_only` the two windows do not compare; in either case report `efficiency`, the named sport's power or speed
per heartbeat on steady sessions, the window against the window before. For an athlete who never trains hard, build easy
volume first and suggest the test only once `markers.durability.held` is true.

Common causes, and what to tell the athlete:

- **Only easy training.** No hard session in the window, so no derived threshold, and sessions score by heart rate,
  which is correct. Say so, coach with heart-rate or rating targets ([planning](planning.md)), and plan a test when they
  are ready.
- **Zones that do not fit.** A family whose hard sessions never reach Z4 under zones set from another sport, or from a
  guessed maximum. Fix it with a `tt30` test and `--apply-zones`, or, from a known threshold heart rate,
  `stride config set <key> <bpm>` for each key `doctor` lists; then `stride analyze --json`. A family with `refused` 0
  may be the one the global zones came from: ask before changing it.
- **Estimated power.** Strava's estimated watts never score, set a threshold or appear on a curve; the session scores by
  heart rate.
- **Samples too far apart.** A watch in a "smart" recording mode saves a point only when speed or direction changes, and
  Stride does not bridge long gaps, so such a run can yield no pace best. Suggest every-second recording.
- **Missing indoor flags.** A run threshold pace that looks too fast or too slow beside a low `strava_fields.trainer`
  count: treadmill speed may be in it. Run `stride sync --all --json` once, then read the threshold again.
- **Stale or unscored data.** Run `stride sync --json` or `stride analyze --json` as `doctor` indicates.
- **A Stride bug.** When the data looks right and the numbers still do not follow from it, say so plainly and offer to
  open an issue at `https://github.com/eschizoid/stride/issues` with the `doctor` output and what you found.
  `internal_error` and analyze's `converged: false` are always bugs.
