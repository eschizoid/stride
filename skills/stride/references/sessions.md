# Reading a session

`stride activity <id> --json` is one session in depth. Find ids with `stride activities [N] [sport] --json`.

- **How it was scored:** `load_model` names the rung of the load ladder (SKILL.md, Load and time). `load` is the load on
  that rung, not always power-based TSS.
- **How hard it was:** `hard_s` and the easy, moderate and hard split come from heart-rate zones when the session has a
  usable heart-rate stream, and from power or pace against a threshold only without one (ADR 0025), so a ride hard by
  power with heart rate in Z2 counts as easy. `hard_known: false` (on `activities` and `plan`) means the session holds
  neither, and its `hard_s` of 0 is no reading. `split_unjudged: true` (on `activity`, `activities` and `plan`) means
  its split was read against a threshold (an FTP or a threshold pace) heart rate judged none of the bests behind, which
  may be the easy output it came from: how hard the session was is not known, `hard_known` is false and
  `power_intensity` reads 0. Never call it easy or hard. The zone seconds `z1_s..z5_s` are heart rate only.
  `hard_by_power_s` and `power_intensity` give the power split on its own (0 without power or a threshold),
  `power_bests` the best 1, 3, 5 and 20 minutes, and `pace_bests` the 5-, 10- and 20-minute pace bests, each with the
  moving seconds it covers. With `between_samples` true they were read between a sparse recording's samples (a watch in
  Smart recording mode): each speed is measured, over a span a little past its window; `reason_code` `too_sparse` means
  samples too far apart for any best.
- **Two heart rates:** `avg_hr` is what the device reported, and `avg_hr_scored` what the engine scores with: the
  stream's in-band mean when a usable stream exists. Quote `avg_hr`, reason from `avg_hr_scored`. Samples outside 35 to
  220 bpm are dropped. A dead strap on a strength session leaves near-zero load, which means no data, not no effort.
- **Durability:** `decoupling_pct` with `decoupling_known` and `decoupling_signal` (`power`, `pace` grade-adjusted, or
  `speed`, which is unreliable on hills). Lower is better, and it means something only on steady sessions.
- **Structure:** `interval_summary` (for example "3×[12:00 @ 230W / 4:00 easy]"), `segments` per rep, `hr_drift` with
  `hr_drift_known`, and `detection_attempted` (false means no power or pace signal to look at, not "no structure"). A
  pool swim with stored laps reports its laps as segments, with `pool_length_m` and `rests_from`. Whether the structure
  matches the prescription is your judgment.
- **Cadence:** `cadence` is a ride's crank revolutions, a row's strokes or a run's steps a minute while moving
  (`unit_code` `rpm`, `strokes_per_min`, `steps_per_min`), the mean over the seconds that read above zero, so coasting,
  pauses and the rests between pieces are left out. Each segment carries its own `cadence` with `cadence_known`, over
  every second to the next segment's start, and a row whose watts are a meter's carries `work_per_stroke_j`, the joules
  a stroke, for the session and each segment. Quote a rate only with its flag true. Without one, `reason_code` says only
  what stride's copy shows: `no_cadence_stored` means its stored streams hold none, which a ride without a sensor gives
  and so do streams fetched before cadence was asked for, so it says nothing of the session; `no_reading` means every
  reading is 0; `unreadable` means stride's copy of the recording does not decode; `no_streams` means no streams are
  stored for it yet; `not_read` means a sport whose cadence is not read, anything but a ride, a row or a run. Read a
  rate against the athlete's own sessions of the same kind, never against a number from elsewhere: a block that holds
  its watts at a lower rate rode or rowed it in a bigger gear or a longer stroke. The window shows the same rates in the
  same words on the session's trace.
- **Working and resting:** `work` reads the session as working and resting stretches: `working_pct` give or take
  `err_pct`, `working_s` of `working_s + resting_s`, `longest_s` (the longest continuous working stretch), and the
  working stretches' `speed_mps`, `watts` and `hr`, each with its `_known` flag, and `per_beat` (`per_beat_lens`
  `power`: watts a beat, `speed`: metres a beat). `basis` names the one signal it was read by; `read: false` with
  `reason_code` (`not_read`: a sport this reader does not read; `no_streams`: no stream stored yet; `no_signal`: no
  stream of the signal its sport is read by; `too_sparse`: samples too far apart) means it could not be read, and
  `share_known: false` (`uncertain_speed`: one pace between walking and jogging with no cadence; `too_coarse`: samples
  too far apart, `spacing_s`) means the share is not told: never quote a share then. A ride coasting on the move counts
  as working. A walk or a hike (`basis` `moving`) is work while moving and rest while stopped; an open-water swim
  (`gps`) is work while it gains distance, and a fix lost under water is not a rest, only a stop is. For a beginner this
  is the progress to name: a larger share running, a longer continuous run, more speed or watts a beat in the working
  stretches. A run/walk's running stretches are its `segments`. The window shows the same line in the same words on the
  session's trace, and its career view gives each sport and place with told shares a page (its `work share` segment) of
  each session's share and longest continuous stretch over time, so put the trace on the session you discuss
  (window.md).
- **W′ balance:** how deep the session went into the capacity above critical power (`min_j`, normalise by
  `w_prime_used`) and what came back by its end (`end_j`), by Skiba's model against the CP fit of the 90 days before it.
  Quote it only when `known: true`; otherwise relay `reason` and quote no number. `model_exceeded: true` means the
  session did more work above CP than the fit's W′ holds, so the fit does not describe it: say the fit is too small,
  never that the athlete dug past empty. `fit_status` other than `fitted` means no fit stood before it, and
  `no_hard_effort` means the 90 days before held too few all-out efforts to fit (`fit_reason`).
- **Against their own history:** `baselines` per metric (`ef`, `np`, `decoupling`) with `percentile`. High is good for
  `ef` and `np`, low for `decoupling`; weigh it by `sample_count`.
- **Splits** are per-kilometre rows in SI; `elapsed_s` is wall time, so a stop sits inside its split.
  `streams_unreadable: true` means the session's zeros are corrupt data.

For a planned session, `stride complete` returns the execution against the target's own signal: `exec_known`, and when
false `exec_reason_code` (`no_target`, `no_power_intervals`, `no_hr_stream`, `no_hr_zones`, `pace_unit_mismatch`,
`no_distance`, `no_rating`). For a pace target, `pace_pct` above 100 means faster than the target. To compare whole
repeated sessions use `progress`; to compare the same interval shape rep by rep use `stride reps [date] --json`.
