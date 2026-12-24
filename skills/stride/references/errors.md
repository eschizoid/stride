# Errors and sync stops

- **Universal codes:** `no_database` (run setup), `unreadable_database`, `corrupt_database`, `database_error` (SQLite
  refused, often a lock), `no_home` (the message names the variable), `database_elsewhere` (Windows: the message names
  both files and the command that moves them, which the athlete runs, not you), `internal_error` (a bug) and `usage`. A
  misspelled command is `unknown_command`.
- **Stride cannot write its folder:** an `unreadable_database`, or a `database_error` naming `ReadOnly`, whose message
  says this program may not write the folder that holds the database, means the program running stride, often an agent's
  sandbox and perhaps yours, may read that folder but not write it. Ask the athlete to allow writes to that one folder
  (`sandbox.filesystem.allowWrite` in Claude Code's settings, `--add-dir` in Codex and Antigravity; a resumed Codex
  session reads `sandbox_workspace_write.writable_roots` instead), never full access. In the window's coach panel, read
  [window](window.md).
- **`not_authenticated`:** no Strava connection, or a credential Strava rejected. `stride setup --json` tells them
  apart: a `next_step` of `strava_app` or `authorize` means none yet; past those, relay the message.
- **`missing_config`:** no heart-rate zones; resume setup. **`derived_key`:** a threshold key, which is never set.
  **`refused_api_base`:** a test variable points Stride away from Strava; ask the athlete to unset `STRIDE_API_BASE`.
- **`sync_running`:** another sync, perhaps the window's, holds the database. Relay the time in the message and call
  again after it, never in a loop. `sync_lock_lost`: this sync went quiet and another took over; what it fetched is
  stored.
- **`rate_limited` has two meanings.** As an error code, the command made no progress. As `sync`'s `stopped` value, the
  sync did real work first and exits 0.

**Sync's stops.** `stride sync --json` never waits. `resumable: true` means work is still owed, and `resume_at`
(ISO-8601 UTC) is when the next call can continue: just past the next quarter hour for `budget_reached`, `rate_limited`
and `list_rate_limited`, and the next midnight UTC for `daily_cap_reached` and `list_daily_cap_reached`. Tell the
athlete that time in their timezone and call again then, never sooner; a call inside a spent window asks Strava for
nothing. The `list_*` stops mean the activity list is incomplete and nothing was pruned. A run that fetched nothing
while `streams_skipped`, `notes_skipped` or `routes_skipped` is above 0 met bodies that would not decode: stop and
report it. `analyzed: true` means everything synced is scored, so no separate `analyze` is needed. `stride sync --all`
re-lists all history: it propagates old deletions, repairs a row with an unreadable date, asks again for streams that
failed three times, fills Strava's indoor flag and workout type on activities listed before Stride stored them
(`doctor`'s `strava_fields`), and reads the rating given on Strava's save screen for activities older than 31 days,
which a plain sync never reads (`details_fetched`), and a rating changed on Strava after it was stored, except a
strength session's of the last 31 days, whose detail every sync reads again with its description; suggest it once to an
athlete who rated their history on Strava, or changed a rating there.
