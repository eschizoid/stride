# 0028. The fake athletes are a sport-by-level grid

Accepted 2026-12-12. Applies to `tools/fake-athletes.sh`, the shapes it builds, the window's shapes gate that mirrors
them (`src/viz/Shapes.roc`), and every check that reads them.

## Context

Every number the engine derives has to be checked on inputs whose answer is known (ADR 0026). Real training histories
cannot serve as those inputs in this repository: they are private, they cannot ship in a public repo, and no one history
holds every sport, level and device. A check that runs only against the developer's own data also passes for whatever
that data happens to contain and says nothing about the rest.

A method checked only on trained data fails silently for an athlete without hard efforts. A derived threshold, a
critical-power fit, an intensity split or a progress marker built on the assumption of a threshold-level effort returns
a number for such an athlete that looks measured and is not, or returns nothing and says nothing. The engine holds the
invariant that an athlete who never trains hard gets useful numbers and a stated reason for every missing one (ADR
0026); an invariant no input exercises is not held.

Clean data hides a second class of fault. Real devices and classes record in ways a generator that writes one sample a
second at a constant effort never does: a recording that runs two classes back to back, a swim warm-up recorded in the
same lap as the set after it, GPS distance in coarse steps with stops, a chest strap that starts dry or drops out, a
watch that records a sample only when something changes. A method that is correct on clean data can be wrong on every
one of these.

## Decision

1. **The fixtures are fake athletes, built through the path real data takes.** Each is a sandboxed home that a loopback
   Strava mock fills through sync, strength import, rate and analyze, so every check reads what the engine stored, never
   what the generator meant. Each assumption about how a source returns its data is written beside the generator with
   its source, as ADR 0026 §4 requires.

2. **The shapes are a grid of sport by level.** Every major sport (cycling, running, rowing, swimming, strength, walking
   and hiking) has one athlete who trains it as most athletes do, hard sessions among the easy ones, and one who never
   trains hard. The second column is what holds the invariant above: a method that needs a hard effort is checked, in
   every sport, on an athlete who has none, and that athlete's build fails if a session reads as hard or is scored
   against a threshold no hard effort set. One athlete may fill a cell in more than one sport where the sessions are the
   same kind of data. The grid itself is the table at the top of the script's header.

3. **Edge cases sit beside the grid, each named for the fault it catches.**
   - A new history: windows, trends and fits with too little data to fill them.
   - Gaps: a long break, so windows and trends cross months with no session.
   - An older schema: a database an older release wrote, which the window must migrate before it reads.
   - Every session hard: nothing easy to split from, and a curve that never moves.
   - All sports at once: families sharing zones, fitness and the window's layouts.

4. **Shapes carry recording habits.** The habits listed above are built into the shapes that real athletes record that
   way, each with its source, so a derived number meets them as it meets a real history.

5. **The rule for change.**
   - A new sport fills both columns of the grid.
   - A new derived number is checked on a shape carrying the habits that number reads through, not only on clean data.
   - A shape is removed only after every assertion it alone exercised has moved onto a remaining shape or a pure expect,
     and the change names each moved assertion.

## What fake athletes cannot prove

A fake athlete holds only the device behaviour someone modelled. Quirks of real devices beyond the modelled habits stay
invisible to it, and so does any assumption about a source that a real response would correct. A copy of real data
therefore stays part of ADR 0026's check for every change to how a number is computed; the fake athletes widen that
check, they do not replace it.

## Consequences

- Each cell of the grid is a build that fails when its sport's method misreads its level, which the CI matrix runs for
  every shape the script lists.
- An athlete who never trains hard shows, on every surface, what the engine says when no hard effort exists; a missing
  reason there is a defect in the surface, filed against it.
- The grid grows with the sports the engine scores, and shrinks only by moving what a shape held.

## Update, 2026-12-24

The athletes are declared as data and built by one generator, and the grid is a gate.

- **An athlete is a spec.** Each is a JSON file under `tests/athletes/`, checked against `schemas/athlete.json`: what it
  holds, the cells of the grid it fills and the edge cases it catches, its zones, the release that builds it where that
  is not the build's own, and an ordered list of steps. A step is a statement of `tests/E2eAthleteSql.roc` (a series of
  sessions, their streams, a recording habit, logs, ratings) or a recording of `tests/E2eAthleteRecordings.roc`, a
  programme or a device's way of recording that no generic step states. Each statement and recording carries the source
  of each assumption it makes, as §1 requires, and a step may add its own as a note. Adding an athlete is writing a
  file; a new habit or programme is written once in the generator and named by the specs that carry it.
- **One generator builds every spec.** The e2e harness's athlete role (`tests/E2eAthlete.roc`) turns a spec into the SQL
  that writes the mock's fixtures, and `tools/fake-athletes.sh` builds the athlete through sync, strength import, rate
  and analyze as before, so every check still reads what the engine stored.
- **The grid is a gate, not a table.** The sports, the two levels and the edge cases are the enums of `grid` and `edges`
  in `schemas/athlete.json`, and `tools/athlete-grid.sh` fails when a sport lacks an athlete at either level, an edge
  case lacks its athlete or the fault it catches, or an athlete fills no cell and catches no edge case. §2's table and
  §3's list now live there, and a sport added to the enum demands both columns, as §5 requires. Beside the edge cases of
  §3 the enum holds the load model's histories (two signals on one session, a ramp at a low and a high fitness, the
  sports no rung was checked on, lifting as the bulk of the load) and a history that opens mid-training.
- **Random athletes from a seed.** The harness's random athlete role (`tests/E2eRandom.roc`) draws a spec from a seed,
  from the same steps the fixed athletes use, and `tools/random-athletes.sh` builds it like any other and holds it to
  the engine's invariants: a stated reason for every missing number (ADR 0026), absence never zeroed (ADR 0009), every
  payload valid against its schema, and an athlete given no hard session reading none as hard. A failure prints its seed
  and its spec, and the seed rebuilds it exactly; CI runs a fixed set of seeds and a local recipe draws fresh ones. A
  random athlete widens the grid's check to combinations no one wrote, and fills no cell of it.
