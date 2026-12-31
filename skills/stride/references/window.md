# The window and the coach panel

The desktop window reads the same database. You may be running inside it: when the window offers its coach panel
(`coach_panel: on` in `stride viz --json`: config `coach_panel` on, or unset and an agent installed), the panel runs the
athlete's own Claude Code, Codex or Antigravity in a terminal beside the views (ADR 0027). Nothing in your environment
says so; the athlete's words, `coach_panel: on` and a `live` focus row in `stride viz --json` are the signs. In the
panel the athlete sees the views while talking to you, so steering them is often the clearest answer.

**Your sandbox.** The panel starts and resumes you with write access to the stride folder, `~/.stride`, which holds the
database. If `stride` answers `unreadable_database`, or `database_error` with `ReadOnly`, and the message says this
program may not write that folder, your sandbox does not cover it. Ask the athlete to allow writes to that one folder,
the one the message names, and never to give you full access; wait for them rather than retrying.

**Approvals.** Under Claude Code, and under Codex once the athlete trusts the coach folder, the panel lets you run
`stride` commands without a prompt, so write them as plain `stride ...` command lines, not wrapped in another program or
piped through one you do not need. Steering is one of them: `stride viz show` needs no approval. `stride auth`,
`stride setup`, and a `stride config set` or `unset` of a Strava credential (the client id, the client secret or a
token) still ask, as does anything that is not a Stride command. Never steer by writing the database yourself.
Antigravity asks for every command. Never ask the athlete to skip approvals or grant full access to save prompts.

1. **Discover first.** `stride viz --json` serves what the window published at its last launch: `views` (`{id, name}`),
   `fields` (`{name, kind, accepts}`), `coach_panel`, and `database_path`. Read view ids there, never from memory, and
   name a view to the athlete by its `name`; a view id is not a tab position. `no_viz_capabilities` means the window has
   never run on this database.
2. **Steer with one command:** `stride viz show view=2 trace_id=20355183143`. Each field is a `field=value` word, in any
   order, each at most once; a field you leave out leaves that part of the window alone. The command answers the
   request's `id`.
   - `view`: a published view id. `range`: 30, 60 or 90 days, applied to the power view when the request lands there,
     and to the form board otherwise.
   - `trace_id` and `ghost_id` name a session exactly; `trace_day` and `ghost_day` pick that day's newest session (never
     use a day holding two). `ghost_day=none` dismisses the ghost. `cursor_day` parks the cursor on a day; on the weeks
     tab it also picks the week holding it.
   - `family`: the power view's curve, a family head (`family=Ride`, `family=Rowing`) or `family=pace:<sport_type>`.
     `layers`: `blocks`, and `heart_rate` or `w_prime_balance` (never both: they share the right axis), joined by a
     comma (`layers=blocks,heart_rate`), or `none`.
   - `place` and `map_id`: the map. When the routes gather in more than one place, as a trip makes them, `focus.places`
     names each as the map's row does (`Lakeside 4, Dec 14`), the first the place the map opens on, and `focus.place`
     the one open. `place=1` opens the map on the second, and any index opens its place whether or not the row gives it
     a tab. The row's last button, `world map`, or `/`, opens a map of every place with a list the athlete filters by
     typing: the map beside it on a wide window and above it on a narrower one, beside your panel included; only a
     window too short for both shows the list alone. The row, `focus.places` and the list name a place by its town's
     local name (`Lisboa`, `München`, `Ciudad de México`), and the list also answers the town's English name (`lisbon`,
     `munich`, `mexico city`); a request still names a place by its index in `focus.places`. `map_id=<activity id>`
     opens it on that session's route with its card up. Either switches to the map when the request names no view.
   - `lift`: the lifts tab on one lift, named as the athlete logged it (`lift="Goblet Squat"`, case aside), with its
     last sets, its heaviest weight with its change, its estimated one-rep max with its 12-week trend, its next day in
     the plan and, while its 3D movement shows, the muscles it works. It switches to the lifts tab when the request
     names no view, and `focus.lift` names the lift open there, so "is this right?" needs no name. A name no logged lift
     reads as is refused before the write, with up to three logged names that hold it; take the whole name from the
     message or from `stride strength`.
   - `exercise`: the lifts tab's `suggested` mode, the coach's picks, on one exercise of the library by its id
     (`exercise=barbell-squat`), a pick or not: its 3D movement, your reason when it is a pick
     (`from the library, not a pick` when it is not) and what it needs, and for one the athlete logs that lift's
     numbers. It switches to the lifts tab when the request names no view, and the keyboard stays where it is. A set
     stored with `stride viz picks` opens the picks on its first by itself, so send it only for another pick ("show me
     the second one"); `focus.demo` names the exercise the body does. The athlete's own lifts stay one click away
     (`yours`), and a reopened window shows them.
   - `mistake`, `form`, `muscle`: the lift's movement on the stage's 3D body. `mistake=knees` (or its label,
     `mistake="Knees cave in"`) shows how that mistake looks, `form=right` the movement done right in its place,
     `muscle=Quads` one muscle alone. Show a mistake when the athlete asks how a lift is done or what to watch for, or
     when you explain a cue, and send `form=right` after it, which replaces the wrong form with the right one, so they
     see the fix. Never use it to say the athlete makes that mistake: you have not seen them lift, and the body is a
     model, not their recording. `focus.demo` says what is shown (`exercise`, `mistake`, `form`, `muscle`, or `why` no
     movement shows; for a lift shown by its closest movement, `why` holds the stage's lines saying it is not the same
     lift: name it as the closest, never as their lift, and ask for no mistake on it), so "is this right?" needs no
     name; with `--wait`, a refusal names the lift's own mistakes, or says it has no 3D movement. `applied_partial` with
     "taken, shown once the movement opens" means the clip is still loading: read `focus.demo` a moment later before you
     speak of it. A first request waits while the window reads its movement library, so it needs no retry; "older than"
     means the athlete must reopen Stride.
   - `capture=png` writes the landed view to `captures/<view>.png` under the window's launch directory.
   - `pane`: `pane=coach` opens the coach panel with the keyboard on the coach, `pane=views` gives the keyboard to the
     views. It is refused while the panel's flag is off. When you run inside the panel, never send `pane=views` while
     you expect the athlete to type to you.
   - `setting`: the settings view's row by its config key. `setting=units` selects it, so the athlete sees the setting
     you discuss; `setting=units=imperial` writes the value through `stride config set` exactly as the athlete's own
     edit does, and `setting=units=` removes it. Write a value only when the athlete asked you to change it;
     `stride config set` in a terminal does the same without the window. `focus.setting` then reads
     `units=imperial saved, was metric`, or `refused <value>: <the engine's message>`. A value the window would refuse
     by its form (a view it did not publish, a range other than 30, 60 or 90, a day that is not a date, a word outside a
     field's vocabulary, a credential as a setting) is refused before anything is written, as `bad_directive` naming the
     field; correct it from the message rather than retrying.
3. **Verify by id.** `stride viz show ... --wait` waits for the window's answer, at most `wait_seconds`, and returns its
   `status`: `applied`; `applied_partial`, with `error` naming each refused field and why; `superseded` (a newer request
   won); or `pending` when the window has not answered yet, with `error` saying so when the window holds it while the
   athlete types in a field or runs a recording they started
   (`held while the athlete types in a settings value; it applies when they stop`): it applies on its own when they
   stop, and one that went `stale` while held says so too, so send it again. With no window open it answers at once with
   `window_live` false. `history` in `stride viz --json`, the last ten requests, holds the same outcome by id, and
   `stale` for one no window read within 600 seconds. A refused field is a fact about the data, not a reason to retry.
4. **Observe with freshness.** `focus` says what the athlete has on screen; read `live`, never the timestamp.
   `focus.sync.state` is the window's own sync: while it is `running` and `live` is true, wait rather than running
   `stride sync`. When `live` is false, check `write_error_known` before concluding the window is closed.
5. **Show what you are talking about.** When the window is open (`coach_panel: on` and `focus.live` true), put the views
   on what your answer is about as you give it: the weeks view with a `cursor_day` in the week you discuss (`focus.week`
   then names its Monday), the trace with the session's `trace_id`. One request per answer, the view id read from
   `views`, sent with `--wait`: with the panel open the window answers within a second. A request still `pending` after
   the wait has four causes: the window holds it while the athlete types (its `error` says so), no window is reading
   (`focus.live` false), a writer such as `stride sync` holds the database's lock (`focus.sync.state` `running`, or a
   sync you started), or a capture is still being written (the bus waits for it). Read `focus` before concluding which,
   and wait out a lock rather than sending again. Steering leaves the keyboard where it was, so in the panel
   `focus.pane` stays `coach`; never send `pane` to show something. docs/viz.md, "The coach panel", has the timing.

Focus is context, not evidence: it tells you what the athlete is asking about, never anything about their training. The
athlete's own clicks win. Never run `stride viz tick` while a window is open, because it consumes requests. The full
contract is docs/viz.md.
