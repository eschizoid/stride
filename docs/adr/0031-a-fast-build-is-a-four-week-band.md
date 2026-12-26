# 0031. A fast build is fitness gained over four weeks, past a published band

Accepted 2026-12-23. Applies to the weeks tab's load mode in the window, the `weekly_ramp` view it reads, the fitness
ramp line of `stride summary`, and the band in `core/Load.roc` that both surfaces read.

## Context

The window's weeks tab draws each Monday week's change in fitness (CTL) and marked a week in the warning colour when
that one week gained more than 6. The limit had no stated source, and a single week is the wrong span for it. A week's
change answers to that week's load: one long week, an athlete's first week back from a break, or a week after a light
one all read as a large change, while the training that the published limits describe is a rise held for weeks.

The `ramp-high` fake athlete shows the fault. She rides about 58 a day. One week with a second ride on each riding day
gains 10.8 and was marked; her first two weeks back after twelve weeks off, riding her usual week, gain 10.5 and 6.2 and
were marked; and the four weeks of her build gain 8.0, 8.3, 9.0 and 9.3 and were marked. Only the build is a rise held
for weeks: over four weeks the spike averages 3.4 a week, the return at most 6.7, and the build 8.6.

`stride summary` already prints the four-week figure, `ramp_28d_avg`: fitness today less fitness 28 days before, over
four, the mean of four weekly changes (`Fitness.ramp_rates`). It printed it with no band.

The published guidance, all on TrainingPeaks, each read on its page:

- Andrew Coggan, "The Science of the TrainingPeaks Performance Manager": raising CTL "at a rate of >5-7 TSS/d/wk for
  four or more weeks" is something that "appears to frequently lead to illness and/or other symptoms of
  overreaching/overtraining". <https://www.trainingpeaks.com/learn/articles/the-science-of-the-performance-manager/>
- Joe Friel, "Why Ramp Rate is an Important Training Metric": "about 5 to 8 points per week is about right for most". He
  adds that the right rate depends on the athlete's usual load, age, experience and fitness, and that some, often elite,
  hold more than 10 a week for a long time.
  <https://www.trainingpeaks.com/learn/articles/why-ramp-rate-is-an-important-training-metric/>
- Andrew Simmons, "A Coach's Guide to ATL, CTL & TSB": "Very fit athletes can increase their CTL up to five-to-seven
  points a week". <https://www.trainingpeaks.com/coach-blog/a-coachs-guide-to-atl-ctl-tsb/>

These are coaches' working rules, not measured limits. Coggan's is the only one of the three that names a span and a
consequence. None gives a rate for a beginner or for an athlete coming back from a break.

## Decision

1. **The figure is the four-week average.** A week is judged by the fitness it and the three weeks before it gained,
   over four: fitness at the week's last day less fitness 28 days before, divided by four. It is the figure
   `stride summary` prints as `ramp_28d_avg`, read at each week's last day. The `weekly_ramp` view carries it as
   `ramp_4wk`, so the window and any other reader take it from one definition (ADR 0017); `Fitness.ramp_rates` is the
   same telescoped difference over the engine's series. Each week's bar still draws that week's own change.
2. **The band is more than 7 a week.** `Load.fast_build` is true when the average, read at the tenth it prints, is more
   than `Load.fast_build_limit`, 7: the top of Coggan's 5 to 7, and inside Friel's 5 to 8. +7.0 is not a fast build and
   +7.1 is. One spike week moves the average by a quarter of its size, so it is not judged by its own change.
3. **The week that completes the four is the one marked.** A week is judged by the four weeks that end on its last day,
   so a four-week build marks its fourth week, and a running week is judged by the four weeks to the series' last day.
4. **No week is judged before four weeks of history.** `ramp_4wk` is NULL when `daily_load` holds no day 28 days before
   the week's last day, so a week whose four weeks begin before the history, or on its first day, is unjudged rather
   than read against a fitness the engine did not walk (ADR 0029). `stride summary` keeps printing 0 there, as
   `ramp_rates` always has, and 0 is never a fast build.
5. **It reads as a fast build, not as an alarm.** The words are `Load.fast_build_words`, "a fast build", and describe a
   state (ADR 0012): the weeks tab's key names the band ("fast build, 4 wk over +7"), a judged week's focus line gives
   its average ("+8.1 a week over 4 weeks, a fast build"), and `stride summary` adds the words after the 28-day figure
   when it passes the band. The window draws a fast-build week in gold, the colour the same tab gives a week short of
   80/20, a state worth a look, and keeps the warning's coral off this chart.

## What it does not catch

- **A beginner's fast build.** The `ramp-low` athlete builds from 23.2 to 35.7 in four weeks, 3.1 a week and +54% of her
  fitness, and is not marked. No published limit covers a rise relative to the athlete's own fitness. A limit relative
  to fitness was set aside: it is an acute to chronic workload ratio by another name, and on a real history of 263 weeks
  it marks 39, every return from a break among them.
- **A return from a break can still pass 7.** After a long break fitness is near zero, and in four weeks fitness closes
  1 − e^(−28/42), about 49%, of its gap to the daily load. An athlete who goes straight back to a load above about 57 a
  day (7 × 4 ÷ 0.49) gains more than 7 a week over the four weeks and is marked, though she is riding her usual week.
  The `ramp-high` athlete rides just under that: her return peaks at 6.7 a week over four weeks, in her fourth week
  back, and is not marked.

## Consequences

- On the fake athletes the band marks the fourth week of `ramp-high`'s build and nothing else; `ramp-low`, `beginner`,
  `lifter`, `midblock`, `gaps` and `rich` are marked nowhere. `tools/fake-athletes.sh` holds each.
- `weekly_ramp` gains a column, which bumps `schema_version`; the view's other columns are as they were, and
  `metrics_rev` and every stored number are unchanged.
- The band, its words and the four-week text are pinned by the expects beside `Load.fast_build`. Moving the limit, or
  adding a limit relative to fitness, is a change to this decision and lands in an update section.

## Update, 2026-12-26

The weeks tab's key reads "fast build, +7/wk, 4 wk", so the band reads as the average a week it is and never as a
four-week total. The band and its rule are unchanged.
