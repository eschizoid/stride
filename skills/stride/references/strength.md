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
setting it. For "am I getting stronger?", read `e1rm_kg` (the estimated one-rep max) beside `top_kg`, exercise by
exercise. `e1rm_approx: true` marks an estimate from 11 or 12 reps, so call it approximate, and every estimate is a
lower bound because sets are rarely taken to failure. `measure: "reps"` exercises move 0 kg and progress in `top_reps`;
`measure: "hold"` progresses in `top_hold_s`. `top_reps` on a set done per side (`top_per_side: true`) is one side's
count. Quote monthly tonnage only with `covered` and `total`; `tonnage_known: false` means the month is under the
coverage bar. Tonnage is volume, not strength.
