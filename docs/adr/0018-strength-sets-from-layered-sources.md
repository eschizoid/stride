# 0018. Strength sets from layered sources

Status: Accepted
Date: 2026-09-18
Amended: 2026-09-25 — the adapters became a package, the tonnage spine gained
a minimum, and the fixture gate the consequences promised now exists.
Amended: 2026-10-21 — the structured layer arrives through `stride strength
import` and the `strength_logs` table, read by a `strava` adapter at the top of
the table, because Strava's public API does not return a workout's sets.
Amended: 2026-11-18 — every adapter reports the pieces of its own format it
could not read (`unread`), and `stride doctor` counts them for recent sessions.
Amended: 2026-12-10 — a set keeps whether its reps were written per side and prints them so,
and every surface estimates a lift's one-rep max by Epley up to 12 reps,
flagging an estimate from more than 10 as an approximation.

## Context

The career view draws a threshold spine per sport family, and strength has no
threshold, so issue #478 asks for a tonnage spine instead. Tonnage needs sets,
reps and weight per session, and where that data lives turned out to be the
whole problem.

Strava's public API cannot receive per-exercise strength data. Its structured
strength endpoint fills only when a workout is logged in Strava's own strength
builder or arrives from a device that writes FIT set messages. Mariano's
sessions come from the Peloton strength app, which records every set but does
not use either path. He pastes Peloton's share summary into the Strava
activity description by hand after each session, so the data reaches Strava as
text in a regular grammar, one exercise name line followed by lines like
"3 × 8 • 30 lbs/side". A parser for that grammar would fill the tonnage
spine for him, and for nobody else. A parser tuned to one athlete's paste
habit must not be the feature's primary path.

## Decision

Strength sets come from layered sources, tried in a fixed order, and every
stored row names the source it came from.

First, the structured log. Strava's app keeps a strength workout's exercises
as structured data, one entry per set with the exercise, its muscle groups,
and the weight and reps recorded. Strava's public API does not return it;
Strava's MCP connector does. The engine cannot call the connector, so a coach
fetches the JSON and hands it to `stride strength import`, which stores one
workout object per activity in the `strength_logs` mirror table. When an
activity has a stored log, the log is what the rebuild parses and its
description is not consulted, because both describe the same session and
reading both would count its sets twice. Athletes who log in Strava's own
builder get their recorded sets with no paste and no grammar to guess, so the
general path is the primary path.

The structured log carries a weight on bodyweight moves too, often the
athlete's own mass, which would make push-ups outweigh the session's lifts.
A bodyweight exercise, matched by name against a fixed list (an assisted or
negative form included), keeps its sets and reps and counts 0 kg toward
tonnage, from a pasted description as well as a log. Only the derived set
rows read 0 kg; the stored text keeps the recorded weight, so the list can
change without a re-import. The import names every logged set it zeroed. A
zeroed pasted line has no such report; `stride strength` shows the exercise
in reps.

Second, description adapters. When an activity has no stored log, its
description is tried against an ordered table of parsers in
`src/cli/Strength.roc`. The parsers themselves live in the `src/strength`
package, one module per source, so a new format is a new file rather than a
longer one. `Adapter.roc` states the contract every module keeps: a pure
`parse : Str -> List(SetRow)`, tolerant of junk, silent on formats it does not
recognize, an `unread` beside it (below), and a real sample of its source's
text as a top-level `sample` that its own expects parse. The stored log is
read by the same table: `StravaLog.roc` parses a workout object and sits
first, because JSON is the narrower grammar, and `Peloton.roc` parses
Peloton's share summary below it. Each table row holds a name, a parse
function and an unread function: a table of records, like `Sports.families`,
so registering a module is one row. The first adapter that recognizes the text
wins, so the table's order is part of the decision.

Beside `parse`, each adapter keeps an `unread` function: the pieces of text
in its own format that it saw and could not turn into a row. For the Peloton
summary that is a line that opens like a set line (`3 × 8 • ...`) but does not
parse, or one with no exercise name above it; for the Strava log it is a set
the decoder left out, with its reason. It is empty on text of any other
format, so the silence the table relies on holds, and an adapter recognizes a
text when it reads rows from it or reports unread pieces of it, so a paste
whose every set line is unreadable is still reported against its own source.
An unread piece never fails a sync or an analyze. `stride doctor` counts the
unread pieces in the strength sessions of the last 30 days and names those
sessions, so a set the grammar cannot read is a visible gap rather than a
silent one: the honest-absence rule below, applied to a single line. It is a
second function rather than a richer return type from `parse`, so `parse`
keeps the contract every caller and expect already relies on.

Third, honest absence. A strength session with no structured sets and no
parseable description stays a session. It counts for load and for the streak,
and it contributes nothing to tonnage, so the arc shows a gap. The career spine
already bridges months without a threshold with a dashed line, and the
tonnage spine treats a month where the paste habit slipped the same way. The
spine also refuses to draw at all until three months carry tonnage (#521):
two points are a line through anything, and a trend drawn from them would
claim a direction the data cannot support, so below three the view states the
count it has and the count it needs instead of a curve. A description that
parses badly returns no match rather than failing the sync.

Every `strength_sets` row carries a provenance column naming its source, the
structured endpoint or the adapter that parsed it. `load_coverage` already
states what CTL is built on so the coach can weigh it, and tonnage gets the
same treatment: a trend built from parsed pastes is labeled as such instead
of being flattened into equality with device-recorded rows.

## Per-side reps and the estimated one-rep max

A set written for each side in turn (`3 × 8 reps/side • 20 lbs/side`,
`3 × 8/side`, a hold `30 sec/side`) keeps that fact: the parsed row and its
`strength_sets` row carry `per_side`. The stored count stays the count of
every rep performed, both sides, so 8 a side is stored as 16 reps, and
tonnage counts both sides. That is the definition of volume load, sets ×
reps × load summed over every repetition performed (McBride et al. 2009,
https://doi.org/10.1519/JSC.0b013e31818efdfe), and it leaves every tonnage
reader as it was. Wherever a set is printed it reads as its source wrote
it, one side's count marked per side (`3x8/side`, `3x30s/side hold`), and
`stride strength` publishes a day's most reps in one set the same way, with
`top_per_side` saying so. A Strava log has no field for sides, so its rows are never
per side. A row stored before the flag existed holds NULL there, read as
unknown (ADR 0009) until the next analyze rebuilds it from the kept text;
`strength_sets` is computed tier, so nothing is lost.

The estimated one-rep max (e1RM) is the published equation of Epley (1985,
a poundage chart), `w × (1 + reps / 30)`, with a single counting as its own
weight, defined once in `core.RepMax` and read by `stride strength` and the
window's lifts tab alike. It reads one side's reps on a per-side set: each
side lifted the weight that many times, and the doubled count would
overestimate it (by 21% at 8 a side read as 16). The weight is the stored
per-hand weight in kilograms, and the equation is a ratio on it, so the
estimate is per hand too and every surface converts it to the athlete's
unit at the last moment, as it does the weight beside it.

Rep-max equations lose accuracy as the reps rise. In 70 adults, a 5RM
predicted the 1RM best and a 20RM worst, and the authors advise no more than
10 repetitions in linear equations (Reynolds et al. 2006,
https://doi.org/10.1519/R-15304.1); in women's bench press the equations
were more accurate below 10 repetitions to failure (Mayhew et al. 2008,
https://pubmed.ncbi.nlm.nih.gov/18714230/). At
10 reps Epley and Brzycki agree. A set of up to 12 reps gives an estimate,
and one of 11 or 12 is past that advice, so its estimate is the best
approximation the data supports and says so (`e1rm_approx`, and a `~` in
the window), per ADR 0026. A set above 12 reps gives none, reported as
unknown rather than as a number, as does a set at 0 kg or a hold. Twelve
rather than ten because class programming writes sets of 12 and per-side
sets of 8 a side: a ceiling of ten leaves most such lifts with no estimate
at all, where an estimate flagged approximate still joins weight and reps.
Every estimate assumes a set taken to failure; prescribed sets rarely are,
so each is a lower bound.

## Consequences

A new app's paste format costs one module in `src/strength`, one table row,
and the sample its expects pin. `tools/adapter-fixtures.sh` holds the three to
each other in CI: the table's order is pinned, every row names a module and
every module has a row, a row's `parse` and `unread` come from the same
module, and every module carries its sample and an expect that
parses it. An adapter that arrives without its sample does not land.

The description parser is a fallback by construction. An activity with a
stored log never reaches it, and if Strava ever returns structured strength
data through its public API, sync can store it in the same table and the
description adapters stop being consulted for those activities, because the
first layer wins whenever it has rows.

The sync stores descriptions for strength-class activities; that schema change
landed with the #478 implementation. `stride strength import` stores logs in
`strength_logs`, a mirror table of their own, keyed by activity.

## Update, 2026-12-10: an unrated session's heart rate, on the athlete's rating scale (#903)

A strength session's load is the athlete's rating, session-RPE, whenever one is stored, and sets and tonnage never score it. A session without a rating scores from heart rate, and heart rate reads lifting low: it has no input for the load on the bar, which a session rating rises with even as total work falls (Sweet et al. 2004), and a lift spends most of its time in the lowest zones. So an unrated strength-class session with heart rate scores its heart-rate load times the median of (session-RPE load / heart-rate load) over the athlete's own 20 rated sessions with heart rate of the same sport family nearest to it in date, earlier or later, once at least five exist, under its own `load_model`, `calibrated_hr`, at low confidence; with fewer it keeps its heart-rate load. The pool is the session's own family because the relation between heart rate and rating is specific to the kind of session. A session with neither a rating nor heart rate falls to the median fill. ADR 0003 states the rule, its invalidation and its measurements. Tonnage, sets and every strength view stay as this ADR describes them.
