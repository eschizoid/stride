# Agent instructions for stride

> **One file, every agent.** `AGENTS.md` is the canonical instruction file — the
> cross-tool convention Codex and friends read from the repo root with no setup. Claude
> Code reads `CLAUDE.md`, not `AGENTS.md`, so the repo tracks a one-line
> `.claude/CLAUDE.md` whose entire content is the import `` `@../AGENTS.md` ``
> (backticked HERE so this sentence is not itself an import — Claude Code expands that
> syntax recursively, and import paths resolve relative to the importing file). A fresh
> clone therefore works for every agent with zero setup. Edit this file; the shim never
> carries content. Do not also create a root `CLAUDE.md` — both locations load and concatenate,
> so a second import would put this whole file in context twice.
>
> The COACHING skill's one canonical copy is `skills/stride/SKILL.md`, and it is the
> ONLY copy: e2e pins that no repo-local shim exists to drift. Claude Code consumes it
> as a plugin (`.claude-plugin/plugin.json` + `marketplace.json`; install via
> `/plugin marketplace add eschizoid/stride`), Codex via `.codex-plugin/plugin.json` —
> both manifests resolve the same `skills/` directory, both versions are written by
> release-please and pinned to the release manifest by e2e, and the three manifest
> descriptions are pinned equal. Any other agent installs the canonical directory into
> whatever skills path it reads.

Local-first, deterministic training analytics engine in **Roc** (Strava is one
ingestion layer). The engine computes metrics deterministically; an LLM coach (you,
via the skill in `skills/stride/`) consumes the JSON and writes the plan
back. **Never do training math yourself — read stride's numbers, add judgment.**

Settled architecture + rationale live in `docs/adr/0000-architecture.md` (committed) —
read it before proposing architectural changes; don't relitigate what it settles.
Open work lives in GitHub issues, shipped work in git history. Workflow lessons go in
whatever memory your agent has — but anything a DIFFERENT agent would need belongs here or
in the issue, not in a store only one tool can read. No scratch plan file DESCRIBES
work: nothing reads such a file, so its sections rot and the watch-items inside fire
unnoticed. A root `PLAN.md` holding only SEQUENCING and the constraints behind it is
allowed — that is the one thing issues cannot carry — but it must be pointers, it must
be scanned by `just issue-claims` like any other doc, and it must delete itself when
the sequence is done. Restating what a ticket contains, beyond the one fact that
creates a sequencing constraint, is where rot begins.

## Build & test

```bash
just test      # THE entry point: pure expects → fresh build → offline e2e. NOT all of CI.
just build     # the binary, --opt=dev (see below); STRIDE_LINKER= is an escape hatch
just install   # build + symlink to ~/.local/bin/stride
just fmt       # roc fmt over src/ and tests/; CI fails any .roc file not in this form
```

`tests/e2e.roc` rides basic-webserver 0.22.0, which builds at zero warnings on the
pinned release, so `just e2e`, `just test` and `just e2e-sync` pass;
docs/roc-new-compiler-notes.md says why the pin sits where it does.

CI runs more than `just test`, and a green `just test` is not a green build. These are the
rest of it, all runnable locally — run them before pushing. Every one is network-free
except `issue-claims`, which reads the tracker:

```bash
roc check src/cli/main.roc      # CI runs this on three OSes before anything else
just fmt-check             # every .roc file is in `roc fmt` form
just e2e-sync              # mock-backed sync/skips/stops/notes drivers; no network
sh tools/skill-shapes.sh   # the coach skill's payload keys vs schemas/v3
sh tools/blob-safety.sh    # every TEXT decode is projected through CAST(... AS TEXT)
sh tools/adapter-fixtures.sh # every strength-set adapter is registered, in pinned order, with its sample (ADR 0018)
sh tools/command-claims.sh # commands the docs name vs the binary's own table (needs ./stride)
just layer-check           # every engine import points down the layer table (ADR 0016)
just pin-check             # one compiler pin: no workflow override, the justfile agrees, the viz header names none
just viz-check             # type-check the window on the pinned release, through the count-pinning wrapper
just viz-test              # the window's expects + assertion-count pins, on the pinned release
just viz-bus               # the window run headless through its bus against a fake home (needs ./stride)
just issue-claims          # issue-state claims in comments (needs `gh` auth)
just term-pin-check        # stride-term's Zig release and ghostty commit live in term/build.zig.zon alone
just term-test             # stride-term's unit tests and driver (the pinned Zig, set by ZIG; the first build fetches ghostty)
```

The engine's modules live in `src/cli/` beside its `main.roc` — one folder per
app, as `src/viz/` — and `src/core`, `src/net` and `src/strength` are packages,
each with a `package.roc` header. `tools/layer-check.sh` scans exactly those five
folders and fails on a `.roc` anywhere else in `src/`, `src/` itself included, or
in `term/`; it also holds `src/net`'s header to `http` and `core` and its modules
to one another.

`term/` is `stride-term`, the coach panel's terminal helper: a Zig package (its
own `build.zig`, `build.zig.zon`, sources and tests) that owns a pseudo-terminal
and libghostty-vt's screen state and serves them to the window on loopback (ADR
0027). The window reaches it over HTTP and never by import, so it has no layer
row. `term/src/protocol.zig` is the one source of every value the two sides
share. `just term` builds it and `just term-test` runs its tests, both with the
Zig release `term/build.zig.zon` pins, which `term/build.zig` holds exactly.

A NEW MODULE needs a row in `tools/layer-check.sh`'s table before CI will take it —
`roc check` and the whole suite pass without one, so the layer gate is the check
nothing else reminds you of.

A NEW STRENGTH-SET ADAPTER is a module in the `src/strength` package (one file
per source, exporting `parse` and `unread` under the contract `Adapter.roc`
states), a row in `src/cli/Strength.roc`'s ordered table naming both, and a
real `sample` of the source's text pinned by the module's own expect —
`tools/adapter-fixtures.sh` refuses any of the three without the others, and
refuses a row whose `parse` and `unread` come from different modules (ADR
0018). A package's header file is `package.roc`; the app header that declares
the package names it by path, so nothing about that name is compiler-imposed.

Prerequisites for everything above: `just`, `jq`, `sqlite3`, `gh`, and the Roc
release: the one pin is the `roc-release` default in
`.github/actions/setup-roc/action.yml`, a roc-lang/roc release tag, both binaries
build on it, and `tools/pin-check.sh` holds the justfile's local viz default to it
and refuses a per-job override.

- **Always `just test` in one command, read the result, commit in a separate command.**
  Never chain `test && commit` — a mid-chain failure commits red.
- A failed build leaves a stale binary that e2e would happily "pass" against; `just
  test` orders steps to prevent this. Don't run `just e2e` after a failed build.
- Toolchain: the new (Zig) compiler, pinned by release tag (see the compiler-pin
  rule under Code conventions) · basic-cli **0.28** · builtin JSON. A bare `roc` in
  the justfile is whatever `roc` the PATH finds (`~/.local/bin/roc` is a symlink to
  an installed compiler); `ROC=` and `ROC_VIZ=` name an explicit one. Every recipe
  that runs roc first runs `tools/roc-version-check.sh`, which fails unless that roc
  reports the pinned release and names the install and relink that fix it.
- **Build with `--opt=dev`** — build time (seconds vs minutes), not correctness:
  `--opt=speed` is sound on the current pin (#32 is fixed) but too slow for the
  loop. `just build`, CI, and the release workflow all pin dev.
- **New-compiler flag gotcha: `=`, not a space.** `--output=x`, `--main=x`, `--opt=dev`.
  A space-separated `--output x` fails with a confusing error.

## Code conventions

- **Guards are code here; prose only states properties.** A comment states a
  property of the WORLD, never an event in this project's history: SQLite takes a
  write lock when switching journal mode; `?` is a function-level early return
  that lands on the catch-all; Strava's CSV has duplicate `Distance` headers —
  those stay true. What a review round caught, how many attempts a fix took, what
  a previous draft of the comment said, how many times a defect recurred: events,
  and noise the moment the change merges. Keep the fact the incident taught; drop
  the incident. Two corollaries: a number no assertion enforces will drift, so
  assert it or delete it; and prose written at an imagined critic ("do NOT 'fix'
  this") argues with nobody. **Rewrite a comment block whole rather than patching
  a line** — a partial edit leaves the old text spliced to the new, which
  compiles, passes every gate, and describes something the code does not do.
  The converse matters as much: several things that LOOK decorative are the
  guard, and tidying them breaks something. A `: Bool` annotation stops a field
  serializing as the string `"True"`; a row decoder sitting beside its query is
  the only check on `SELECT ... AS x` aliases; the `CAST(... AS TEXT)` around a
  TEXT projection is what survives a BLOB in that column. Each is enforced below
  or by a gate — none is documentation.

- **Effects live in modules, by concern** — the new compiler lifted the alpha4
  monomorphic-module-param wall, so I/O is split out of main.roc: `Db.roc` (SQLite +
  schema/migrations), `Strava.roc` (OAuth + sync HTTP), `OpenMeteo.roc` (the weather
  forecast and place search, ADR 0023), `Analyze/Plan/Import` and the
  report family — `Report.roc` (summary/load/compare + the helpers the others share),
  `ReportSessions.roc`, `ReportHealth.roc`, `ReportSeason.roc` — each owning its commands;
  `Output.roc` (the envelope boundary — `emit_ok!`/`emit_err!`, `json_schema_version`);
  `main.roc` is a thin argv → dispatch shell. The report modules depend INWARD on
  `Report.roc` and it imports none of them (#196, ADR 0001).
  Pure logic goes in `Metrics.roc` / `Sports.roc` (sport vocabulary: every policy
  that varies by sport — the family filters, the load-model class, pace routing for
  interval detection and decoupling, whether speed may score a session, and the
  pace-TSS exponent — gathered in one module rather than scattered through others;
  only the family filter is a table of rows, the class reads a list literal
  (`strength_like`), the speed gate (`speed_scores`) reads the run, rowing and swim
  families' rows, and pace routing and the exponent are name-substring predicates)
  / `Render.roc` / `Command.roc` (argv → typed `Command` union, `parse` is pure +
  unit-tested; `main!` is thin parse-then-dispatch) / `Config.roc` (`is_secret`
  secret-key policy) / `Csv.roc` / `Streams.roc` / `Drain.roc`, with `expect` tests
  (`Schema.roc` is pure DDL and carries none). When adding logic: pure function +
  expects first, thin effectful skin. Add new pure modules to the `just test` recipe
  so their expects run.
- **Query-command output goes through `out!`** (payload + render fn): JSON is wrapped
  in the versioned envelope by `emit_ok!`/`emit_err!` (`{schema_version, data}` /
  `{schema_version, error:{code,message}}`), humans get a pure `Render.<cmd>_screen`
  (or inline closure). A payload field you ADD must also be added to
  `schemas/v3/<command>.json` — `additionalKeys: false` means an undeclared key
  fails validation, which is the point. Say CI only where CI validates that
  payload — ADR §9c enumerates which pass covers which command, and it is not all
  of them. Do NOT reach for
  the compiler as a substitute where the validator is absent: the closed record on
  the screen function pins payload↔SCREEN, so widening both ships a green build
  with the schema stale. Different invariant (`just schema-check` runs the same
  validator against your own database — note that means the REAL `~/.stride` with your
  real `HOME`, so a bumped DATABASE `schema_version` (`Db.roc`'s constant behind
  `PRAGMA user_version`, not the payload envelope's `schema_version` this paragraph is
  otherwise about) migrates it; snapshot first if that matters; `tools/schema-lint.jq` keeps schemas
  inside the subset `tools/validate.jq` actually reads — `title` included, since the
  validator uses it as the violation path's prefix — plus `description` for humans).
  Platform failures are converted to envelopes at ONE boundary (`run_command!`
  in main.roc) rather than at each call site, so a caller never meets a raw
  runtime banner; a new failure shape means a new arm there, not a new habit.
  Errors are in-band on stdout AND exit 1 (#163: the
  envelope is the payload, the status is the signal; a bare invocation is not a
  failure and exits 0 — humans get the help screen, machines get the command list —
  and an unknown command is an error). New commands are born on this
  pattern; older ones migrate as touched.
- `tests/e2e.roc` is ONE binary in several roles, picked by `E2E_MODE`: the offline suite
  (default, no mode set), a mock Strava server (`mock`), and drivers that run against it
  — among them `sync` (real sync + token refresh), `skips` (the undecodable-body skip
  path), `stops` (the stop reasons and their remedies), `pace` (the waiting first
  sync, Ctrl-C and resume, and the rate-limit headers setting the pace) and `weather`
  (the forecast fetch and the place search against mocked Open-Meteo instances, one per
  answer shape, with `STRIDE_WEATHER_BASE` pointing at them and
  `STRIDE_WEATHER_TIMEOUT_MS` shortening the 10-second timeout; the offline suite points
  `STRIDE_WEATHER_BASE` at a loopback port nothing listens on, and asserts it does, so no
  run reaches the real API). `just e2e-sync`
  starts several mock instances, each on its own port — one serves the happy path and the
  budget/daily-cap arms, the rest each stand for a failure shape or send Strava's
  `X-ReadRateLimit-Usage` header — and runs every driver arm; behaviour is varied by
  `E2E_*` flags, some shapes taking more than one. Read the recipe for the current set
  rather than trusting a count here — enumerations in prose rot. `STRIDE_API_BASE` points
  stride at the mock, `STRIDE_READS_PER_WINDOW / STRIDE_READS_PER_DAY` shrink the
  rate-limit pacing so a terminal arm that would otherwise cost a full 95-read window is
  reachable in milliseconds, and `STRIDE_WINDOW_SECONDS` shortens the read window, and
  with it the wait a human sync makes for the next one, so a sync across several windows
  takes seconds. Same species of seam as `STRIDE_API_BASE`; humans never set any of them.
  A base seam set to a host its allow-list refuses fails the request loudly
  (`refused_api_base`, or a weather fetch failed with the reason) and never falls
  back to the real host.
  They can only LOWER a limit or SHORTEN the window — an override able to RAISE one would
  let a typo or a copied command line hammer Strava and get the athlete's own API app
  suspended, and lowering is all a test needs. This recipe DOES run in CI — it needs
  no network and no credential (loopback mocks, a fake token row in a sandboxed HOME).
  It runs single-shot, no retries — a flake here deserves an
  investigation, not absorption. Standing caveat: every string in the mock fixture is
  short enough to live inline in a RocStr, so this suite is structurally blind to
  heap-string bugs — a change to the sync decode/bind path must be run against real
  Strava data before it is called working.
- **Effectful `expect`s can't run under the test runner** — so `roc test` covers the pure
  modules only, and the e2e suite is a real Roc app (`tests/e2e.roc`, sandboxed HOME, no
  network) driven by `just e2e`. **Verify features with Roc expects + that harness, not
  throwaway awk/shell.** No python anywhere in this project.
- **SQL queries stay next to their row decoders** in whichever module owns the
  query (`Db.roc`, `Report.roc`, …). Only decoder-free SQL (DDL) lives in
  Schema.roc.
- **Every TEXT column read by `Sql.str` / `Sql.nullable_str` is projected through
  `CAST(... AS TEXT)`** — SQLite's dynamic typing lets a BLOB or a number sit in a TEXT
  column, and the decoder meets whatever is actually stored. `sh tools/blob-safety.sh`
  gates this on three OSes in CI and names the (file, alias) pair it cannot prove.
- Table padding is display-width (code points), not bytes — keep emitted glyphs
  monospace-single-width; no varying-height unicode blocks (they render as mush).
- In bash test code: `grep -q` + `pipefail` = SIGPIPE trap; capture output first,
  then grep the variable.
- **Never test against the live `~/.stride/db.sqlite`** — snapshot it first
  (`mkdir -p /tmp/x/.stride && sqlite3 ~/.stride/db.sqlite ".backup /tmp/x/.stride/db.sqlite"`
  — `.backup` does not create the directory, and improvising past that error
  is one step from the accident this rule prevents) and run with an explicit `HOME`.
- **e2e id assertions are positional.** Inserting a `planned_sessions` row mid-scenario
  shifts the auto-increment and breaks later fixed-id checks — find them with
  `grep -nE '\["(complete|skip)", "[0-9]' tests/e2e.roc` rather than trusting a count. Add new
  fixtures at the END of a scenario, and delete what you insert.
- **A bare `True`/`False` serializes as the STRING `"True"`** in an encode-only
  payload. Annotate the field `: Bool`; that is why `Report.roc` carries the
  annotations it does.
- **The compiler pin has one definition, and a gate holds the copies.** The pin is
  the `setup-roc` action's `roc-release` default, a roc-lang/roc release tag, read
  by `tools/roc-release.sh`. `tools/pin-check.sh` (in CI) fails on a nightly named
  anywhere under `.github`, on a setup-roc step whose version is not that input or
  whose cache is on, on a workflow or other action that reaches roc-lang, uses
  another roc action, passes its own `roc-release` or `nightly-tag`, names a roc
  binary or archive by path, or sets `ROC`/`ROC_VIZ` to anything but the bare `roc`,
  on a `roc:` field in the viz app header, and on a justfile `viz_pin` line other
  than the one naming the pinned release. Its header names the one shape it cannot
  see: an archive fetched from a URL naming neither roc nor roc-lang and run as `roc`
  from the PATH.
- **Mermaid diagrams in the README**: `<br>` and commas only; other punctuation breaks
  the render.

## The window (src/viz)

A second Roc app shares the database: the roc-ray window (`src/viz/main.roc`;
`just viz` opens it). It builds on the repo's one compiler pin, since roc-ray
names no compiler of its own; set `ROC_VIZ` to that release locally. **The window declares what it may
touch, in its own source.** roc-ray decides a filesystem grant from the TEXT
of a path, and `~/.stride` sits under a home known only at run time, so the
launcher resolves it and passes it as the first argument and the startup
config is built from argv (`App.init_for_args`). The grants are that
directory read-write, the launch directory read-only (the checkout for `just
viz`, the athlete's home for the packaged launchers, which change to it first),
four programs: `stride` for the CP fit, `sh` for the zone offset `date` reports
under the configured timezone, the coach terminal's token and paste chord, and which
coach agent the PATH holds, `powershell` for that
offset on Windows (roc-ray names no operating system to grant by, so it is declared
everywhere and run only when the `sh` script yields no offset), and `stride-term`,
the coach terminal's helper (ADR 0027), by name and as a dev checkout's build,
run only while the coach panel's flag (config `coach_panel`) is on. The coach's
agent (config `coach_agent`: Claude Code, Codex or the shell, `src/viz/Agent.roc`)
is the helper's child on its terminal and never the window's, so no grant names
it; and two
network origins, OpenFreeMap's for the map tab's street-map tiles (ADR 0015's
2026-11-19 update) and the loopback port the helper serves; and the clipboard's
read, for the coach panel's paste; captures are allowed beneath
`./captures` without a declaration. Nothing else, so a new effect in the window is a new declaration, and an
undeclared facility stops the app rather than failing quietly. Every launch
path passes the directory, and the launch directory after it so a capture's status
row can name its file by an absolute path: the `viz` recipe, the macOS `.app` launcher in
`tools/make-viz-app.sh`, and the linux and windows launchers
`tools/package-viz.sh` writes. The two apps bind different PLATFORMS
(basic-cli vs roc-ray). A package names no platform, so platform-bound effects
live in each app — each carries its own `Db` — but a package CAN hold effectful
logic that takes the platform's function as an argument. Both build on one
compiler and import two shared packages: the pure `src/core` (#458), where a
definition BOTH surfaces state goes (Fmt, Sports, Units), and `src/net`, the
HTTP handling both apps' clients share: the loopback-only seam check
(`Seam`), the send path a refused seam stops (`Client.at!`), status, header
and JSON body helpers. Each app hands `src/net` its send function — the engine
`|req| Http.send!(req, {})`, the window `|req| acc.io.http().send!(req)` — and
keeps its own request building and decoding per API (Strava, OpenMeteo,
Tiles). A definition only a single binary uses stays in that binary. Cross-surface
QUERY semantics still live in SQL views (every `CREATE VIEW` in
`src/cli/Schema.roc`; ADR 0017 says why): change
semantics in the view, never by copying its SQL into a query.

A chart in the window is described to `src/viz/Chart.roc` rather than drawn: it
owns the scales and ticks, the unit formatter, each series kind's stroke,
smoothing and fill, value labels and empty states, and every colour is a
`Chart.Role`, one per meaning, read from `Theme`'s palette. A view that imports
Chart calls no Marks series primitive itself (`Chart.findings`, run by the
gate), so a chart on the module cannot set its own texture. The map is on
it too: routes, heat passes and playback's strips are Chart lines, and the
two things it leaves to the frame, a painted picture laid into a box and a
street tile's lines, go through `Marks.picture!` and `Marks.street!`, with
the street map's colours stated as Theme tokens of their own.

Sport colours live in `Theme`'s `sport_palette` (its rows are `sport_hues`); a
new sport takes a row there, and the distance expects under it decide whether
its colour is allowed.

The window is steered and observed through bus tables in the same database —
`viz_directives` (write), `viz_focus` (read) — and it self-publishes its
capabilities at every launch; `stride viz --json` serves them and is the
discovery source for steering (view numbers, directive fields, staleness),
never a doc's copy. `docs/viz.md` is the reference for all of it.

The e2e suite cannot run the window (it is a GUI): its viz passes play the
window's part by seeding exactly what the window would write. `just viz-bus`
(`tools/viz-bus.sh`) runs the real window headless, drawing nothing, against a
fake home with a series and a plan, writes directives and reads back what the
window wrote, which is where the bus contract the window judges is proven;
CI's linux viz job runs it on the binaries it links. CI links the
window on every OS, proves the packages carry and seed what it reads, and
starts the packaged linux window under Xvfb, where it must land its boot
load and capture the form board through its own bus; the hosted macOS and
windows runners have no OpenGL context, so starting the window there is
verified on a real machine. A window-side behavior change still needs a
live `just viz` run before it is called working: the start proof reads an
empty database.

**Every view runs against fake athletes, one per data shape.**
`tools/fake-athletes.sh` builds each as a sandboxed home through the path
an athlete's data takes: the e2e mock (`E2E_MODE=mock` with
`E2E_FIXTURE_DIR`) serves the shape as Strava's activity list, streams,
routes and laps on a loopback port, and `stride auth`, `sync`,
`strength import`, `rate` and `analyze` store and score it; the mock's
token is deleted afterwards. The nopower shape is built by the stride 0.29.0
release, so the window opens it on an older schema and must migrate before
it reads. The shapes: a new athlete, a cyclist with no power meter and one
month of indoor power, a phone-only runner, heart rate alone, lifting
alone, a rower, a flat history, a six-month break, one sport only, a long
history of every sport, a swimmer and a beginner. Every shape but the flat
one and the beginner trains as most athletes do (sessions of 30 to 120
minutes, most of them easy, a hard one or two a week with 5 to 20 minutes
at threshold, some moderate); the flat one makes every session hard on
purpose, and the beginner never trains hard: five months of three or four
easy sessions a week, her heart rate never above the zone 3 ceiling her
zones set from Tanaka's age formula through `stride setup max_hr=`, runs
and run/walks from Couch to 5K recorded by a Garmin in Smart mode (samples
mostly 8 to 20 s apart), indoor rides on a smart bike with power, a few
rows and rated and unrated lifts, and her build fails unless her stored
sessions hold no second in zone 4 or 5 and her stored runs keep that
spacing. The phone-only runner's
runs are recorded as a phone's GPS records them (samples 1 to 3 s apart,
distance in 7 m steps, stops recorded and paused), some holding five
repeats, and its build fails unless `analyze` finds each threshold block
and each repeat where it is and nothing in a steady run. The swimmer swims
in 25 m and 25 yd pools in sets with rests at the wall, one sample per
length and a lap per interval and per rest, and in open water on a wrist's
sparse, jumpy GPS; `shape_swimmer` in the script cites the source of each
of those shapes. `tools/viz-shapes.sh` starts the real window on
each and captures views through the bus, every career page by pressing F;
a directive that does not close `applied` with a fresh PNG fails it. `just
viz-shapes` runs both on macOS into `captures/shapes/`; CI's linux viz job
runs them under Xvfb for the form board, the power tab, both weeks modes,
every career page and the lifts tab, and uploads the PNGs as the
`viz-shapes` artifact. The pure half is `src/viz/Shapes.roc`, run by
`just viz-test`: the same shapes as models, held to the label gate and
to four more properties (no axis repeats a tick label, no value is
written twice over one point, no number prints as NaN or infinity, and a
view with nothing to draw says so with no measured-looking 0% or 100%). A
new view or mode joins both: its fixtures in `Shapes.roc` and its id in
the CI step's view list.

## Idiomatic Roc (and the traps that actually bit us)

Language- and toolchain-level, as opposed to the stride-specific conventions above.
These are measured toolchain behaviors, not style opinions.

### Shaping data

- **Records are immutable and `{ ..r, f: v }` only UPDATES fields — it cannot ADD one.**
  To widen a record, construct it explicitly field by field (see the `enriched` build in
  `Plan.roc`).
- **`Str` has no ordering operator.** `a < b` on two `Str`s fails with MISSING METHOD.
  Compare numbers, not strings: parse to a day number
  with `Metrics.date_str_to_days` and compare `I64`. Note SQL does NOT share this
  restriction — SQLite happily compares `target_date` as text, which is exactly why a
  stored date must be canonical `YYYY-MM-DD` (`Metrics.is_canonical_date`).
- **`==` on floats compiles and compares exactly.** A fractional literal that only
  arithmetic and `==` constrain defaults to `Dec`, a decimal, so `0.1 * 3.0 == 0.3`
  holds; in `F64` it does not, and `0.1.F64 * 3.0 == 0.3` is false. An expect on a
  computed `F64` uses a tolerance: `(x - y).abs() < 0.001`. `abs` is a method; there
  is no `Num.abs`, and reaching for it fails the build with DOES NOT EXIST.
- **A float literal whose type nothing fixes has no methods.** A method call does not
  wait for the `Dec` default: in `(4.0 / 3.0).pow(3.0)` no annotation or argument
  decides the literal's type, so `.pow` fails with MISSING METHOD ("this number's type
  never resolved"). A suffix on one literal, `4.0.F64`, fixes it.
- **A plain record type is never a nominal type with the same fields.** A record
  literal written where `Draw.Vector2` (roc-ray's `Math.Vec2`) or `Draw.Rect` is
  expected becomes one, but a value whose annotation says `{ x : F32, y : F32 }` stays
  a plain record and fails with TYPE MISMATCH when handed to a draw call. Annotate
  points and rectangles that reach roc-ray with its types (`Geo.Pt`, `Labels.Pt` and
  `Marks.Pt` are `Math.Vec2`); a module that draws through Marks uses `Marks.Pt`,
  since the marks guard refuses any `Draw` type there but `Draw.Frame`.

### Performance

- **`List.sort_with` degrades to O(n²) on already-sorted input.** That is the common case
  for streams, which arrive sorted, so the worst case is the default case — bad enough
  to read as a hang. Check first and sort only if needed — `Metrics.ascending_by_t` /
  `sorted_by_t`.
- **Never accumulate with `List.concat([x], acc)` inside a fold** — it copies the whole
  accumulator every step, so it is quadratic. Fold and prepend instead
  (`Render.reverse_list`). Harmless behind a `LIMIT`, fatal the moment the query is
  unbounded.

### Compiler behavior that reads like a bug

- **`if` without `else` is legal as a STATEMENT, required as an EXPRESSION.**
  Without an `else` the `if` has type `{}`, so one used as a value fails with TYPE
  MISMATCH. So a guard with more code after it drops the `} else {}`, and one
  that IS the block's value keeps it — which is why the draw loops are full of
  them, each being the lambda's tail. Adding a bare `{}` after such an if turns
  it into a statement, trading one noise for another; leave those alone.

- **A compile-time-known condition is a warning, and a warning fails every gate.**
  `if False { … }` raises UNCONDITIONAL CONDITION, and roc exits 2 on any warning, so
  a guard stubbed off that way fails `just test` and CI rather than running as a
  negative control. Delete the guard instead — that is the truer pre-fix state anyway.
- **Interpolating a compile-time-constant `""` can crash the backend** in `str_concat`
  (heap-corruption SIGABRT, same class as #32). Bind values rather than splicing optional
  fragments into SQL; a bound `:flag = 0/1` in the WHERE beats a conditional string.

### Testing

- **Effectful `expect`s don't run under the test runner** — pure expects cover the pure
  modules; everything effectful goes through the e2e harness.
- **`roc test` caches.** A rerun of unchanged code is answered from the cache with the
  same summary line a fresh run prints; `--no-cache` forces every expect to run. Prove
  new expects run by breaking one and watching it fail.
- **`roc test` counts an expect that does not compile apart from passes and failures.**
  The summary reads `N passed / M failed / K compiler errors` and the run exits 1, while
  every expect that did compile still runs and is counted. The exit code is the verdict;
  a pinned count, as the viz wrapper keeps, catches expects that quietly stop existing.
- **`roc test --main=src/cli/main.roc <module>` runs every expect reachable from the app**, not
  just that module's — so the number it prints is not that file's test count.
- **The e2e harness aborts at the first failing `check!`.** A negative control that
  reverts two fixes at once only ever proves the first one. Revert one at a time.
- **Prove a test before trusting it**: revert the fix, watch it fail, restore — a
  test that passes against reverted code guards nothing.

### Platform APIs

- **Verify against the docs before writing** (basic-cli 0.28 docs, or package source in
  `~/.cache/roc/packages/`) — alpha APIs drift.
- **The engine reaches SQLite only through `src/cli/Sql.roc`.** Each call opens its own
  connection, so statements that must share one (BEGIN … COMMIT) go through
  `Sql.transaction!`; a BEGIN sent through `Sql.execute!` ends with its connection.
- **`Sql.query!` on a row that may not exist fails the command.** Use `query_many!`
  and match the empty list — this is how config loading must read any possibly-absent
  key (a zero-row `query!` returns `Err(NoRowsReturned)`, so an unhandled `?` exits 1).
- **SQLite type affinity bites**: INTEGER columns reject `Sql.f64` decoders — `CAST(…
  AS REAL)` in the SELECT when unsure.
- **Bind values; never splice text into SQL.** (The platform double-free that once
  forced a splice workaround is fixed in basic-cli ≥ 0.22; #105/#130/#131 hold the
  full forensics if a heap bug ever recurs.)
- **A crash at a host-boundary symbol names where corruption SURFACED, not where it
  was caused** — a backtrace can accuse the HTTP layer while the cause is the bind
  path. Bisect by removing one ingredient at a time, and reach for guard-malloc early
  (`DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib` under lldb): it makes
  use-after-free deterministic and faults at the culprit instruction instead of the
  next victim.
- **Verify anything touching sync decode/bind against real Strava data**, not `just
  test` alone — the mock's inline-RocStr fixtures cannot exercise heap-string paths,
  so a mock-only validation proves nothing about real payloads.

### Style

- **Layout is `roc fmt`'s.** Run `just fmt` before committing; CI's `fmt` job runs
  `roc fmt --check src tests` and fails the PR on any file it would rewrite. A
  gate or e2e probe that greps source must not anchor on indentation, on where a
  string literal starts, or on whether an `if` condition has parentheses: the
  formatter decides all three.
- **If/else brace style:** braceless when both branches are single short
  expressions (`if (stamp == 0) Null else Integer(stamp)`; `roc fmt` adds the
  condition's parentheses); braces the moment a branch has a local binding,
  spans lines, or nests another if/match.

## Product invariants (enforced by code and/or e2e — keep them true)

- **Every number is the published method or a labelled best approximation, never a
  convenience fallback; each value has one source; a change to a number is checked on a
  beginner, an intermediate and a trained athlete, every fake-athlete shape and real data;
  and data no history has is synthesized in the fake-athlete generator.** ADR 0026 states
  the rule and what each part requires.
- **An athlete who never trains hard gets useful numbers, and a reason for every missing
  one.** ADR 0026 holds every change to it; the `beginner` fake athlete is that athlete.
- Machine JSON: **absence is FLAGGED or DISCRIMINATED, never silently zeroed** (ADR 0009,
  whose three classes this summarises — `src/cli/Output.roc`'s comment block is the contract of
  record). *Impossible-zero* fields keep 0 as the magnitude and ship a `_known`
  companion decoded from the STORED NULL (`CASE WHEN … IS NULL`) — `np_w`/`power_known`,
  `avg_hr`/`hr_known`. (`ftp_used` is impossible-zero but ships NO flag: analyze always
  BINDS it — never NULL, and 0 when the sport has no derivable FTP — so a NULL-decoded
  flag would be all-true. Readers discriminate on `ftp_used > 0`, as `doctor` does.) The zone vector is the
  exception that proves the rule: `zones_known` is `COALESCE(hr_samples_total,0) > 0`, a
  count test rather than a NULL test, because an all-zero zone vector is ambiguous —
  which makes it an *ambiguous-zero* discriminator, not an impossible-zero flag.
  *Both-possible* fields always carry `_known`, and there the flag IS the null —
  `decoupling_pct`, `form_delta_7d`, `hr_drift`, `rec_drop`, and `form_tsb` **in
  `analyze`** (summary ships `form_tsb` bare — it is always computable there). *Ambiguous zeros* get a discriminator rather than a flag: `tss: 0` is read through
  `load_model`, and the zone vector through `zones_known` (described above). The engine never invents a value; human
  tables still render `-`.
- Machine JSON is a **versioned envelope** — success `{schema_version, data}`, error
  `{schema_version, error:{code, message}}`. Bump `json_schema_version` when the WRAPPER
  changes, or when a payload field is REMOVED or retyped. **Adding** a field does not bump
  it: the version describes the envelope, not the keys inside `data`, and a consumer
  reading known keys is unaffected by a new one appearing (precedent: `converged`, 9c67470).
  That is true of a READER and false of a VALIDATOR — `additionalKeys: false` makes an
  added key fail — and ADR §9c resolves which one 1.x promises.
  Deterministic (no timestamps) so golden fixtures stay stable.
- **Load is a mixed model, not "TSS"** — power/HR score in TSS, rated strength/HIIT in
  session-RPE. Don't relabel the blended total "TSS"; each metrics row carries
  `load_model` (provenance). Confidence is DERIVED from it at read time, not stored —
  the `load_confidence` column existed until v8 and was dropped for being derivable —
  and the mapping is high = measured power OR distance-measured pace (`rtss`, or
  `erg_pace`, an erg's pace scored as the Concept2 watts it restates, ADR 0003), medium =
  HR/RPE, low = relative-effort OR `imputed` (a session with no signal, filled from the
  athlete's own median for its sport, ADR 0003) OR `calibrated_hr` (an unrated
  strength-class session's heart-rate load scaled by the athlete's own ratings, ADR 0003) OR
  `erg_unverified` (an erg row's watts scored against an FTP read on another scale, ADR 0003),
  none = unscored. `doctor` reports the distribution.
- One **open** planned session per date; lifecycle open → done/skipped (never
  delete). Rest days complete WITHOUT an activity id; every other type requires
  one — done means evidence.
- **Four data tiers, four recovery stories**: mirror tables (`activities`,
  `streams`, `routes`, `laps`, `map_tiles`, `weather_days`, `weather_fetch`) are re-pullable: sync rewrites an activity each time it is
  listed, a deleted stream, route or laps row is fetched again, the window fetches a deleted `map_tiles` tile again when its view next needs it, and a deleted forecast costs one fetch — design freely (`stream_retries`,
  sync's count of stream fetches that would not decode, is deletable too: deleting
  it costs at most three more reads per id); computed tables
  (`activity_metrics`, `activity_segments`, `daily_load`) rebuild from `analyze`; judgment tables
  (`planned_sessions`, `config`, `ratings`, `events`, `threshold_tests`) exist ONLY here — human input must
  NEVER be a column on a mirror table (a re-sync would silently wipe it);
  coordination tables are disposable. The window's bus: `viz_directives` and
  `viz_focus` are recreated by the window's next poll (about a second); a
  directive expires 600 s after it is written, and the focus row goes stale
  after 90 s — deleted at once when the window quits by ESC, left to age out
  when the OS closes it. `viz_focus_error` holds the window's last failed focus
  write, current only while no write has landed after it, and the next poll
  recreates the table when it is deleted. `viz_capabilities`, `viz_views` and
  `viz_fields` are rewritten wholesale at every launch and only then. No
  analytics command reads the bus tables; `stride viz` relays capabilities and
  focus read-only, and `stride viz tick` drives the directive lifecycle
  headless, the same writes the window makes. `sync_lock` holds the one sync
  running on the database: the sync deletes its row when it ends, and a row
  whose holder has not renewed it for `Strava.sync_lock_stale_secs` (a killed
  sync) is claimed by the next sync, so deleting it by hand only lets a second
  sync start beside a running one. None of these is judgment: nothing in them
  is human input, and nothing in them survives its own freshness window.
  The window's layout sits outside the four: `viz_state` holds the coach
  panel's open state and split as the athlete left them, and the reason and
  time of a failed save until a later save succeeds. The layout is the athlete's
  input and has no freshness window, so no sync, analyze or bus poll writes
  it; it is not training judgment either, and losing the table costs only the
  layout, which returns to its defaults (the panel closed, split 5/8 and 3/8).
  It never belongs in `config`.
- **Session-RPE load is `hours × RPE × 10`** (1h @ RPE 10 = 100, TSS-commensurate
  by construction). Never "simplify" to Foster's raw minutes — ~6× too large,
  corrupts CTL/ATL. Strength-class sports rank the athlete's rating above HR;
  endurance ranks measured power/HR first (`Sports.class`).
- HR samples outside 35–220 bpm are junk — filtered at analyze. The same bound is applied
  again at report time (`Metrics.valid_hr`), which is what keeps an 18 bpm average from being
  scored as the GROUP's best EF. From #311 it is applied to `avg_hr_scored`, not to the stored
  `avg_hr`: when the surviving in-band samples span at least half the LONGER of the stream's own extent and the session's moving time, the engine scores from the
  MEAN of that stream's in-band samples, because a stored average computed from a lossy stream
  can be plausible and still wrong — the plausible-but-wrong average is the common
  failure, not the impossible one. A stored value is still what the bound sees when no usable stream exists, and still
  what the display surfaces publish beside it — `progress`, `activity` and `activities` carry both fields, `plan` and `top hr` only the stored one.
- `activity_metrics.ftp_used` drives auto-recompute on FTP change — any new metric
  input must join that invalidation story.
- CTL/ATL/TSB extend through **today** (rest days decay fatigue in the engine).
  "Today" is the **local** calendar day; the platform clock is UTC-only, so without
  a local anchor, users west of UTC get a phantom "tomorrow" row each evening. The
  anchor is resolved by `resolve_time_mode!` with precedence **timezone >
  utc_offset_minutes > UTC**: config `timezone` (IANA, e.g. America/Chicago) reads
  the DST-correct offset for *today* from the operating system — on macOS and
  Linux the system tz db (`/usr/share/zoneinfo` gate + `date +%z`), on Windows,
  which has neither, PowerShell's `TimeZoneInfo` for the Windows id CLDR maps the
  name to (`core.Zone`, its table generated from `tools/cldr/` by
  `tools/windows-zones.sh`, which `--check` holds in CI); config
  `utc_offset_minutes` is a fixed fallback. An unknown or unmapped timezone name
  never silently becomes UTC — it falls back to the fixed offset and `doctor`
  reports `time_ok:false`. (Historical per-activity dates already use Strava's
  civil date, so only the today boundary needs this.)
- Metric invalidation (recompute triggers): **derived-threshold change** — `ftp_used`
  for power and `threshold_pace_used` for pace, both period-anchored and compared the
  same way (the pace one keys on exact `sport_type`, not family) — **HR zone
  change** (`zones_used` signature), **stream arrival** (store_streams! deletes
  metrics), **activity-input change** (each metrics row stores the inputs it was scored from — `mt_used`, `aw_used`, `sport_used`, … — and analyze compares them value by value, like `ftp_used`. `sync` does NOT delete metrics: it re-lists a rolling 30-day window every run and cannot tell an edit from a no-op, so invalidating there wiped a month of metrics per sync), **rating change** (rate! deletes the rated session's metrics; a rating added or changed also moves every calibrated lift, earlier or later, whose 20 nearest rated lifts it is among, because `Analyze.calibrate_unrated!` recomputes every unrated strength-class session's calibration on every analyze and compares it with the stored load, as analyze compares the `*_used` columns, so that row is rewritten and never deleted), **erg scale change** (an erg row stores the `erg_scale` it was scored with, read from the `erg_ratio` of its 20 nearest rows that record both watts and distance; once the passes settle, `Analyze.erg_rescale!` marks every row whose stored scale is not the one those ratios now give by zeroing its `metrics_rev`, and the passes run again). Any new metric
  input must join this story — `ftp_used`/`threshold_pace_used`/`zones_used`/`metrics_rev`/the `*_used`
  input columns are all compared in `compute_missing_metrics!`'s WHERE; only the
  stream-arrival and rating paths DELETE the row. An activity edit does NOT delete:
  `sync` cannot tell an edit from a no-op, so analyze detects it by comparison.
  **Bump the `metrics_rev` constant whenever Metrics math changes** — config
  provenance can't see algorithm changes. Every metrics row also records WHICH
  ladder rung scored it (`load_model`).
- Schema changes: bump `schema_version` (in `Db.roc`, alongside `run_migrations!`) and
  add the migration there; `ensure_schema!` (via open_db!) applies it on next command.
  (Constant locations: `schema_version` → Db.roc · `metrics_rev` → Analyze.roc ·
  `json_schema_version` → Output.roc · release `version` → main.roc.)
  **Pre-1.0 the schema is NOT a stable contract** — break it freely (retype columns,
  DROP+recreate the mirror/computed tables, or reset the db) when that's simpler than
  a careful migration. Don't harden migrations against versions no real db is on. The
  ONLY hard rule: never silently destroy judgment-tier data (`ratings`, `events`, `threshold_tests`,
  `planned_sessions`, `config`/tokens) — it can't be re-derived. See ADR §6.
  The bus tables are the opposite case: the e2e suite poisons them, pins doctor
  and summary unmoved and plan still answering, then drops them and pins
  summary again.
- Training weeks are **Monday–Sunday**.
- Human output philosophy: numbers in tables, meaning in legends, conclusion in a
  verdict line. No graphs — that experiment ran and failed; don't reintroduce.

## Repo & CI

`github.com/eschizoid/stride` (**public**). Remote is SSH — the gh OAuth token lacks
workflow scope for pushing workflow files. Four workflows: `build.yml` (check + pure
tests on linux/macOS/Windows, then build + e2e on macOS), `release-please.yml`
(automated releases, below), `manual-release.yml` (dispatch-only re-cut), and
`verify-arm64.yml` (dispatch-only linux-arm64 re-check).

- **No agent-session links in PR or issue bodies** — a claude.ai (or any
  agent-console) session URL is noise to every reader of a public repo and
  dangles once the session ends. Commit-message trailers are fine; bodies
  are not.
- **Normal git history on `main`** — commit normally, push fast-forward; never amend
  or force-push a shared branch.
- **`just command-claims` holds the docs to the command table.**
  - Every `stride <cmd>` a doc NAMES is a claim that the binary HAS it; the oracle is
    `stride --json --help`, the same machine-readable table `just schema-check` uses.
    One direction only — a doc naming a nonexistent command fails; a command no doc
    mentions is a coverage question and is deliberately not checked.
  - A doc may legitimately name a command the binary lacks — "`stride backfill` was retired" is TRUE, and stripping its backticks to satisfy the linter would degrade the doc to serve the tool; this line opts out that way. <!-- command-claims: quoting -->
    The opt-out is an HTML-comment marker (spelled `command-claims:
    quoting`); the marker count is pinned in the script, so adding one is
    deliberate — and this bullet's own marker keeps the opt-out exercised rather
    than sitting untested behind a pin of zero.
- **`just skill-shapes` holds SKILL.md's payload shapes to the schemas.**
  `command-claims` resolves command NAMES; this resolves payload KEYS — the failure
  it guards is silent in the direction that matters: an agent given an undocumented
  field does not error, it simply never uses it.
  - Membership lives in `tools/skill-shapes.pins`, checked in — NEVER measured from
    the document, because a measured denominator turns the check off under exactly
    the drift it should catch. Refreshing the pin (`sh tools/skill-shapes.sh
    --refresh`) is the moment someone decides whether a new field belongs in
    SKILL.md.
  - Two directions, prose included. Schema→doc checks each required field of a
    `doc`-pinned object against every line documenting that command, with the
    invocation cell stripped so an argument placeholder like `[date]` cannot satisfy
    a payload field. Doc→schema checks every `{...}` literal's key set for being a
    SUBSET of some single schema object — attribution-free on purpose, since
    attributing a literal to whichever command its line mentions mis-files prose,
    and reading table rows only goes blind to every literal in prose (`config
    unset`'s `{key, removed}` has no table row at all).
  - Known gap: `analyze`'s literal spans a paragraph break, so the line-scoped
    extractor never runs its doc side — the object stays pinned, so a schema change
    still fails the gate.
  - Both counts (`EXPECT_PINNED`, `EXPECT_LITERALS`) are asserted exactly, not as
    floors: under a floor, a reworded row or deleted schema stops matching while the
    gate prints the same clean line a healthy tree prints.

## Releases (release-please)

Releases are automated by **release-please**, driven by **Conventional Commit** messages
on `main`. You never tag or edit the version by hand.

- **Version lives in `src/cli/main.roc`** (`version = "stride X.Y.Z" # x-release-please-version`)
  and `.release-please-manifest.json`. release-please bumps both — **do not hand-edit the
  version for a release.**
- **Commit types → version bump** (config sets `bump-minor-pre-major` only — the
  bump-patch-for-minor-pre-major flag was deliberately REMOVED so features bump
  the minor pre-1.0):
  - `feat: …` → **minor** (0.1.0 → 0.2.0)
  - `fix: …` → **patch** (0.1.0 → 0.1.1)
  - `feat!: …` / `BREAKING CHANGE:` footer → **minor while on 0.x** (breaking does NOT
    auto-jump to 1.0.0 — that's deliberate). After 1.0.0 it bumps major.
  - `chore:` / `docs:` / `ci:` / `refactor:` / `test:` / `style:` → **no release**
  - Force an exact version (e.g. deliberately cutting 1.0.0) with a `Release-As: 1.0.0`
    footer in any commit body.
- **Commit subjects become the release notes** — write them as user-facing changelog
  lines, not internal shorthand. Notes are generated from commits, not from CHANGELOG prose.
- **The flow:** commit conventionally → release-please keeps an open "release PR" with the
  pending version + notes → **merge that PR** → it tags `vX.Y.Z`, creates the GitHub
  release, and the build/upload jobs attach the platform binaries. CLI targets: linux-x86_64,
  linux-arm64 (needs the explicit `roc_target: arm64musl` the workflow passes — left
  to itself the build detects arm64v1musl and fails; dispatch-only re-check in
  `verify-arm64.yml`), macOS arm64 + Intel, and windows-x86_64 (basic-cli ships an
  x64win host; `OsStr.display` decodes the `WindowsU16s` argv arm), named
  `stride-cli-<target>`, the windows one with `.exe`. Desktop APP
  artifacts ship beside them: macOS `.app` zips (both arches), a linux tarball and a
  windows zip, each carrying the viz binary, the `stride` command (the same target's
  CLI asset, byte for byte: the app jobs package the build job's artifact), brand
  fonts with their licences, Lucide's and the CLDR zone table's (Unicode), the splash's mark, the streak flame and the
  plan's weather icons (`img/splash-mark.png`, `img/flame.png`, `img/weather/*.png`),
  and a launcher that puts the package's command first on the
  window's PATH, so the window's `Command("stride")` grant runs its own release's
  command, and seeds `~/.stride/fonts` and `~/.stride/img`. The linux and windows
  packages also carry an install step the athlete runs once, which puts the app in
  the system menu with its icon and the package's command on the PATH: linux
  `install.sh` writes a desktop entry and the 256 px icon under `~/.local/share`
  and links `~/.local/bin/stride` when that name is free, windows `install.cmd`
  writes a Start-menu shortcut (required) and a Desktop one (skipped when that
  folder is missing), each carrying `stride.ico` and running `stride-app.bat`
  through cmd, minimized, and adds the package's `bin` to the user's PATH;
  `STRIDE_APP_START=0` keeps either from starting the window. The one-line
  installers, `install.sh` (macOS, linux) and `install.ps1` (windows), install the
  command and, when asked, the app, and update both in place;
  `tools/install-check.sh` and `tools/install-check.ps1` prove them in fake homes,
  in `build.yml`'s `install-script` job against the published releases and in the
  viz jobs against the packages the job just built. All three
  platforms match: `img/make-icons.sh` (macOS `sips`) renders every icon from
  `img/stride-icon.png`, the 512 px master, as the frame alone, masked at the
  target size just inside its outer edge and sized to each platform's grid (macOS
  and linux 80.5%, Apple's tile and GNOME's keyline; windows 87.5%, its 42-of-48
  grid), each transform stated once in the script. It renders the splash's mark,
  `img/splash-mark.png`, from the same master as the S-and-summit alone, every
  other pixel transparent, so the mark floats on the splash's clear with no tile
  edge. The windows and linux icons and the mark are committed;
  `tools/make-viz-app.sh` renders the macOS iconset through it at build time. It
  pins the hashes in `img/stride-icons.sha256`, and with `--check`, which CI's
  macOS job runs, fails when an icon or the mark is not the master's by its
  transform or carries a light edge fringe;
  every launcher carries the macOS launcher's
  `step:`-marked steps; every package ships exactly
  `assets/fonts`. Each package job fails when its package lacks or alters the
  command, a font, image, icon or install step, when an icon hash or a launcher
  step drifts from the macOS app, when the desktop entry is malformed, when its
  launcher finds another `stride` before its own or does not seed a fake home, or
  when its install step does not register the app or put the command on the PATH.
  `tools/package-viz.sh` builds and proves the linux and windows packages
  and proves the macOS bundle, and on every pull request `build.yml`'s viz
  jobs run it on the package or bundle they just built. `viz-link-linux`
  packages, seeds and installs the linux app, then starts its launcher
  under Xvfb, rendered in software by Mesa's llvmpipe, and fails unless the
  window comes up, lands its boot load and writes a capture of the form
  board through a `viz_directives` row, printing what it ran, why the wait
  ended and what the window logged. `viz-app-macos` runs the release's own
  bundle checks (`macos verify`: the launcher, the window and its
  signature, the command and, on arm64, its signature, the
  graphics-switching key, fonts, images and launcher steps; the release
  adds only the arch and the tag's version), its seeding proof and its
  install. `viz-link-windows` packages, seeds and installs the windows app.
  The hosted macOS and windows runners have no OpenGL context, so no job
  starts the window there; that is verified on a real machine. So a
  packaging defect on any platform, or a linux window that does not start,
  fails a PR rather than a release. Linux arm64 ships the command alone:
  the roc-ray release the window names lists hosts for x64mac, arm64mac,
  x64v1glibc and x64win, so a build of the window for arm64musl or
  arm64glibc stops at roc's "unsupported target" before it compiles
  anything, and install.sh offers the app on linux x86_64 only.
  `fail-fast: false` plus a `!cancelled()` upload means one bad target still lets the
  others attach.
- **Never cut a release without Mariano's explicit go-ahead** — landing feats on main is
  fine, but merging the release PR / tagging waits for a clear yes.
- **GOTCHA — never write `feat:`/`fix:` as literal text in a commit _body_.** release-please
  scans the body and invents a phantom feature from it.
  Keep conventional tokens only in the subject line; reword prose (e.g. "conventional commit
  prefixes", not "feat:/fix:").
- release-please needs the repo setting *Actions may create and approve PRs* (enabled via
  `gh api -X PUT repos/eschizoid/stride/actions/permissions/workflow -F can_approve_pull_request_reviews=true`).
- Release notes carry release-please's default commit/compare **URL links** (a known
  tradeoff of the automation vs. the old hand-curated link-free notes).
