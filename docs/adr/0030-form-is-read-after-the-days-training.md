# 0030. Form is read after the day's training, and its bands name their source

Accepted 2026-12-19. Applies to every surface that prints form (TSB): the verdict lines of
`stride sync`, `stride analyze`, `stride load` and `stride summary`, summary's lead sentence,
the legends of `stride load`, the fitness lines of `stride review`, the projections of
`stride project` and `stride events`, the window's form card, the payload schemas and the
coaching skill. It states the bands `core/Load.roc` reads form into and the published ranges
beside them.

## Context

Fitness (CTL) and fatigue (ATL) are exponentially weighted averages of daily load (ADR 0000
§4). Each day's step folds that day's load into both and then subtracts them, so a day's form
is that day's fitness minus that day's fatigue and already carries that day's sessions. Read
on a training day, it is the state after the session, not the readiness before it.

TrainingPeaks computes form from the same two numbers and dates it one day later. Joe Friel,
"Applying the Numbers, Part 3: Training Stress Balance" (TrainingPeaks), subtracts today's
fatigue from today's fitness and says the resulting form "is for tomorrow—not for today". The
form TrainingPeaks shows on a date is therefore stride's form for the day before that date.
An athlete who reads both sees stride's number a day early unless the engine says when it
applies.

The bands the engine reads form into had no stated source. Two TrainingPeaks articles publish
ranges:

- Friel, the article above: below −30 "digging too deep"; −10 to −30 "productive training";
  −10 to +10 "transitional"; −10 to 0 for a B-priority race; around +15 to +25 on the day of
  an A-priority race, though some athletes race best around +5 to +10; above +25 "losing
  fitness".
- Andrew Simmons, "A Coach's Guide to ATL, CTL & TSB" (TrainingPeaks coach blog): −10 to −30
  is "the ideal training zone"; beyond −30 athletes "are headed for extreme strain"; +15 to
  +25 is the range Friel names for a peak performance.

## Decision

1. **Form keeps its same-day value.** The recurrence, `metrics_rev` and every stored number
   stay as they are; this decision is about how form is read.
2. **The surfaces that print form name when it applies.** The words live once, in
   `core/Load.roc`: `after_today` ("after today's training") for today's value, `form_now`
   for the verdict lines that lead with it, and `after_that_day` ("after that day's
   training") for a dated or projected value. The window's form card, which reads the
   series' last day, says "form - after the day's load" where the card is wide enough for
   its full caption. The board's day card and the day tab's log print each day's form from
   the same series and carry no label of their own. The schemas of `summary`,
   `analyze` and `load` describe their form fields the same way, and the skill tells the
   coach to say it and how the number relates to TrainingPeaks'.
3. **The bands are stride's own, and stated here.** `Load.form_band` reads the value at the
   tenth it prints, inclusive at the fatigued edge:

   | Form | stride's label | Friel's range (TrainingPeaks) |
   |---|---|---|
   | −15 and below | high modeled fatigue | −10 to −30 productive training; below −30 digging too deep |
   | above −15 to −5 | modeled fatigue building | −10 to −30 productive training; −10 to +10 transitional |
   | above −5, below +5 | balanced | −10 to +10 transitional |
   | +5 to below +15 | fresh | −10 to +10 transitional; +5 to +10 some athletes' race day |
   | +15 and above | very fresh, "load has been light lately" | +15 to +25 an A-race day; above +25 losing fitness |

   The cuts at −15, −5, +5 and +15 are not Friel's ranges and no published source gives them.
   They differ from his where it matters most to a reader: a form of −20, which Friel calls
   productive training, reads here as high modeled fatigue, and a form of +20, Friel's
   A-race window, reads here as very fresh with light recent load. Friel's labels also name
   what to do with a form (train, race), where ADR 0012 has the engine describe state.
   Whether stride's bands move to the published ranges is open; moving them, or relabelling
   them, is a change to this decision and lands in an update section with the numbers pinned
   by the expects beside `Load.form_band`.

## Consequences

- A form read on a training day says it already carries that day's sessions, so it is not
  mistaken for the readiness before them, and an athlete comparing it with TrainingPeaks
  knows to compare it with the next date there.
- The verdict lines grow by the phrase; the numbers, payload keys and `json_schema_version`
  stay as they were.
- The band cuts have a written record and a comparison with their nearest published source.
  Until this decision is updated, the bands are stride's labels for modeled state, not
  Friel's training ranges.
