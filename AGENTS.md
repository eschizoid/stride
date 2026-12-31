# Agent instructions for stride

> **One file, every agent.** `AGENTS.md` is the canonical instruction file, read from the repo root by Codex and the
> other tools that follow the convention. Claude Code reads `CLAUDE.md` instead, so the repo tracks a one-line
> `.claude/CLAUDE.md` whose whole content is the import `` `@../AGENTS.md` `` (backticked here so this sentence is not
> itself an import: Claude Code expands that syntax recursively, relative to the importing file). Edit this file; the
> shim never carries content. Do not add a root `CLAUDE.md`: both locations load, so a second import doubles this file
> in context.
>
> The coaching skill has one copy, the folder `skills/stride/`: a short core, `SKILL.md`, that every session reads, and
> one file per subject under `references/`, each linked from the core and read only when a task needs it. e2e checks
> that no repo-local shim (`.claude/skills`) exists, that the core stays under the 24,000 bytes Antigravity inlines, and
> that the core links every reference file. Claude Code loads it as a plugin (`.claude-plugin/plugin.json` and
> `marketplace.json`; `/plugin marketplace add eschizoid/stride`), Codex through `.codex-plugin/plugin.json`, and
> Antigravity through `.antigravity-plugin/plugin.json` (`agy plugin install https://github.com/eschizoid/stride`), the
> place Antigravity reads a manifest in a repository that ships other tools' plugins too. The three manifests resolve
> the same `skills/` folder, release-please writes their versions, and e2e holds the versions to the release manifest
> and the four descriptions equal.

stride is a local-first, deterministic training analytics engine in **Roc**, with Strava as one ingestion layer. The
engine computes every number; an LLM coach (you, through the skill) reads its JSON, adds judgment and writes the plan
back.

## First rules

Know these before touching anything.

- **Never do training math yourself.** Read stride's numbers and add judgment.
- **Read ADR 0000 before proposing an architectural change**, and do not relitigate what an ADR settles (docs/adr/).
- **Never touch the live `~/.stride`.** Snapshot it and run with an explicit `HOME`:
  `mkdir -p /tmp/x/.stride && sqlite3 ~/.stride/db.sqlite ".backup /tmp/x/.stride/db.sqlite"` (`.backup` does not create
  the folder). `just schema-check` runs against the REAL `~/.stride` and migrates it, so snapshot before running it too.
- **Work in your own worktree.** Never build or run stride in a checkout that `~/.local/bin/stride` points into.
  `just install` COPIES the binary to `~/.local/bin/stride`, so a build elsewhere never changes the command the shell
  runs.
- **Never write the system clipboard, never change display or power settings, and never take focus from anything but the
  window under test.**
- **Test, read, then commit, as separate commands.** Never chain `just test && git commit`: a mid-chain failure commits
  red. Don't run `just e2e` after a failed build; it would pass against the stale binary.
- **Database changes go one at a time.** Work that bumps `schema_version` or `metrics_rev` runs alone and merges in
  sequence; other work may run in parallel.
- **Open work lives in GitHub issues, shipped work in git history.** Anything another agent would need goes here or in
  the issue, never in one tool's memory. No scratch file describes work. A root `PLAN.md` may hold SEQUENCING only, as
  pointers, scanned by `just issue-claims` like any other doc, and deletes itself when the sequence is done.
- **No python anywhere in this project.** Verify with Roc expects and the e2e harness, not throwaway shell.

## Build and test

```bash
just test      # pure expects, then a fresh build, then the offline e2e suite
just build     # ./stride at --opt=dev; STRIDE_LINKER= is an escape hatch
just install   # build, then copy ./stride to ~/.local/bin/stride
just fmt       # roc fmt over src/ and tests/
```

- **Toolchain:** the Roc release named by the `roc-release` default in `.github/actions/setup-roc/action.yml` is the one
  compiler pin for both apps; `tools/pin-check.sh` holds every copy to it. basic-cli 0.28 for the engine,
  basic-webserver 0.22 for the e2e harness in `tests/`, roc-ray for the window, builtin JSON. Every recipe that runs roc
  first runs `tools/roc-version-check.sh`, which names the fix when the PATH's `roc` is not the pin; `ROC=` and
  `ROC_VIZ=` name an explicit one.
- **Prerequisites:** `just`, `jq`, `sqlite3`, `gh`, the pinned Roc, for `term/` the Zig release `term/build.zig.zon`
  pins, and for Markdown the pinned rumdl (`sh tools/rumdl-install.sh ~/.local/bin`).
- **Build with `--opt=dev`** (seconds rather than minutes), as `just build` and CI do. A release ships `--opt=speed`,
  which `.github/workflows/optimised.yml` proves on every commit to main; measure speed on that build, never on a dev
  one.
- **Flags take `=`, never a space:** `--output=x`, `--main=x`, `--opt=dev`.
- More on the compiler and its traps: docs/roc-new-compiler-notes.md.

## Before pushing

A green `just test` is not a green build. The gates below are the jobs of `.github/workflows/build.yml`
(`tools/roc-version-check.sh` runs locally only); run each one your change can reach. Each script's header is its full
statement: what it checks, what it cannot see, and how to move its pins on purpose. The test and decode gates keep no
count to edit. Each compares what the source declares with what ran: `tools/expects-ran.sh` (through `just test` and
`tools/roc-viz.sh`) matches every expect against the runner's per-test report, `tools/e2e-checks.sh` every check in
`tests/` against the reports its drivers print, and `tools/blob-safety.sh` every decode against what its scan read.
`tools/test-baseline.sh` then holds the declared counts against the base branch: adding a test or a decode edits no
file, and removing one fails unless the branch's commits (merges left out) state it in a line
`Removes-tests: <kind> <count> <why>`, the kinds and their counts named in the script's header; a squash merge keeps
those lines in its body.

Each gate below names its script, then in parentheses the recipe that runs it, then what it guards. None needs the
network unless its entry says so.

- `tools/roc-version-check.sh` (every roc recipe): the `roc` in use is the pinned release.
- `roc check src/cli/main.roc` (`just check`): the engine type-checks, `main.roc` included (it carries no expects).
- `roc test` (`just test`): every pure expect, then a fresh build and the offline e2e.
- `tools/expects-ran.sh` (`just test`, through `tools/engine-tests.sh`, and `just viz-test`): every expect an engine
  module or the window declares is one the runner reports passing.
- `tools/test-baseline.sh` (`just test`, `just e2e`, `just viz-test`, `just blob-safety`): the declared tests and
  decodes are no fewer than the base's, except by what `Removes-tests:` lines state, per kind and count.
- `tests/e2e.roc` and its modules (`just e2e`, `just e2e-sync`): the offline suite; the drivers against loopback mocks.
- `tools/e2e-checks.sh` (`just e2e`, `just e2e-sync`): every check the modules in `tests/` declare reported passing as
  many times as the source runs it; a name defined once across them, and no call qualified by its module.
- `roc fmt --check` (`just fmt-check`): every `.roc` file is in formatter form.
- `tools/skill-shapes.sh` (`just skill-shapes`): the skill's payload keys (SKILL.md and its references) against
  `schemas/v4/`.
- `tools/blob-safety.sh` (`just blob-safety`): every TEXT decode is one the scan reads, and is projected through
  `CAST(... AS TEXT)`.
- `tools/adapter-fixtures.sh` (`just adapter-fixtures`): strength adapters registered, ordered and sampled.
- `tools/windows-zones.sh --check` (`just windows-zones`): the Windows zone table is what CLDR's files generate.
- `tools/exercise-catalog.sh --check` (`just exercise-catalog`): the exercise library the engine searches is what the
  demo's `assets/demo/data/catalog.json` generates.
- `tools/emoji-atlas.sh --check` (no recipe; CI, through `tools/package-viz.sh`): the coach panel's emoji atlas is the
  size its table in `src/viz/EmojiSet.roc` says.
- `img/make-icons.sh --check` (no recipe; macOS): every icon is its master's by its transform.
- `tools/command-claims.sh` (`just command-claims`): every `stride <cmd>` a doc names is in the command table.
- `tools/doc-links.sh` (`just doc-links`): every path and ADR the docs name exists.
- `tools/markdown.sh check` (`just md-check`): every tracked Markdown file is in the form rumdl gives it under
  `.rumdl.toml`, prose wrapped at 120 columns and every table aligned, at the release `tools/rumdl-release.sh` pins; the
  reason for each rule turned off is beside it in `.rumdl.toml`.
- `tools/pin-check.sh` (`just pin-check`): one Roc pin, read through `tools/roc-release.sh`.
- `tools/term-pin-check.sh` (`just term-pin-check`): one Zig and ghostty pin, read through `tools/zig-release.sh`.
- `tools/issue-claims.sh` (`just issue-claims`): no comment or doc calls a closed issue open. **Needs the network.**
- `tools/layer-check.sh` (`just layer-check`): every import points down its layer; viz stays behind the database.
- `tools/platform-check.sh` (`just platform-check`): no file outside the Platform modules and the helper's system files
  names or branches on an operating system.
- `tools/module-size.sh` (`just module-size`): no module under `src/` or `tests/` is longer than the line budget the
  script sets.
- `tools/athlete-grid.sh` (`just athlete-grid`): every major sport has a fake athlete who trains it and one who never
  trains hard, and every edge case its athlete, read from `tests/athletes/` (ADR 0028).
- `tools/random-athletes.sh` (`just random-athletes`, CI's `random-athletes` job on a fixed set of seeds): fake athletes
  drawn from seeds by the e2e harness hold every check the athletes of `tests/athletes/` meet and the engine's
  invariants (a stated reason for every missing number, absence never zeroed, every payload valid, an athlete who never
  trains hard read as one); a failure prints its seed, which rebuilds it.
- `tools/roc-viz.sh` (`just viz-check`, `just viz-test`): the window type-checks, and every expect the source declares
  is one the runner reports passing.
- `tools/viz-bus.sh` (`just viz-bus`): the real window, headless, honours its bus.
- `tools/viz-pane.sh` (`just viz-pane`): every view keeps off the divider beside the open coach panel at two splits and
  the text size it has with the panel closed, the map centres its routes, the panel runs the real stride-term with a
  stand-in agent, and the lifts view opens the 3D body from the demo library.
- `tools/package-viz.sh` (no recipe; CI): each package carries and seeds what the window needs.
- `tools/install-check.sh`, `tools/install-check.ps1` (no recipe; CI): the one-line installers, in fake homes.
  **Needs the network.**
- `tools/viz-term-windows.ps1` (no recipe; CI): the packaged window on Windows starts its helper and an npm agent, with
  and without Git's `sh`. **Needs the network.**
- `tools/viz-emoji-windows.ps1` (no recipe; CI): the packaged helper on Windows serves an npm agent's emoji and wide
  characters, passed through ConPTY, in the cells the other systems give them, and the packaged window draws the panel
  at 150% and 100% through software OpenGL. **Needs the network.**
- `tools/analyze-tables.sh` (no recipe; CI): `stride analyze` on Windows writes every table it writes on Linux, from the
  same two fake athletes. **Needs the network** on Windows (sqlite3).
- `tools/viz-keys-windows.ps1` (no recipe; CI): the packaged window on Windows, started by its launcher from System32
  and drawn through software OpenGL, does what each real key press on the power tab names, S and V included, and keeps
  running through S and V in a folder it cannot write. **Needs the network.**
- `zig build test` in `term/` (`just term-test`): stride-term's tests and driver, and in CI
  `zig build unit -Doptimize=ReleaseFast`, its unit tests in the build the packages carry. **Needs the network** on its
  first build.
- `tools/validate.jq`, `tools/schema-lint.jq` (read by e2e and `just schema-check`, and validate.jq by
  `tools/fake-athletes.sh` and `tools/athlete-grid.sh` too): payloads against `schemas/v4/` and the fake athletes' specs
  against `schemas/athlete.json`, run as `jq -n` so that an input holding no JSON value is a violation; every schema in
  `schemas/v4/` within what the validator reads.
- `tools/payload-arms.sh` (read by e2e): every form in the command table has its payload validated, by the conformance
  loop or by an arm in `tests/` that names the form and its schema.
- `tools/judgment-rows.sh` (read by e2e): every judgment-tier row of a released database survives its migration to the
  current schema, on every column the release had.

Tools you run, each with the recipe that runs it:

- `tools/fake-athletes.sh` (`just viz-shapes`): builds one sandboxed home per fake athlete, each a spec in
  `tests/athletes/` that the e2e harness's athlete role turns into the mock's files; CI's `viz-shapes` matrix runs it
  with `tools/viz-shapes.sh`, a group of athletes per job.
- `tools/viz-shapes.sh` (`just viz-shapes`; **needs the network**: fetches an older release): captures every view of
  every fake athlete through the bus.
- `tools/viz-term.sh` (`just viz-term`): drives the coach panel against the real stride-term.
- `tools/make-viz-app.sh` (`just viz-app`): builds the macOS bundle.
- `tools/package-viz.sh` (no recipe): builds the linux and windows packages (docs/packaging.md).
- `tools/windows-zones.sh` (no recipe): regenerates `src/core/WindowsZones.roc` from `tools/cldr/`.
- `tools/exercise-catalog.sh` (no recipe): regenerates `src/core/ExerciseCatalog.roc` from
  `assets/demo/data/catalog.json`.
- `tools/emoji-atlas.sh <archive>` (no recipe): rebuilds `img/emoji.png` and `src/viz/EmojiSet.roc` from the Twemoji
  archive its header pins by release, commit and sha256.
- `img/make-icons.sh` (no recipe): regenerates the icons and their hashes from the master.
- `tools/roc-release.sh`, `tools/zig-release.sh` (no recipe): print the pinned Roc and Zig releases.
- `tools/release-fixtures.sh <out> <tag>...` (no recipe; **needs the network**): writes a database made by each
  release's own binary, one per schema version, into `tests/fixtures/db/releases/`, and prints the rows
  `tests/fixtures/db/releases.tsv` holds. After a release is published, run it for that tag and add its row: e2e fails
  once a newer release is cut while an older one has none.
- `tools/markdown.sh fmt` (`just md-fmt`): rewrites every tracked Markdown file into rumdl's form, the one
  `just md-check` holds.
- `tools/rumdl-install.sh <dir>` (no recipe; **needs the network**): installs the rumdl release `tools/rumdl-release.sh`
  pins into `<dir>`, refusing an archive whose sha256 is not the pinned one; `tools/rumdl-release.sh` holds that release
  and its digests.
- `just schema-check` (a recipe with no script of its own): validates YOUR database's payloads; migrates the real
  `~/.stride` (First rules).

## Where code goes

Each folder below says what lives there, then what a new module in it needs.

- `src/cli/`: the engine: `main.roc` (argv to dispatch), `Command.roc` (argv to a typed `Command`, pure), effect modules
  by concern (`Db`, `Sql`, `Strava`, `OpenMeteo`, `Output`, `Import`), analytics (`Analyze`, `Plan`, `Setup`,
  `ThresholdTest`), reports (`Report` and `ReportHealth`, `ReportReview`, `ReportSeason`, `ReportSessions`,
  `ReportStrength`), the training science by concern (`Scoring` a session's load, `Fitness` load over days and seasons,
  `Projection` the plan's load forward, `Curves` bests and the CP and CS fits, `Thresholds`, `Intervals`, `Intensity`
  zones and the easy-hard split, `Durability` drift and post-work bests, `Progress` comparisons with the athlete's
  history, `Targets`, `Pace` a recording read as speed, `Dates`, and `Metrics` for what several of them share), and pure
  logic (`Render` with its per-command screens `RenderSync`, `RenderActivity`, `RenderFitness`, `RenderPlan`,
  `RenderDoctor`, `RenderWeather` and `RenderExercises`, `Csv`, `Streams`, `Drain`, `Config`, `Strength`; `Schema` is
  DDL only), and `Platform`, every way the engine differs by operating system. A new module needs a row in
  `tools/layer-check.sh`'s table, and, if it carries expects, a line in `tools/engine-tests.sh`.
- `src/core/`: the pure package both apps import: a definition both surfaces state (`Sports`, `Fmt`, `Units`, `Load`,
  `Platform`, …). A new module needs a line in `tools/engine-tests.sh`; no layer row.
- `src/net/`: the HTTP package both apps import: seam check, send path, status, header and body helpers. A new module
  needs a line in `tools/engine-tests.sh`; its header may declare only `http` and `core`.
- `src/map/`: the street map's package, which only the window imports: vector tiles (`Pbf`, `Mvt`, `Bands`), Web
  Mercator geometry (`Geo`) and the tile pyramid (`Tiles`), all pure. A new module needs an entry in `Gate.sources`; its
  header declares only the window's platform, the roc-ray release `src/viz/main.roc` names, and only the map view,
  `main`, `Ui`, `Db` and `Gate` import it (`tools/layer-check.sh`); its expects run in `just viz-test`.
- `src/strength/`: one strength-set adapter per source (ADR 0018). A new module needs `parse` and `unread` under
  `Adapter.roc`'s contract, a row in `src/cli/Strength.roc`'s ordered table, and a real `sample` pinned by its own
  expect.
- `src/viz/`: the window (docs/viz.md): each view's queries beside their decoders in its `Db<View>` module (shared
  helpers in `DbKit`, the names the rest of the window reads in `Db`), its fixtures and expects in its `Gate<View>`
  module (shared athletes and judges in `GateKit`), and its frame's input and update in its `Update<View>` module
  (`UpdateCoach` for the coach panel), which `main.roc` wires: it folds the tasks' answers in, runs each step and spawns
  the tasks a step asks for. Its state is one field of `Ui.Model`, a record declared in its `State<View>` module with
  the value a load opens it with and what a finished reload keeps of it (a type in `Update<View>` would make an import
  cycle with `Ui`, which Roc refuses); the fields every view or the frame loop reads stay at the top of the model. A new
  module needs an entry in `Gate.sources` in `src/viz/Gate.roc` (the `Gate` modules excepted); a new `Gate` module is
  imported by another or by `GateAll`, never by the window (`tools/layer-check.sh`); a new importer of the coach
  terminal's modules or of `Pane` moves the coach rule in `tools/layer-check.sh`.
- `term/`: stride-term, the coach panel's Zig helper (ADR 0027); `term/src/protocol.zig` is the one source of every
  value both sides share. A new module needs nothing in Roc; it is reached over loopback TCP, never imported.
- `tests/`: the e2e harness, one binary in several roles: `e2e.roc` is its entry, whose header lists the roles and
  seams; each role is a module beside it (`E2eOffline`, `E2eSync`, `E2eStops`, `E2eWeather`, `E2eMock`, `E2eAthlete`),
  the offline suite's checks are one `E2e<Group>` module per command group, and `E2eKit` holds what they share. A check
  goes in its group's module; a new group is a call in `run_scenarios!` (`E2eOffline`); modules call each other through
  `import ... exposing [...]`, never qualified, and define each name once across `tests/` (`tools/e2e-checks.sh`). The
  fake athletes are specs in `tests/athletes/` (`schemas/athlete.json`); a new step or recording goes in `E2eAthleteSql`
  or `E2eAthleteRecordings`, with the source of each assumption it makes.

`tools/layer-check.sh` fails on a `.roc` file anywhere else. The engine's layers and why: ADR 0001, ADR 0016. Write
logic as a pure function with expects first, then a thin effectful skin. Report modules depend inward on `Report.roc`,
which imports none of them, and the `Render*` screen modules on `Render.roc`, the shared table and formatting kit, which
imports none of them either. `tools/engine-tests.sh` runs every module with expects, in `just test` and in CI, and fails
when an expect runs in none of its runs; `.github/workflows/build.yml`'s pure-module step runs the subset it names on
all three OSes, so a module that must hold on Windows joins that list too.

## Change checklists

### A command or a payload field

1. Parse it in `Command.roc` with expects; dispatch from `main.roc`.
2. Emit through `out!` (payload plus a pure `<cmd>_screen` in the command's `Render*` module), so JSON goes through the
   envelope in `Output.roc`. A new failure shape is a new arm in `run_command!`, not a call-site habit. Errors are an
   envelope on stdout AND exit 1.
3. Declare every field in `schemas/v4/<command>.json` (`additionalKeys: false`); a reason given as a code ends in
   `_code`, one given as a sentence does not. Adding a field or a value to a code enum leaves `json_schema_version`;
   removing or retyping a field, or changing a kind or status enum, bumps it (ADR 0000 §7, §9c).
4. An absent value is flagged or discriminated, never zeroed (ADR 0009); a boolean field is annotated `: Bool`.
5. Document it in docs/commands.md and, if the coach should use it, the skill: the command's section in
   `skills/stride/references/payloads.md` and the reference that covers its subject, keeping `SKILL.md` to what every
   session needs; then `sh tools/skill-shapes.sh` (`--refresh` when the pin should move).
6. A command, an argument or an error code may be renamed or removed in any release, as long as the skill moves in the
   same change; removing or retyping a payload field bumps `json_schema_version` (ADR 0000 §9c).

### A schema change

1. Bump `schema_version` in `src/cli/Db.roc` and add the migration in `run_migrations!`; bump `engine_schema` in
   `src/viz/Db.roc` to the same number (e2e holds them equal).
2. Never silently destroy judgment-tier data (ADR 0000 §3, §6). Anything else may be dropped and rebuilt while pre-1.0.
3. Human input is never a column on a mirror table.
4. Runs alone and merges in sequence (First rules).

### Metrics math

1. Bump `metrics_rev` in `src/cli/Analyze.roc`; config provenance cannot see code.
2. A new input joins the invalidation story: a `*_used` column compared in `compute_missing_metrics!` (ADR 0000 §5).
3. Check a beginner, an intermediate and a trained athlete, every shape `tools/fake-athletes.sh` builds, and a snapshot
   of real data, and record before and after for each in the pull request (ADR 0026). The `beginner` shape never trains
   hard, and must still get useful numbers and a stated reason for every missing one.
4. A new derived number is checked on a shape that carries the recording habits the header of `tools/fake-athletes.sh`
   lists, not on clean data alone.
5. Runs alone and merges in sequence.

### A window view or mode

Its look follows docs/design.md: colours only from `src/viz/Theme.roc`, whose values `assets/design/tokens.json` holds
and a gate keeps equal, and the rules there for empty states, the highlight, boxes, widths and type. Fixtures in
`src/viz/Shapes.roc`, its id in CI's viz-shapes view list, its steering in the capabilities the window publishes, and a
live `just viz` run before calling it working (docs/viz.md, "Building on the window"). A mockup or design starts from
docs/design.md and the tokens, never from memory.

1. **One page per question.** A new figure on a subject a view already holds is a mode of that view, as the plan has
   week, log and year, never a second page on it.
2. **The charts stay.** On the default window with the coach panel open at its opening split the views are 500 by 566,
   and every chart still draws there; text gives way first, in design.md rule 10's order.
3. **Words a first-month athlete knows.** A line says what is so and what to do next. Where the chosen agent is
   installed the next step is what to tell the coach, and no command is named; elsewhere it is the step itself, or the
   command in a terminal. "Tell the coach" never shows without an agent to tell.
4. **One number, one value.** Before merging, read a changed number beside every other view and command that states it,
   on a long real history as well as the fake athletes. Two that differ on purpose carry names that say how they differ.
5. **Two reads of the pictures.** Before and after, at full width and beside the coach panel: one read for the look,
   against docs/design.md, one for what a beginner makes of it. The pull request says what each read changed.
6. **Fixtures are functions.** roc works out a module's constants for everything that imports it, so a list of whole
   pages as a constant slows every check; the window itself never imports a gate (`tools/layer-check.sh`).

### A doc or an ADR

- A new file under `docs/` or `docs/adr/` moves `EXPECTED_NFILES` in `tools/command-claims.sh`; a changed mention of
  `stride <word>` can move `EXPECTED_UNPARSED`. Re-pin on purpose, after reading the change.
- Every path and ADR number you name must exist (`just doc-links`).
- Every Markdown file is in rumdl's form: run `just md-fmt` after an edit, and `just md-check` holds it. A table whose
  cells are paragraphs belongs in sections or a list, since aligning it pads every row to its longest cell.
- A doc may truthfully name a command the binary lacks ("`stride backfill` was retired") by carrying the opt-out marker
  in the same paragraph or list item; the count of markers is pinned. <!-- command-claims: quoting -->
- An ADR's decision stands; a change of course is a new ADR or an update section.

## Rules that bite

- **Comments and docs state properties of the world, never project history.** No review rounds, attempt counts, incident
  dates or earlier drafts; keep the fact, drop the story. A number no gate asserts will drift: assert it or delete it.
  Rewrite a comment block whole, never a line of it. This file obeys the same rule.
- **Platforms differ only where one lacks the facility** (no `forkpty`, no `sh`, no POSIX mode bits). A difference
  justified by a failure lands only once that failure is reproduced on the platform itself; a CI runner counts, a
  cross-compile does not. Every difference lives in its app's Platform module (`src/cli/Platform.roc`,
  `src/viz/Platform.roc`, and `src/core/Platform.roc` for what both share) or in stride-term's system files
  (`term/src/plat.zig` picks `posix.zig` or `windows.zig`); every other module calls Platform and never names a system
  (`tools/platform-check.sh`).
- **Some things that look decorative are guards**: a `: Bool` annotation (a bare `True` serializes as the string
  `"True"`), a row decoder beside its query (the only check on `AS x` aliases), the `CAST(... AS TEXT)` around a TEXT
  projection (it survives a BLOB, `tools/blob-safety.sh`).
- **SQL: bind all data.** Splice only fragments generated from one Roc definition (`Sports.sql_canonical_case`,
  `Report.high_models_sql`). Queries sit beside their row decoders; only decoder-free DDL lives in `Schema.roc`. The
  engine reaches SQLite only through `src/cli/Sql.roc`; statements that share a connection use `Sql.transaction!`. A row
  that may not exist is read with `query_many!`. SQLite's type affinity lets an INTEGER column refuse an `Sql.f64`
  decoder: project through `CAST(... AS REAL)` when unsure.
- **`activities.sport_family` is a generated column** SQLite computes from `sport_type`; nothing writes it, and an
  INSERT naming it is refused. A change to the families needs only a `schema_version` bump (`src/cli/Schema.roc`).
- **Cross-surface query semantics live in SQL views** in `src/cli/Schema.roc`; change the view, never copy its SQL (ADR
  0017).
- **`List.sort_with` is quadratic on sorted input** and `List.concat` in a fold is quadratic; a constant `if False` is a
  warning and every warning fails the build. The rest: docs/roc-new-compiler-notes.md, "Traps in everyday code".
- **Prove a test before trusting it**: revert the fix, watch it fail, restore. The e2e harness stops at the first
  failing check, so revert one fix at a time.
- **Sync decode and bind changes are verified against real Strava data**; the mock's strings cannot reach heap-string
  paths (the header of `tests/e2e.roc`).
- **Output:** table padding is display width; emit single-width glyphs only. Human output is numbers in tables, meaning
  in legends and a verdict line; the CLI draws no graphs (the window does).
- **Bash test code:** `grep -q` under `pipefail` is a SIGPIPE trap; capture, then grep.
- **Mermaid in the README:** `<br>` and commas only.

## Invariants

Each is enforced by code, e2e or a gate; the pointer holds the full statement.

- **How a number is decided:** the published method or a labelled best approximation, one source per value, checked on a
  beginner, an intermediate and a trained athlete, every fake-athlete shape and real data (ADR 0026).
- **An athlete who never trains hard gets useful numbers**, and a stated reason for every number that is missing (ADR
  0026; the `beginner` fake athlete is that athlete).
- **Absence is flagged or discriminated, never zeroed** (ADR 0009; the contract is the comment block in
  `src/cli/Output.roc`).
- **Machine JSON is a deterministic versioned envelope**, `{schema_version, data}` or
  `{schema_version, error:{code, message}}` (ADR 0000 §7, §9c).
- **Load is a mixed model, not "TSS"**: power, pace and heart rate score as TSS, rated strength and HIIT as session-RPE
  (`hours × RPE × 10`, never raw Foster minutes), and every metrics row names its rung in `load_model`; confidence is
  derived from it at read time (ADR 0000 §4, ADR 0003).
- **Data tiers:** mirror, computed, judgment (`planned_sessions`, `config`, `ratings`, `rating_declined`, `events`,
  `threshold_tests`, `told_efforts`), coordination and layout, each with its recovery story (ADR 0000 §3).
- **Invalidation:** `ftp_used`, `threshold_pace_used`, `zones_used`, `metrics_rev` and the `*_used` inputs are compared,
  not deleted, and a changed erg scale zeroes its row's `metrics_rev`; only stream arrival and a rating delete a metrics
  row; `sync` never invalidates (ADR 0000 §5).
- **A derived threshold** stands on a hard effort in the window before the activity it scores (ADR 0005, ADR 0024); an
  erg has one threshold, its FTP, and a row without power scores from its pace on the athlete's own erg scale (ADR
  0003); the 80/20 split is measured by heart rate (ADR 0025); indoor and outdoor come from the stored trainer flag (ADR
  0003).
- **HR samples outside 35 to 220 bpm are junk**; scoring uses the in-band mean of a usable stream, and display surfaces
  show the stored value beside it (`Metrics.valid_hr`).
- **One open planned session per date**: open, then done or skipped, never deleted. Rest days complete without an
  activity; every other type needs one.
- **Today is the athlete's local day**, resolved timezone, then `utc_offset_minutes`, then UTC; an unknown zone never
  silently becomes UTC (ADR 0000 §8).
- **Training weeks run Monday to Sunday.**

## Commits and releases

The repo is public (`github.com/eschizoid/stride`) and `main` has ordinary history: push fast-forward, never amend or
force-push a shared branch. The remote is SSH because the gh token lacks the workflow scope, so a change to
`.github/workflows/` is pushed over SSH, never through `gh` or the API.

- **No agent-session links or ids anywhere:** PR and issue bodies, comments, commit messages and trailers.
- **release-please cuts releases from Conventional Commits.** `feat` bumps the minor, `fix` the patch, `feat!` the minor
  while on 0.x; `docs`, `chore`, `ci`, `refactor`, `test` and `style` release nothing; a `Release-As: x.y.z` footer
  forces a version. Subjects become the release notes, so write them as changelog lines.
- **Never write a conventional prefix as literal text in a commit body**; release-please reads bodies and invents an
  entry.
- **Never hand-edit the version** (`src/cli/main.roc`, `.release-please-manifest.json`).
- **Never cut a release.** Landing commits on `main` is fine; merging the release PR or tagging is not an agent's step.
- What a release builds and attaches: docs/packaging.md.

## Index

Decisions (docs/adr/):

| ADR  | Decides                                                                        |
| ---- | ------------------------------------------------------------------------------ |
| 0000 | architecture: tiers, invalidation, schema, envelope, today, the 1.0 contract   |
| 0001 | how the engine's modules are laid out                                          |
| 0002 | power-based intensity and derived FTP                                          |
| 0003 | how every sport is scored                                                      |
| 0004 | the power-duration curve and CP                                                |
| 0005 | the threshold in force when an activity happened                               |
| 0006 | Strava is the parser                                                           |
| 0007 | observable commands                                                            |
| 0008 | interval detection                                                             |
| 0009 | missing values are flagged, not nulled                                         |
| 0010 | projection versus prescription                                                 |
| 0011 | a block is what the data contains                                              |
| 0012 | the engine describes state, never prescribes                                   |
| 0013 | publishing a model that does not fit                                           |
| 0014 | structured prescription targets                                                |
| 0015 | the window: pixels for the human, state for the coach, the database as the bus |
| 0016 | layers before folders                                                          |
| 0017 | shared semantics as SQL views                                                  |
| 0018 | strength sets from layered sources                                             |
| 0019 | targets on every signal                                                        |
| 0020 | threshold tests                                                                |
| 0021 | the first sync finishes itself                                                 |
| 0022 | a forecast fills what the plan leaves unpriced                                 |
| 0023 | weather from Open-Meteo                                                        |
| 0024 | a derived threshold stands on a hard effort                                    |
| 0025 | the 80/20 split is measured by heart rate                                      |
| 0026 | how stride decides a number                                                    |
| 0027 | the coach terminal is a sidecar                                                |
| 0028 | the fake athletes are a sport-by-level grid                                    |
| 0029 | where fitness and fatigue start when a history opens mid-training              |
| 0030 | form is read after the day's training, and where its bands come from           |
| 0031 | a fast build is fitness gained over four weeks past a published band           |
| 0032 | a told effort sets a threshold until a measured one replaces it                |

References:

- docs/architecture.md: the shape on one page.
- docs/commands.md: every command, its arguments and payload.
- docs/viz.md: the window, its bus, its grants, and building on it.
- docs/design.md: the palette, the type and the design rules, with the reference designs.
- docs/packaging.md: release targets, app packages, installers, icons.
- docs/install.md: installing for athletes.
- docs/roc-new-compiler-notes.md: the compiler, its pins and its traps.
- `skills/stride/SKILL.md`: the coaching skill's core, which links each file in `skills/stride/references/`.
