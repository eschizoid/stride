# How stride is shaped, in one page

Two programs share one athlete: the **engine** (`src/cli/main.roc`, basic-cli, the `stride` CLI the coach drives) and
the **window** (`src/viz/main.roc`, roc-ray, the board the human watches). They compile on different platforms but one
compiler pin, share two packages (`src/core` for definitions both state, `src/net` for HTTP handling both clients use),
and never import each other's modules.

Everything else they share goes through **one SQLite file**, in three kinds of sharing:

1. **Data** rides the database. The engine writes activities, metrics, plans and daily load, and the window reads them.
   The window writes only what is its own: the bus tables, its cached map tiles, its state between launches
   (`viz_state`: the coach panel's layout, the lift demo's body, whether the panel has said which agent it runs, and why
   a save failed) and the trace's layers, kept as the `trace_layers` row of `config`. Decided in
   [ADR 0015](adr/0015-pixels-for-the-human-state-for-the-coach.md) — "pixels for the human, state for the coach, the
   database as the bus" — which also gives the coach a steering wheel (`viz_directives`) and a rearview mirror
   (`viz_focus`). [ADR 0000 §3](adr/0000-architecture.md) lists every table by tier.
2. **Meaning** rides the database too. A rule both sides need — which planned row counts, where a week starts — is
   written once as a SQL view in `src/cli/Schema.roc`, and both sides SELECT from it. Decided in
   [ADR 0017](adr/0017-shared-semantics-as-sql-views.md).
3. **Inside each program**, modules keep to rules about imports, enforced by `tools/layer-check.sh` on every CI run: the
   engine's modules sit in layers (core, io, analytics, app) and import only downward
   ([ADR 0016](adr/0016-layers-before-folders.md)), and the window's modules import only one another, the two shared
   packages and `src/map`, the street map's package, which only the map view and its state, its queries and tile cache
   (`DbMap`, `DbTiles`) and the modules holding every view's share (`main`, `Ui`, and `Gate` with its `Gate<View>`
   modules) import.

The consequence that makes this more than tidiness: because the window's whole interface is shared state, an agent can
drive it and read it **without seeing a pixel** — insert a directive, read the focus row back. Every view ships with
that blind test.
