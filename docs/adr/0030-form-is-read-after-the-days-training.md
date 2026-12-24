# 0030. Form is read after the day's training, and its bands name their source

Accepted 2026-12-19. Applies to every surface that prints form (TSB): the verdict lines of `stride sync`,
`stride analyze`, `stride load` and `stride summary`, summary's lead sentence, the legends of `stride load`, the fitness
lines of `stride review`, the projections of `stride project` and `stride events`, the window's form card, the payload
schemas and the coaching skill. It states the bands `core/Load.roc` reads form into and the published ranges beside
them.

## Context

Fitness (CTL) and fatigue (ATL) are exponentially weighted averages of daily load (ADR 0000 §4). Each day's step folds
that day's load into both and then subtracts them, so a day's form is that day's fitness minus that day's fatigue and
already carries that day's sessions. Read on a training day, it is the state after the session, not the readiness before
it.

TrainingPeaks computes form from the same two numbers and dates it one day later. Joe Friel, "Applying the Numbers, Part
3: Training Stress Balance" (TrainingPeaks), subtracts today's fatigue from today's fitness and says the resulting form
"is for tomorrow—not for today". The form TrainingPeaks shows on a date is therefore stride's form for the day before
that date. An athlete who reads both sees stride's number a day early unless the engine says when it applies.

The bands the engine reads form into had no stated source. Two TrainingPeaks articles publish ranges:

- Friel, the article above: below −30 "digging too deep"; −10 to −30 "productive training"; −10 to +10 "transitional";
  −10 to 0 for a B-priority race; around +15 to +25 on the day of an A-priority race, though some athletes race best
  around +5 to +10; above +25 "losing fitness".
- Andrew Simmons, "A Coach's Guide to ATL, CTL & TSB" (TrainingPeaks coach blog): −10 to −30 is "the ideal training
  zone"; beyond −30 athletes "are headed for extreme strain"; +15 to +25 is the range Friel names for a peak
  performance.

## Decision

1. **Form keeps its same-day value.** The recurrence, `metrics_rev` and every stored number stay as they are; this
   decision is about how form is read.

2. **The surfaces that print form name when it applies.** The words live once, in `core/Load.roc`: `after_today` ("after
   today's training") for today's value, `form_now` for the verdict lines that lead with it, and `after_that_day`
   ("after that day's training") for a dated or projected value. The window's form card, which reads the series' last
   day, says "form - after the day's load" where the card is wide enough for its full caption. The board's day card and
   the day tab's log print each day's form from the same series and carry no label of their own. The schemas of
   `summary`, `analyze` and `load` describe their form fields the same way, and the skill tells the coach to say it and
   how the number relates to TrainingPeaks'.

3. **The bands are stride's own, and stated here.** `Load.form_band` reads the value at the tenth it prints, inclusive
   at the fatigued edge:

   | Form               | stride's label                           | Friel's range (TrainingPeaks)                              |
   | ------------------ | ---------------------------------------- | ---------------------------------------------------------- |
   | −15 and below      | high modeled fatigue                     | −10 to −30 productive training; below −30 digging too deep |
   | above −15 to −5    | modeled fatigue building                 | −10 to −30 productive training; −10 to +10 transitional    |
   | above −5, below +5 | balanced                                 | −10 to +10 transitional                                    |
   | +5 to below +15    | fresh                                    | −10 to +10 transitional; +5 to +10 some athletes' race day |
   | +15 and above      | very fresh, "load has been light lately" | +15 to +25 an A-race day; above +25 losing fitness         |

   The cuts at −15, −5, +5 and +15 are not Friel's ranges and no published source gives them. They differ from his where
   it matters most to a reader: a form of −20, which Friel calls productive training, reads here as high modeled
   fatigue, and a form of +20, Friel's A-race window, reads here as very fresh with light recent load. Friel's labels
   also name what to do with a form (train, race), where ADR 0012 has the engine describe state. Whether stride's bands
   move to the published ranges is open; moving them, or relabelling them, is a change to this decision and lands in an
   update section with the numbers pinned by the expects beside `Load.form_band`.

## Consequences

- A form read on a training day says it already carries that day's sessions, so it is not mistaken for the readiness
  before them, and an athlete comparing it with TrainingPeaks knows to compare it with the next date there.
- The verdict lines grow by the phrase; the numbers, payload keys and `json_schema_version` stay as they were.
- The band cuts have a written record and a comparison with their nearest published source. Until this decision is
  updated, the bands are stride's labels for modeled state, not Friel's training ranges.

## Update, 2026-12-20: the bands follow the published cut points

Decision 3 changes. `Load.form_band` reads form into the ranges the two TrainingPeaks articles above publish, and each
band is named as a state rather than as what to do with it (ADR 0012). The value is still read at the tenth it prints.

| Form                 | stride's label                                   | the window's form chip  | `form_state`               | the sources                                                                                   |
| -------------------- | ------------------------------------------------ | ----------------------- | -------------------------- | --------------------------------------------------------------------------------------------- |
| below −30            | very high fatigue, beyond a usual training block | very high fatigue       | `high_modeled_fatigue`     | Friel: below −30 "digging too deep"; Simmons: beyond −30 "extreme strain"                     |
| −30 to below −10     | fatigue typical of a training block              | training-block fatigue  | `modeled_fatigue_building` | Friel: −10 to −30 "productive training"; Simmons: "the ideal training zone"                   |
| −10 to +10           | balanced                                         | balanced                | `balanced`                 | Friel: −10 to +10 "transitional"                                                              |
| above +10, below +15 | fresh                                            | fresh                   | `fresh`                    | no published range; the gap between Friel's +10 and +15                                       |
| +15 to +25           | fresh, as after a taper                          | fresh, as after a taper | `very_fresh`               | Friel: +15 to +25 on the day of an A-priority race; Simmons: the range for a peak performance |
| above +25            | fresh for long enough that fitness is falling    | fresh, fitness falling  | `fitness_falling`          | Friel: above +25 "losing fitness"                                                             |

Each band holds every edge its published range names. "Below −30" and "above +25" leave −30 and +25 out, so −30 is a
training block's fatigue and +25 is fresh as after a taper. Friel's transitional range, −10 to +10, names both of its
edges, so −10 and +10 are balanced; −10 also closes his productive range, and an edge two ranges share goes to the band
nearer zero. His race-day range, +15 to +25, names +15, so +15 is fresh as after a taper. The expects beside
`Load.form_band` pin every edge, on it and a tenth past it.

The labels describe. Friel's names say what the form is for (training, racing); these say what state it is: fatigue
beyond or within a usual block, balanced, fresh, as fresh as a taper leaves an athlete, and fresh long enough that
fitness falls. "As after a taper" compares the state with the one a taper leaves and does not name a phase of the
athlete's training (ADR 0011): the coaching-language guard catches a taper as an instruction ("taper now", "start
tapering") and lets the comparison through. The window's form chip holds 23 characters of its data face, so it carries
the short forms in the third column, `Load.form_short`; where the full label fits, the short form is the label.

The very fresh band's caveat, "load has been light lately", is gone: the two bands above +15 now say why form is that
high.

`form_state` keeps its five ids and adds `fitness_falling`. Each id keeps its place in the order of the bands, so
`high_modeled_fatigue` is now the band below −30 and `modeled_fatigue_building` the band from −30 to −10, and the ranges
an id covers move with the cut points. Under ADR 0000 §9c a field that is removed or retyped bumps
`json_schema_version`, and no id is removed or retyped: a value added to an enum is additive, as a new error code is, so
the version stays at 3. The schemas of `summary` and `analyze` list the new id and state each id's range. A reader that
switches on the ids meets one value it has not seen.

Read-time labels only: `metrics_rev`, `schema_version` and every stored number stay as they were.

## Update, 2026-12-23: fatigue is split by sport, and form is not

Fitness and fatigue are each shown per sport family beside the totals: `summary`, `load`, and the form board's legend
row. Each family is the same recurrence walked over that family's load alone. The recurrence is linear in load and in
its start, so the families sum to the totals on every day. A surface lists the families with load in the span it covers
(90 days for `summary`, the window for `load`, the range drawn on the board) and sums the rest into one remainder,
"earlier sports" (`earlier_sports` in the payloads), so the parts it shows still sum to the totals. A split of one part
is the total itself and is not written, so an athlete of one sport sees none. The window reads each family's fatigue
from `monthly_family_fitness`, which gains a `fatigue` column (`schema_version` 83).

Form is not split, on any screen, view or payload. A family's fitness less its fatigue is a number, but not a reading of
anything: it is only that family's share of the total form, and the shares of the sports the athlete did not train today
rise while the share of the sport trained today falls. On a real history the total read +16.8, fresh, while running's
share alone read −11.3, which the bands above would call a training block's fatigue. That number does not say the
athlete is tired for running: fatigue is of the whole body, so readiness for a run depends on the load of every sport,
not on the runs alone. The bands were published for the total (Friel, Simmons), and no published method reads them per
sport. So the total stays the one reading of form, and the coaching skill tells the coach never to derive a sport's form
from its row.

The totals, `metrics_rev` and every stored number stay as they were. The new payload fields are additive, so
`json_schema_version` stays at 3.
