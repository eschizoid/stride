# Planning

Contents: writing a day, Targets, The sport's own fitness, Weather, Events and projection, and The beginner path.

Read `stride plan --json` before proposing anything. Its `plan_history_28d` and `adherence_28d` say what was planned and
what happened, so a plan is never a fresh guess, and its `weather` covers the days you are about to plan.

Write each day with `stride plan add <YYYY-MM-DD> <type> "<detail>" "<rationale>" ["<target>"] --json`.

- `type` is the intent, not the sport: `vo2max`, `threshold`, `endurance`, `recovery`, `strength` or `rest`. Put the
  sport and the workout in `detail`, written for the athlete, and your reason in `rationale`.
- Adding a session on a date that already has an open one revises it in place and replaces the whole prescription. Never
  `skip` to re-plan. For a swapped day, change the label with
  `stride relabel <id> <type> "<detail>" ["<rationale>"] --json`.
- Plan every day you are planning, rest days included as `rest` sessions. A day with no session is projected as an
  ordinary recent day.

**Targets.** Give every non-rest session a target. The target is a strict literal `<reps>x<rep>@<signal>`, stored beside
the prose and used to price the session:

- power `3x12:00@230W` (rep `mm:ss`, at least 0:30; 1 to 2500 W)
- heart-rate band `1x60:00@HR125-147` (35 to 220 bpm, floor below cap)
- heart-rate zone `1x90:00@Z2` (zones 1 to 5 of the athlete's configured zones)
- pace `5x4:00@4:10/km`, `3x10:00@6:45/mi`, `10x100m@1:40/100m`, `6x500m@1:55/500m` (/km and /mi for run, walk and hike;
  /100m for swim; /500m for rowing)
- session rating `1x45:00@RPE6` (1 to 10, any sport)

Reps run 1 to 99; a non-power rep may be `h:mm:ss`, and only a pace rep may be a distance (`<n>m`, `<n>km`). A malformed
target is `bad_target`.

Choose the target by the signal the athlete actually has:

| The athlete has                                        | Use             | Check first                                                                               |
| ------------------------------------------------------ | --------------- | ----------------------------------------------------------------------------------------- |
| A power meter and a threshold for that sport           | power           | `summary.ftp.estimated_ftp_w` (rides) or `ftp_w` from `power-curve 60 <sport>` is above 0 |
| A run, row or swim threshold pace                      | pace            | `threshold_speed` from `pace-curve 60 <sport>` is above 0                                 |
| Heart rate and configured zones                        | zone or HR band | `summary.hr_zones` is set                                                                 |
| Nothing measured, or a strength, yoga or skill session | rating          | always available                                                                          |

A power target without a threshold is not priced (`no_ftp`), nor is a pace target without a threshold pace
(`no_threshold_pace`). Run `stride project <date> --json` after writing a plan; each session in its `unprojected` list
carries the reason it added no load of its own.

**The sport's own fitness and fatigue.** Before prescribing a session in a sport, read that sport's row in
`summary.family_fitness` (`{family, ctl, atl, last_date}`): the same 42-day and 7-day load averages as `ctl` and `atl`,
walked over that family's own load alone. `ctl` adds every sport together, so a large riding base can hide a small
running one; size a run's volume and intensity from the running fitness, not the total, and say which sport the recent
fatigue comes from. A family missing from the list has carried no load in 90 days, so a session in it is a return to
that sport; those families are summed in `earlier_sports`, and the families and it add up to the totals. Form stays
overall: read it from `tsb` alone, and never subtract a family's fatigue from its fitness and call it that sport's form.
It is only that sport's share of the total and says nothing of how ready the athlete is for the sport, since fatigue is
of the whole body. No published conversion between sports' loads exists, so never weight one family's fitness into
another's.

**Weather.** Read the flags before the numbers: `stale: true` means the forecast was fetched more than a day ago, and
`matches_config: false` that it was fetched for another place or timezone, so say how old it is or refresh it with
`stride weather --json`. Before each `plan add` on a date the forecast covers, read that day in `weather.days[]`. Move
an outdoor long session off a thunderstorm, strong gusts or heavy rain, or take it indoors; put intervals in heavy rain
indoors; in heat (a high `feels_max_c`) make the session shorter, easier and earlier, with a reminder to drink. Name the
day's numbers in `rationale` ("Sat 90% rain, 31 km/h gusts: moved to Sun"). `forecast_known: false` is unknown weather,
not good weather. Values are SI (m/s times 3.6 is km/h); convert to the athlete's units when you speak. Weather never
changes a load or a target's numbers. With `weather.place_known: false`, offer once to set the athlete's town.

**Events and projection.** `stride event add <YYYY-MM-DD> "<name>" --json` records a race; `stride events --json`
projects fitness, fatigue and form onto each event over the open plan. For a running race,
`stride pace-curve 90 Run --json` lists the athlete's fastest time at each race distance and a Riegel range for a
distance near a hard one (`race_predictions`); a goal time outside that range is a conversation, and with no range
(`race_reason_code`) say why rather than guess one. `stride project <date> ["<date>=<target>,..."] --json` walks the
recorded plan, or a hypothetical one you pass, which is never stored. Compare tapers by calling once per candidate:
Stride never solves for a plan, that is your call. Read a projection with its `forecast_check` beside it, which says how
close past forecasts came; when `fitness_mae` is not below `fitness_unchanged_mae`, the forecast did no better than
assuming nothing changes. Each projected day names where its load came from (`load_sources` counts them): `target`
(priced by its target), `estimate` (a session no target prices, estimated from the athlete's own similar sessions),
`habit` (a day with no session, at the mean daily load of the last 28 days), `rest` (a rest session) and `none` (too
little history to estimate). A projection made mostly of `habit` days says more about recent training than about the
plan.

## The beginner path

An athlete who never trains hard has no derived threshold ([thresholds](thresholds.md)), so power and pace targets are
not priced, and every session is scored by heart rate, or without a strap by a rating or Strava's relative effort. This
is correct, not a fault. Recognise it: `summary.hard_days.d28` is 0, the threshold checks in the table above read 0, and
most recent `load_model` values are `hr_zones` or `hr_avg`.

- **Targets:** heart-rate zones (`1x40:00@Z2`) or a rating (`1x30:00@RPE3`). Both are priced, so projections and the
  form board work.
- **Build easy volume first.** Grow time on feet or in the saddle gradually and keep most sessions easy. Add harder work
  only when the athlete trains consistently and wants it.
- **Show progress Stride can measure without a threshold.** `stride progress --json` compares repeated sessions by speed
  per heartbeat (the `speed_hr` lens) or watts per heartbeat (`ef`). On a steady session of an hour or more,
  `decoupling_pct` in `stride activity <id> --json` shows durability: a drift of +5% or less is solid. Its
  `baselines.ef` compares one session with the athlete's prior 90 days.
- **Check the zones.** Compare `summary.hr_zones` with the highest heart rates the athlete really reaches (`max_hr` in
  `stride activity <id> --json` on their hardest sessions). Zones from a guessed maximum can be wrong either way: set
  too high, no session ever reads hard; set too low, easy sessions read hard.
- **Suggest a test when they are ready:** consistent for several weeks, long easy sessions with low drift, and willing
  to go all out once. Write it as a session with a rating target, which is priced without a threshold, and say in
  `detail` that it is a test:
  `stride plan add <date> threshold "Run: 15 min easy warm-up, then 5 km all out, then easy cool-down" "First test, to set a threshold pace" "1x25:00@RPE9" --json`.
  After the athlete does it, complete the session, then mark the activity (`stride mark <activity_id> 5k --json`,
  [thresholds](thresholds.md)). Pace targets for runs are priced from then on, for the 90 days the test is in force.
