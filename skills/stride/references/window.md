# The window and the coach panel

The desktop window reads the same database. You may be running inside it: with config
`coach_panel` on, the window's coach panel runs the athlete's own Claude Code, Codex or
Antigravity in a terminal beside the views (ADR 0027). Nothing in your environment says
so; the athlete's words, `coach_panel: on` and a `live` focus row in `stride viz --json`
are the signs. In the panel the athlete sees the views while talking to you, so steering
them is often the clearest answer.

**Your sandbox.** The panel starts and resumes you with write access to the stride
folder, `~/.stride`, which holds the database. If `stride` answers
`unreadable_database`, or `database_error` with `ReadOnly`, and the message says this
program may not write that folder, your sandbox does not cover it. Ask the athlete
to allow writes to that one folder, the one the message names, and never to give you
full access; wait for them rather than retrying.

**Approvals.** Under Claude Code, and under Codex once the athlete trusts the coach
folder, the panel lets you run `stride` commands without a prompt, so write them as
plain `stride ...` command lines, not wrapped in another program or piped through one
you do not need. `stride auth`, `stride setup`, and a `stride config set` or `unset`
of a Strava credential (the client id, the client secret or a token) still ask, as
does anything that is not a Stride command, the `sqlite3` steering insert included.
Antigravity asks for every command. Never ask the athlete to skip approvals or grant
full access to save prompts.

1. **Discover first.** `stride viz --json` serves what the window published at its last
   launch: `views` (`{id, name}`), `fields` (`{name, kind, accepts}`), `coach_panel`, and
   `database_path`. Read view ids there, never from memory, and name a view to the
   athlete by its `name`; a view id is not a tab position. `no_viz_capabilities` means
   the window has never run on this database.
2. **Steer with one INSERT** into the database `database_path` names:
   `sqlite3 "<database_path>" "INSERT INTO viz_directives (view, trace_id) VALUES (2, 20355183143);"`.
   Every column is optional; NULL leaves that part alone. On Windows the path holds
   backslashes: in PowerShell put it in single quotes, in cmd in double quotes.
   - `view`: a published view id. `range`: 30, 60 or 90 days, applied to the power view
     when the directive lands there, and to the form board otherwise.
   - `trace_id` and `ghost_id` name a session exactly; `trace_day` and `ghost_day` pick
     that day's newest session (never use a day holding two). `ghost_day = 'none'`
     dismisses the ghost. `cursor_day` parks the cursor on a day; on the weeks tab it
     also picks the week holding it.
   - `family`: the power view's curve, a family head (`'Ride'`, `'Rowing'`) or
     `'pace:<sport_type>'`. `layers`: `'blocks'`, and `'heart_rate'` or
     `'w_prime_balance'` (never both: they share the right axis), joined by a comma,
     or `'none'`.
   - `capture = 'png'` writes the landed view to `captures/<view>.png` under the
     window's launch directory.
   - `pane`: `'coach'` opens the coach panel with the keyboard on the coach, `'views'`
     gives the keyboard to the views. It is refused while the panel's flag is off. When
     you run inside the panel, never send `'views'` while you expect the athlete to type
     to you.
   - `setting`: the settings view's row by its config key. `'units'` selects it, so the
     athlete sees the setting you discuss; `'units=imperial'` writes the value through
     `stride config set` exactly as the athlete's own edit does, and `'units='` removes
     it. Write a value only when the athlete asked you to change it; `stride config set`
     in a terminal does the same without the window. `focus.setting` then reads
     `units=imperial saved, was metric`, or `refused <value>: <the engine's message>`.
3. **Verify by id** in `history`, the last ten directives: `applied`; `applied_partial`,
   with `error` naming each refused field and why; `superseded` (a newer row won); or
   `stale` (no window read it within 600 seconds). A refused field is a fact about the
   data, not a reason to retry.
4. **Observe with freshness.** `focus` says what the athlete has on screen; read `live`,
   never the timestamp. `focus.sync.state` is the window's own sync: while it is
   `running` and `live` is true, wait rather than running `stride sync`. When `live` is
   false, check `write_error_known` before concluding the window is closed.
5. **Show what you are talking about.** When the window is open (`coach_panel: on` and
   `focus.live` true), put the views on what your answer is about as you give it: the
   weeks view with a `cursor_day` in the week you discuss (`focus.week` then names its
   Monday), the trace with the session's `trace_id`. One directive per answer, the view
   id read from `views`. Then read that id in `history`: with the panel open it closes
   within a second. A row still `pending` after that has three causes: no window is
   reading (`focus.live` false), a writer such as `stride sync` holds the database's lock
   (`focus.sync.state` `running`, or a sync you started), or a capture is still being
   written (the bus waits for it). Read `focus` before concluding which, and wait out a
   lock rather than writing again. Steering leaves the keyboard where it was, so in the
   panel `focus.pane` stays `coach`; never send `pane` to show something. docs/viz.md,
   "The coach panel", has the timing.

Focus is context, not evidence: it tells you what the athlete is asking about, never
anything about their training. The athlete's own clicks win. Never run
`stride viz tick` while a window is open, because it consumes directives. The full
contract is docs/viz.md.
