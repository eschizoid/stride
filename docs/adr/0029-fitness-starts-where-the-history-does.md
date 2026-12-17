# 0029. Fitness starts where the history's training does

Accepted 2026-12-13. Applies to where the fitness and fatigue recurrence starts (`daily_load`,
the per-family walks in `summary` and `load`, the `monthly_family_fitness` view and the
window's first ramp week), and to every surface that reads them.

## Context

Fitness (CTL) and fatigue (ATL) are exponentially weighted averages of daily load with time
constants of 42 and 7 days (ADR 0000 §4). The recurrence needs a value for the day before the
history. Stride used zero.

Zero is right for an athlete whose training begins with the history. It is wrong for one whose
history begins while training is already under way, such as an athlete who trained before
recording on Strava. For that athlete fatigue reaches the training level within days while
fitness takes months, so the opening weeks read as a large fatigue debt and a steep ramp that
the athlete never had. An athlete who has trained at 50 a day reads as high modeled fatigue
for weeks, with fitness rising by several points a week. The zero start understates fitness by
the prior load times e^(-n/42) on day n, so the error is still a third of that load after six
weeks.

The data cannot see the training before the history, so any start is an assumption. Two
readings of the opening weeks are possible: the training began with the history, or it was
already established when the history began.

## Decision

1. **Seed from the opening when it shows steady load.** Coggan's performance manager chart
   starts from a fitness and fatigue the athlete enters, conventionally the recent average
   daily load, because the chart has no history before its first day. Stride takes that
   load from the history itself. The opening is the 28 days (`Load.opening_days`) from the
   first day that carries load, so an unscored first session does not read as an empty
   week. The seed is the mean daily load of the opening's lighter fortnight: the load the
   athlete held across the whole opening, so a single large session cannot set it. Fitness
   and fatigue both start from it on the history's first day, so form starts at zero, the
   steady state of an athlete training at that load. This is a labelled approximation of
   the training before the history (ADR 0026 §1), not a measurement.
2. **Seed a steady opening; start from zero only when it ramps up from nothing.** An opening
   is seeded only when both fortnights carry load: one that stops after its first fortnight
   shows no load held. A load that rises steadily from nothing across the four weeks puts a
   third of the second fortnight's load in the first. A steady load puts the same load in
   both. The cut sits halfway between, at two thirds: a first fortnight carrying at least
   two thirds of the second's load is seeded, and one carrying less is a start from
   nothing, which keeps zero. The test reads the shape of the load alone, so a history
   whose opening weeks carry steady load is seeded whether the athlete trained before it
   or began with it at that load, as a beginner does whose first sessions run as long as
   her later ones. The data cannot tell those two apart. A seeded beginner reads balanced
   form from her first week instead of a fatigue debt, the seed is small because her load
   is, and the payload labels it. Only a history that ramps up from nothing starts at zero.
3. **Wait when the opening is not complete.** An opening shorter than four weeks cannot be
   read either way. The history starts at zero until the opening is four weeks long, and
   says so.
4. **Label the start everywhere it shows.** `analyze` writes the start beside `daily_load`
   in `load_start`: the first day, the opening's first day, the start's code (`seeded`,
   `zero_rising`, `zero_pending`), the seed and the two fortnights it judged. `summary`,
   `analyze` and `doctor` carry it as `fitness_start`, with `zero_unjudged` for a series an
   earlier engine walked before the start was judged, and every `load` row carries its
   code. The human screens of `summary`, `analyze` and `load`, and the window's form board,
   say where fitness started while the seed still moves the numbers they show; `doctor`
   says it always.
5. **Every walk starts from the same place.** A sport family that carried load in the opening
   starts from its own share of the seed: the seed times its part of the opening's load.
   The shares sum to the seed and the recurrence is linear, so the families still sum to
   the overall fitness on every day, in the engine's walks and in the shared view alike
   (ADR 0017). The window's first ramp week starts from the stored seed.

## Consequences

- A history that opens mid-training reads as balanced and level in its first weeks rather
  than as a fatigue debt and a ramp. Once the history is long, the seed's weight has decayed
  (e^(-n/42)) and the numbers are those a zero start gives.
- A history whose opening weeks carry steady load is seeded, a beginner's included, and the
  seed is labelled in `fitness_start`. Only a history that ramps up from nothing starts at
  zero.
- The start changes when the opening's sessions change, for example when an older session is
  synced, and when a history reaches four weeks; `analyze` rebuilds `daily_load` and its
  start together on every run, so nothing goes stale.
- The two-thirds cut is a judgment between two readings, stated here and pinned by expects in
  `src/cli/Fitness.roc`. Moving it is a change to this decision.

## Update, 2026-12-16: every surface near a seeded start labels it

Point 4's rule reaches every surface that shows fitness, fatigue or form. `compare`, `review`, `events` and `project` carry `fitness_start` as `summary` does, and their human screens print the same sentence while the seed still moves the earliest number they show: the prior window's closing fitness, the fitness carried into the week, and the baseline a projection walks from. In the window, the weeks tab's load mode and the day tab's log label it by their earliest day shown, as the form board labels it by today. The career view draws every month from the first, so it labels a seeded start for as long as the history has one, on a page whose fitness line holds the history's first month. The rule is one in each app: `RenderFitness.seeded_note` in the engine and `Chrome.seed_note` in the window, each under 90 days from the history's first day.
