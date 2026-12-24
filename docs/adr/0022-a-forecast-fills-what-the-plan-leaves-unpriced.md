# 0022. a forecast fills what the plan leaves unpriced, from the athlete's own history

Accepted 2026-11-26. Amends ADR 0009 and ADR 0010 for projected days only, and the "never invents a load" sentence of
ADR 0019's 2026-11-05 amendment. Recorded days are untouched.

## Context

A projection walks fitness and fatigue forward over the open plan. Until now a day added load only when a session on it
carried a target its inputs could price. A session written as prose alone, and every day the plan left empty, added
nothing.

Coaches often write plans in prose. One athlete's coach wrote 32 daily sessions with no target at all. The projection
read that month as 32 days of rest: fitness fell from 36.8 to 17.2, fatigue fell to 0.3 and form rose to +16.9, for an
athlete who planned to train every day. Each number followed from its inputs, and the picture was still false. Leaving a
day out of the walk does not leave its load unknown: the walk reads the day as zero. That zero is itself an invented
value, and the board drew it as the most likely future.

## Decision

1. **Every projected day has a load and says where the load came from.** A projected day is a day after the baseline,
   the last computed day. The day's `load_source` is one of these:
   - `target`: an open session whose target its inputs price, exactly as ADR 0019 prices it.
   - `rest`: an open session typed `rest` with no target that prices. The day adds zero, because zero is what a rest day
     is.
   - `estimate`: an open session that has no target, or has one its inputs cannot price (no FTP, no zones, no threshold
     pace). The load comes from the athlete's own history, by the rule in 2.
   - `habit`: a day with no open session. The load is the athlete's recent daily average, by the rule in 3.
   - `none`: the history the rule needs is missing, or a hypothetical plan's target cannot be priced. The day adds zero
     and its `load_known` is false. This is the only source that is not a load.

   The engine allows one open session per date, so a day has at most one session in a recorded plan. A hypothetical plan
   can name a date twice. That day's load is the sum of the sessions that carry one, and its source is the least certain
   of theirs, in the order estimate, target, rest. When another session on it carries nothing, its `load_known` is
   false. The day reads `none`, with load 0, only when no session on it carries a load.

2. **The estimate is the athlete's median load per hour, times the session's duration.** The engine reads the scored
   sessions that started in the 90 days ending on the baseline day. Each one gives a load per hour, which is its load
   over its moving time. Three groups are tried in order, and the first group that holds at least three sessions is
   used:
   - the sessions that completed a planned session of the same type, compared without case;
   - the sessions of the first sport named by a word of the session's type, then of its detail;
   - every session.

   The duration is the target's own work time when the session has a target with one: its reps times its rep time, or
   for a distance rep the time its pace takes over the distance, as ADR 0019 prices one. Otherwise it is the median
   moving time of the chosen group. When no group holds three sessions, the day is `none`. No generic default stands in.

3. **The habit is the mean daily load of the 28 days ending on the baseline day.** A rest day in that span counts as
   zero, as it does in the fitness numbers. With no computed day in the span, the day is `none`.

4. **The labels are data.** Each series row carries its `load_source`. The payload counts the days of each source in
   `load_sources`, and `events` gives each event the same counts. The human screens and the window state the mix in
   words, for example "12 from targets, 20 estimated from your history". A projection that mixes sources always says so.
   `unprojected` still lists every session its target could not price, and `sessions_projected` still counts the ones it
   could. Two fields of `project` change meaning:
   - `series[].load_known` was false on any day that held a session its target could not price. It is now false only on
     a day that holds a session with nothing to estimate from, because every other such session now carries an estimate.
   - `series` ran from the day after the baseline to the plan's last day, or to `target_date` when the plan reached past
     it. It now always runs to `target_date`, because the days after the plan carry the recent daily average instead of
     nothing.

5. **A hypothetical plan is projected as written.** The caller states the whole plan (ADR 0010), so a day the plan does
   not name is a `rest` day of that plan. A target its inputs cannot price is `none`. Nothing in a hypothetical plan is
   estimated, so a caller comparing two tapers compares only what the caller wrote.

6. **The board draws the projection over the written plan only.** The window walks the projection to the later of the
   plan's last day and the next event. The plot draws that walk from its first day through the plan's last open session,
   rest sessions included, and never past it. A day inside that span with no session carries the recent daily average,
   as the engine walks it. Past the plan every day carries that same average, so the lines settle into flat lines that
   say nothing the event tile does not; `stride project` keeps those days, where they answer what happens if the athlete
   keeps training as before. The plot also draws no more than 7 projected days for every 30 the range shows (7 on 30
   days, 14 on 60, 21 on 90), whichever ends first. Days share the width evenly, so the forecast never takes more than
   its cap in days, and a series that fills its range keeps at least four fifths of the plot's width; a shorter series
   keeps less. With no session planned ahead the plot draws no forecast, and its key says that the chart draws none
   without a plan, which stays true beside an event tile projecting from recent training. When a plan exists but its
   projection cannot be read, the key says the forecast could not be worked out rather than that no plan exists. A
   projected day gets a hollow load bar only when a planned session carries its load, from a target or an estimate: a
   day with no session has no planned session to draw. The key counts the days the plot draws, and the check line under
   it (7) keeps its own distance, the same on every range, whatever the plot draws. The event tile always states fitness
   and form on the next event's own date, from the engine's projection to that date with the recent daily average
   included, and how many of its days were estimated, however far past the plot the event lies.

7. **The forecast states how close it has been.** For each of the last 8 weeks, counted back from the last recorded day,
   the engine rebuilds what it knew at the end of that week's Sunday and projects from there with the same walk, and
   compares fitness, fatigue and form 7, 14 and 28 days out with what `daily_load` recorded on those days. The errors
   are forecast minus recorded: their mean size, their mean, and the largest of the 8. Beside them stands the error of
   the forecast that changes nothing, the baseline day's recorded value held to the day checked, so a reader can see
   whether the forecast did better than assuming no change. The check also counts the checked days by where their loads
   came from, so it is visible how much of it measures the plan and how much the recent average. All of it is arithmetic
   and carries no verdict (ADR 0012). `project` and `doctor` carry it as `forecast_check`, and `project`, `doctor` and
   the board's key print one line from it, for example "8 weeks to 11-08, 2 weeks out: fitness forecast off by 2.1 on
   average, 2.1 if fitness stayed put". The line names the newest checked week, because on a database not analyzed
   lately those weeks are old, and it speaks for fitness only: form's errors are larger, and `project` prints them in
   its rows. A distance the record cannot check for all 8 weeks says there is too little history and gives no number. A
   check that cannot read its rows says so and why, and the projection it accompanies is unaffected.

   What the engine knew on a past day is rebuilt from what is stored:
   - the recorded days and the scored sessions up to that day;
   - the plan as it stood: every planned session whose creation day is on or before that day and whose date is after it,
     whatever became of it since, done and skipped sessions alike, since sessions are never deleted. A date written more
     than once keeps its latest session, the one the rule of one open session per day leaves open.

   The rebuilt plan has limits it cannot see past. A session skipped before the day it was rebuilt for still counts as
   planned, because no skip time is stored. Changing a planned session with `plan add` rewrites it and its creation
   time, so the older version is lost and the session joins the plan only from the day it was changed. `relabel` changes
   a session's type and detail and keeps its creation time, so a later relabel shows through to the past: the session is
   estimated from the group of its new type, and a past session that completed it joins that group. A session written on
   or after its own day is never part of a past plan; on the copy measured below that is 24 of 154 sessions, and 86 of
   the 154 were written before some Sunday that precedes them. Creation times are UTC, and a session with no readable
   creation time is left out. Targets are priced with today's thresholds and zones, and past sessions keep today's
   scores, because neither is stored as it stood; whether the period FTP that scored a past session read data from after
   the rebuilt day was not checked.

## Consequences

ADR 0009 says the engine never invents a value. A measured day still never gets an estimate. A projected day's load is a
forecast by definition. It comes from a stated rule over the athlete's own records and is labeled with that rule's name,
so it follows ADR 0009 the way a `_known` flag does: the reader can always tell the estimate from the measurement.

ADR 0010 allows arithmetic over a stated plan and its named inputs. The athlete's history is now one of those inputs.
The engine still never chooses, ranks or adjusts a plan, and the estimate does not depend on the athlete's goal. A coach
who wants a day to count as rest writes a `rest` session for it, because an empty day is read as an ordinary recent day.

A target still gives the most exact forecast. The skill tells coaches to give each session at least a session rating
target.

A plan written mostly in prose now draws the athlete's usual training rather than a decline to zero. Its numbers are
only as good as the history behind them, and the mix shown beside them says how much of the plan that is.

## Evidence for the settings

Measured 2026-12-02 on a copy of one athlete's database: 1,814 recorded days, 817 scored sessions and 154 planned
sessions written from 2026-07-26 on. The check was run at every week's end from the 43rd recorded day on, 253 weeks,
over each candidate setting: an estimate window of 28, 56 or 90 days, a median or a mean, and a habit window of 14, 28
or 56 days. Errors are fitness (CTL) forecast minus recorded.

Consecutive weeks share most of their forecast days, so their errors are not independent: the lag-1 autocorrelation of
the weekly differences between two settings reaches 0.7. Each interval below is two standard errors, the wider of a
Newey-West estimate (Bartlett weights, a lag of two weeks for each week ahead: 2, 4 and 8 weeks at 7, 14 and 28 days)
and the naive one that treats the weeks as independent. On few weeks the Newey-West estimate can come out narrower than
the naive one, which is why the wider is quoted. "Change" is the mean change in each week's error size against the
chosen settings.

| setting (estimate, average, habit) | 7 days: mean size | 14 days: mean size | 14 days: change | 28 days: change |
| ---------------------------------- | ----------------- | ------------------ | --------------- | --------------- |
| 90, median, 28 (chosen)            | 1.69              | 2.87               | 0               | 0               |
| 28, median, 14                     | 1.59              | 2.80               | -0.07 ± 0.28    | -0.07 ± 0.49    |
| 90, mean, 28                       | 1.68              | 2.87               | 0.00 ± 0.02     | -0.02 ± 0.02    |
| 28, mean, 28                       | 1.68              | 2.86               | 0.00 ± 0.02     | -0.02 ± 0.02    |
| 90, median, 56                     | 1.94              | 3.26               | +0.39 ± 0.31    | +0.64 ± 0.61    |

No candidate is better than the chosen settings beyond its noise over the whole history, so the settings stay as
decisions 2 and 3 state them. That is an absence of evidence to change them, not evidence that they are best. Over the
whole history a 56-day habit's error is larger beyond its noise, but that lies in the first half of the history (bases
before 2024-07-01: +0.70 ± 0.48 at 14 days, +1.23 ± 0.88 at 28 days) and not in the second (+0.07 ± 0.34, +0.04 ± 0.72),
and the 14-day habit's change flips sign between the halves (-0.31 then +0.17 at 14 days). Over the whole history taken
every 8th week, where forecasts do not overlap, no change is beyond two standard errors.

The sweep cannot settle the estimate's window or its average. At 14 days 98.1% of the forecast days it checks are habit
days, 1.2% estimated sessions and 0.3% targets. Since the plan began the share of estimated days is larger (42 of 238 at
14 days, against 171 habit days), but those 42 days lie in 17 overlapping weeks. There a mean average with the 28-day
habit reads lower errors at 28 days, beyond two standard errors (-0.28 ± 0.24, -0.30 ± 0.26 and -0.25 ± 0.24 with a 28-,
56- and 90-day estimate window, over 15 weeks), but not at 14 days (-0.04 ± 0.37, +0.05 ± 0.32 and +0.05 ± 0.28) nor on
non-overlapping weeks (-0.21 ± 0.42, -0.18 ± 0.35 and -0.18 ± 0.35 at 28 days).

The forecast against no change: over all weeks the forecast's mean fitness error is 2.87 at 14 days against 3.30 for
holding fitness where it was, a difference of -0.43 ± 0.32. Over the second half it is 3.00 against 3.16 (-0.16 ± 0.35),
and over the 8 weeks the check reports on this copy it is 1.8 against 1.7: there the forecast did no better than
assuming no change.

Since the plan began the forecast reads fitness low: a mean error of -1.24 ± 1.13 at 14 days and -2.43 ± 1.64 at 28
days. The rebuilt plan is not the cause. With every planned session treated as known from the start the mean is -1.24 ±
0.78 at 14 days, and with no plan at all it is -0.99 ± 1.14, within noise of the forecast with the plan. Over the same
weeks holding fitness unchanged reads it low by -2.51 at 14 days, so fitness was rising. The likely mechanism, which
this measurement does not test, is that a forecast filling most days with the mean load of the 28 days before it trails
a rising load.

On the same copy the check costs the `project` command about 20 ms.
