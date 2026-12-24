# 0016. Layers before folders

Status: Accepted Date: 2026-09-07 Updated: 2026-09-25

## Context

The viz suite went through the split the rest of the codebase wanted in #386 and
#388, so one file of 710 lines became seven modules under `src/viz/`. The
engine's `src/` is already modular in the language sense, because every file is a `Name :: [].{ … }` module. The modules
sit flat in one directory, two of them are very large at 234K for Metrics and 155K for Render, and nothing states or
enforces which module may depend on which.

Moving files into `src/core/` and `src/analytics/` folders was not possible when we wrote this. On the nightlies pinned
at the time, which were 2026-09-04 for the engine and 2026-08-23 for the window, an import of a module in a local
subdirectory did not resolve. `import core.Metrics` parsed and bound nothing, and the bare, qualified, and `as` forms
all left the module out of scope. We probed all three on 2026-09-07. `src/viz/` works because its app file sits inside
the folder and imports its siblings, so one app's modules have to be its siblings.

## Decision

Define the layers now, and move the files when the compiler can follow them.

A module's layer is a statement about its imports rather than its location.

| layer        | modules                                                                                                                                                                                                           | may import                                          |
| ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------- |
| core package | `src/core/` (`Fmt`, `Sports`)                                                                                                                                                                                     | nothing outside itself                              |
| engine core  | Metrics and the training-math modules beside it (Scoring, Fitness, Projection, Curves, Thresholds, Intervals, Intensity, Durability, Progress, Targets, Pace, Dates), Csv, Streams, Config, Drain, Schema, Render | engine core, and the core package                   |
| io           | Db, Strava, Output                                                                                                                                                                                                | the layers above, and io                            |
| analytics    | Analyze, Plan, Report, ReportHealth, ReportSeason, ReportSessions                                                                                                                                                 | the layers above, and analytics                     |
| app          | main.roc, Command, Import                                                                                                                                                                                         | anything                                            |
| viz          | `src/viz/` (its own app)                                                                                                                                                                                          | its own modules, its platform, and the core package |

Two mechanical consequences follow. First, `tools/layer-check.sh` asserts the table, because it reads each module's
`import` lines and fails CI when an import points at a higher layer. The table above is the configuration, the script
holds a copy of it, and the ADR explains why the boundaries are drawn where they are. Second, when a nightly lands where
the subdirectory probe passes, moving the files is a mechanical change gated by the same script, so it needs a ticket
rather than a new ADR. The boundaries will not have changed, only the paths.

## What the decision deliberately leaves alone

The decision renames nothing, moves no files, and changes no behavior. It also adds no module boundaries inside the
large files, because splitting a file is a ticket to raise whenever its size hurts, and the layer table already says
where the pieces would live.

## Consequences

The dependency direction used to live only in maintainers' heads, and it fails CI when violated, starting from the first
commit after the check landed.

An early draft recorded `Strava`, which is io, importing `Render`, which the draft placed in analytics, and called it a
carried exception. Measuring every module's imports before writing the gate removed the exception, because `Render`
imports only `Metrics` and `Drain`. Its dependencies already put it in core, and classifying it there leaves the gate
strict with no exceptions at all. Core is also the honest description of what `Render` does, since it shapes text over
pure math and every layer above it calls the result.

## Update, 2026-09-17

Two facts in the context above have changed, and the decision survives both.

A shared `src/core/` now exists, so the first paragraph of the context no longer describes the tree. It is a Roc
**package** rather than a subdirectory of either app, which is the loophole the original probe missed. Both binaries
import it, and ADR 0017 records what may live there. Subdirectory imports within a single app still do not resolve, so
the reason the engine's own modules stay flat is unchanged.

`Sports` moved into the core package, so it is no longer an engine module. Both binaries need the sport vocabulary, and
the module was already pure with no imports of its own.

## Update, 2026-09-25

The engine's modules now live in `src/cli/`, beside its `main.roc`, so `src/` holds four folders and no loose modules:
`cli/` and `viz/` are the two apps, each importing its own siblings, and `core/` and `strength/` are packages, each with
a `package.roc` header that the app headers name by path. That is the layout the context above found workable for
`src/viz/` — an app file inside the folder with its modules — applied to the engine, not the layer folders the probe
rejected. The decision stands: a folder says which BINARY a module belongs to, never which layer, and
`tools/layer-check.sh` still enforces the layers over the import lists, now scanning those four folders and failing on a
`.roc` anywhere else, `src/` itself included. `strength` is the first package to depend on another package (`core`); the
header syntax allows it and the pinned compiler resolves it.

## Update, 2026-10-29

`Sql` joins the io row. It is the engine's one door to SQLite on basic-cli 0.26, imported by `Db`, `Strava` and the
analytics and app modules, and it imports only the platform.

## Update, 2026-12-02

`src/net` is a fifth folder and a third shared package: the HTTP handling both apps' clients share (the loopback-only
seam check, the send path a refused seam stops, status, header and JSON body helpers). Its header declares `http` and no
platform, so its effectful functions take the platform's send function as an argument, and each app keeps its own
request building and decoding per API. It sits beneath the io layer, and `tools/layer-check.sh` scans it as a fifth
home, holding its header to `http` and `core` and its modules to one another.

## Update, 2026-12-12

`src/map` is a sixth folder and the first package only one app imports: the street map's pure stack (`Pbf`, `Mvt`,
`Earcut`, `Geo`, `Tiles`), moved out of `src/viz` unchanged. Its header declares the window's platform, roc-ray, since a
map point is roc-ray's `Math.Vec2`; a package that names a platform resolves that platform's modules under the pinned
compiler, and an app's own modules stay out of its reach. `tools/layer-check.sh` scans it as a sixth home and holds its
header to `rr` alone, at the roc-ray release `src/viz/main.roc` names, its modules to one another, and its importers to
the map view (`Map`, `MapNames`, `Motion`) and the four modules holding every view's share (`main`, `Ui`, `Db`, `Gate`).
The map view itself stays in `src/viz`, since it draws through the window's `Labels`, `Scene` and `Theme`. The coach
terminal's modules stay in `src/viz` for the same reason: each reaches, itself or through a sibling, `Labels`, `Theme`,
`DisplayScale` or the window's `Platform`, which other views import too.
