# Strength

Strava's public API does not return a strength workout's sets. Stride reads them from two sources and stores them as
per-set rows:

1. **The Strava log**, through the Strava MCP connector: fetch the ids with `get_strength_workout_details` (it takes
   `activity_ids`) and pass the returned JSON unchanged to `stride strength import <file|-> --json`. A stored log wins
   over the description.
2. **The activity description.** The athlete pastes a Peloton-style share summary: an exercise line, then a set line
   such as `3 × 8 • 30 lbs/side` (`x` works for `×`, and `·` for `•`). Sync reads descriptions of recent strength
   sessions, so a paste lands on the next `stride sync`. No other format is read.

**Without the connector** (Codex, or any agent that lacks it): load does not depend on sets. Ask for a rating the day of
each session, as `summary.ask_effort` lists them, and run `stride rate`; the strength load is built from it. For tonnage
and strength trends, ask the athlete to paste the share summary, or type the sets in that format, into the Strava
description, then sync. Never invent sets.

Report what an import says: every `dropped` set (left out, with a reason) and every `zeroed` set (a bodyweight exercise
logged with a weight, counted at 0 kg). A workout the connector returns with empty `exercise_sets` is `no_sets`: the
athlete logged nothing, so ask them rather than fetching it again every day.

**Reading `stride strength --json`.** Every stored weight is per hand: one dumbbell of a pair, or a bar's total. An
athlete who logs a dumbbell pair's combined weight sets `stride config set strength_log_weight total --json`; ask before
setting it. For "am I getting stronger?", read each exercise's `trend` first: the slope of its estimated one-rep max
over its last twelve weeks, `kg_per_week` with its 95% range `lo_kg_per_week` to `hi_kg_per_week`, on `days` days from
`from` to `to`. Quote the slope with its range and its days, and its `direction` as stride reads it (`unclear` means the
days scatter too much to say; `flat` with a range of 0 is a lift done the same way every time, which is information, not
a gap). With `known: false`, say why from `absent_reason_code` and what gives a trend: 4 days with an estimate at least
8 weeks apart. Then `e1rm_kg` beside `top_kg` day by day. `e1rm_approx: true` marks an estimate from 11 or 12 reps, and
a trend with `approx_days` above 0 contains some, so call either approximate; every estimate is a lower bound because
sets are rarely taken to failure. `measure: "reps"` exercises move 0 kg and progress in `top_reps`; `measure: "hold"`
progresses in `top_hold_s`. `top_reps` on a set done per side (`top_per_side: true`) is one side's count. Quote monthly
tonnage only with `covered` and `total`, and compare months by `tonnage_per_session_kg`, which a month with fewer
sessions logged leaves alone; `tonnage_known: false` means the month is under the coverage bar. Tonnage is volume, not
strength.
