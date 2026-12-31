# Roc new-compiler notes (syntax, stdlib, platform)

Working reference for the new (Zig) compiler + basic-cli, learned empirically against the compiler and roc-lang/roc
source during the migration (completed 2026-08-02). The migration's progress log is gone — this is the part worth
keeping.

## Toolchain pin: Roc `0.1.0`

**Bumped 2026-12-02**, from `nightly-2026-11-15-f25da45` to the first Roc release, alongside roc-ray 0.13.1 (from
0.12.2). basic-cli 0.28.1, basic-webserver 0.22.0 and the http package 1.0.0 build on 0.1.0 unchanged. roc-ray 0.12.2
does not: its own source fails to check on 0.1.0. 0.13.1 checks clean with no warnings, so `tools/roc-viz.sh` forgives
none, and a warning anywhere in a viz build fails it as one fails the engine's.

The pin is a roc-lang/roc release tag, the `roc-release` default in `.github/actions/setup-roc/action.yml`. setup-roc's
v0.4.0 tag installs from roc-lang/nightlies only, so the action pins the setup-roc commit that installs a roc-lang/roc
release by its tag, Windows included, with setup-roc's cache off: a restored cache answers `roc test` from the cache.
Locally the release unpacks under `~/.local/share/roc/<release>/`, which is where the justfile's `viz_pin` looks, and
`ROC=` / `ROC_VIZ=` name any other copy.

Two source changes, both in the type checker:

**A float literal whose type nothing fixes has no methods.** In a Projection expect, `(4.0 / 3.0).pow(3.0)` fails with
`missing method` ("this number's type never resolved to a concrete type"), because no annotation or argument decides the
literal's type before `.pow` is looked up. A suffix on one literal, `4.0.F64`, fixes it.

**A plain record type is never a nominal type with the same fields.** roc-ray's `Math.Vec2` and `Math.Rect`, also named
`Draw.Vector2` and `Draw.Rect`, are nominal. A record literal written where one is expected becomes one, but a value
whose annotation says `{ x : F32, y : F32 }` stays a plain record and fails with `type mismatch` when it reaches a draw
call. `Geo.Pt` and `Labels.Pt` are `Math.Vec2`, so the shared marks' `Marks.Pt` is too. The window's helpers that hand
points or rectangles on are annotated with those types: the board's `proj_line` with `Marks.Pt`, since a module that
draws through Marks names no `Draw` type but `Draw.Frame`, and the map's `cut` and `clip_px` with `Draw.Rect`.

The toolchain traps AGENTS.md lists were measured again on 0.1.0: float `==` compiles and compares exactly; `if False`
raises a warning, which still fails every gate because roc exits 2 on any warning; `roc test` counts an expect that does
not compile as a compiler error, beside passes and failures, and exits 1; `Num.abs` does not exist; `Str` has no `<`; an
`if` without `else` has type `{}`.

roc-ray 0.13 gives HTTP sends per-request options with the defaults 0.12.2 had (a thirty-second deadline and an 8 MiB
body), adds error variants for capture readback and clipboard writes, and ships a Wayland bundle beside the default one.
The window names the default bundle. Its tile and TileJSON fetches match every failure with `Err(_)`, and its screenshot
match names every variant of `Capture.ScreenshotError`, which 0.13.1 left unchanged. Its targets are the ones 0.12.2 had
(x64mac, arm64mac, x64v1glibc, x64win), so linux arm64 still ships the command alone.

roc-ray 0.14.0 builds on 0.1.0 with no warnings and ships the same four targets. Its configuration is a record whose
omitted fields take their defaults, so the window's startup config is one record literal, and
`antialiasing: PreferMsaa4x` asks for four-sample anti-aliasing on the window's framebuffer. The map's picture and the
glow render into textures first, and those stay single-sampled. A driver may refuse the request, and the window draws
the same frame with hard edges. Other changes the window absorbs: a `Permission.Directory` takes `{ path, mode }` and
`HttpOrigin` takes a `Url`, which a string literal becomes at compile time; file, capture and recording paths are
`Files.RelativePath`, made from runtime text with `from_str`; `frame.texture!` takes one record with
`source: Region(rect)` and `placement: Into(rect)`; text is `Text.Run.{ content, font, size }`, whose `prepare!` can
fail with `FontUnavailable`; `Camera` setters and `Time.now!` return `Try`; a command is a record
`{ program, args, timeout_ms }` whose output carries `status: Exited(code)`; the SQLite handle is `Sqlite.Database` and
its failures are `SqliteError(code, message)`.

roc-ray 0.15.0-rc.1 builds on 0.1.0 with no warnings, links raylib 6.2 and ships the same four targets.
`Draw.decode_font!` and `Draw.load_store_font!` take an optional `glyphs` string, up to `Draw.max_font_glyphs`
characters past ASCII to bake into the atlas, and refuse a longer one with `GlyphsOutOfRange`; the window's font matches
end in `_`, so they need no new branch. Its WebM encoder records on Windows, so every system records WebM. It also opens
TCP sockets under `TcpLoopback` and `TcpAny` grants, which the window does not declare. On Windows it opens the window
no larger than the display: CI's 1024x768 display gets a 1024x720 window where 0.14.0 opened 1470x900, and at that size
the text size draws no larger than about 104% (`DisplayScale.layout`), so Ctrl+- from 150% changes no pixel.
`tools/viz-keys-windows.ps1` reads the text size from the focus row's `text_size` for that reason.

On 0.1.0, `roc check` of the window can segfault in `boxy_lowering` instead of printing the type errors a platform
change leaves. A throwaway app that imports the window's modules one at a time reports them.

The previous pin's notes follow.

## Toolchain pin: `nightly-2026-11-15-f25da45`

**Bumped 2026-11-18**, from `nightly-2026-10-26-3c0fffe`, alongside basic-cli 0.28.1, roc-ray 0.12.2 and basic-webserver
0.22.0. They moved together because none of the platforms crossed the old pin: roc-ray 0.12.2 does not type-check on
`nightly-2026-10-26-3c0fffe`, and basic-cli 0.26.0 does not type-check on this one (its streams pass `Unknown` where
`Stream.custom` now takes `Err(Unknown)`, after `size_hint` was renamed `len_if_known`).

The Windows build set the floor. On Windows, nightlies from `nightly-2026-11-11-7679cc5` until
`nightly-2026-11-13-03dce41` report a compile-time stack overflow on plain literals such as `locale = "en-US"`
(basic-cli#555; roc#12996 fixes it), and basic-cli 0.28.1 sets its floor at 11-13. The pin sat at 11-15 because
basic-webserver 0.22.0, which the e2e suite rides, is built for `nightly-2026-11-15-f25da45`. From
`nightly-2026-11-12-ce942d6` on, a local or parameter that shadows a definition in an enclosing scope is a
`duplicate definition` warning. Stride's source has none. roc-ray 0.12.2's own source has many, and on that pin
`tools/roc-viz.sh` forgave a warning located inside that package and no other. roc-ray names no compiler at all, so the
viz app header carries no `roc:` field and the `setup-roc` default is the only pin.

The previous pin's notes follow; every SQLite call the engine makes is unchanged in basic-cli 0.28.

**basic-cli 0.26 replaced the SQLite API.** `Sqlite.open!` returns a `Db` connection, parameters are `${…}`
interpolations or `?` markers, and rows decode through `Decoder` values. The engine keeps its named-binding call shape
through `src/cli/Sql.roc`: each call opens a connection, rewrites `:name` parameters to numbered `?N` markers for their
position in `bindings` (longest name first, so `:s` cannot rewrite the front of `:start`), reads the whole row with
`Decoder.row`, and hands `|cols| |values|` decoders the column names and values. Failures are mapped back to
`SqliteErr(code, message)`, `NoRowsReturned`, `TooManyRowsReturned`, `RowsReturnedUseQueryInstead` and
`NoSuchField(name)`. A connection lives for one call, so a transaction goes through `Sql.transaction!`, which runs
BEGIN, the body's statements and COMMIT on one connection.

**`Cmd` has four ways to run a command.** `exec_output!` became `capture!` (stdout as text, a non-zero exit is
`BadExitStatus`; the default output limit is 16 MiB, so the zip import sets `output_limit(NoLimit)`), and `exec_cmd!`
became `call!`, whose failure carries the child's `Output` with an `Exited(code)` or `Signaled(signal)` status.

**`Http.send!` takes a trailing options record**; `{}` keeps the old behaviour of returning the first response.

**`main!`'s annotation crashes the type checker.** On this nightly,
`main! : List([Utf8(Str), UnixBytes(List(U8)), WindowsU16s(List(U16))]) => Try({}, _)` segfaults `roc check` once
`main!`'s body reaches `Output.emit_ok!`, whose error row carries an unresolved `JsonEncodeFailed(err)`. Without the
annotation the inferred type is the same and the module checks clean.

**roc-ray 0.11 types shader uniforms.** `Draw.Shader` and its `uniform_*!` handles are gone:
`Shader.from_source!(source, { res_x: w, res_y: h })` checks the record against the compiled program once, and the
values travel with the `Shader({ res_x : F32, res_y : F32 })` value into `frame.with_shader!`.

## Toolchain pin: `nightly-2026-09-27-a3ce7f1`

**Bumped 2026-09-29**, from `nightly-2026-09-16-a49a16f`, alongside basic-cli 0.23.0 and roc-ray 0.10.0. That tag is the
one roc-ray 0.10.0 declares as its supported compiler; basic-cli 0.23.0 sets a floor of `nightly-2026-09-23-c7852fd`.
With all three naming one tag, the viz build has no version skew to forgive.

Four things in the compiler and the platform force source changes, and a fifth, last below, held the harness until
basic-webserver 0.17.0:

**Tag unions in return position are open automatically.** An explicit `..` there is a `redundant open tag union`
warning, and both `roc check` and `roc build` exit non-zero on any warning — including warnings raised inside a
dependency's own source, which is what makes a platform that still writes `..` unbuildable on this compiler.

**basic-cli 0.23.0 hands `main!` only the arguments the user typed.** There is no program name at index 0, so a parser
matching `[_, "summary"]` silently reads the first real argument as the slot it meant to skip.

**A call to a let-bound closure whose arguments are all literals is treated as compile-time-known**, even when the
closure captures a runtime value, so an `if` or `match` on the result raises `unconditional condition`. Minimal repro:

```roc
f = |n| List.any(rows, |r| r > n)   # captures rows
if f(1.0) "hi" else "lo"            # unconditional condition
```

The same call written against a module-level function does not fire, and neither does a closure call whose argument is
itself a parameter. Lifting the closure and passing what it captured is the fix that does not depend on which of those
two properties the analysis is actually keying on.

**roc-ray 0.10.0 routes every external service through `App.Io`.** `update!` takes it as a third argument, and files,
SQLite, subprocesses and captures are reached through it rather than by ambient path: `io.sqlite().open!(dir, name)`
beneath a `Files.Dir`, `dir.read_bytes!(rel)`, `io.commands().run_utf8!(cmd)`, `io.capture().screenshot!(path)`. Opening
a directory or a database is legal in `init!` and in tasks and refused in `update!`, so a loader that needs one runs
where the window already spawned its work.

What an app may touch is declared in its startup config, and a filesystem declaration is matched against the TEXT of the
path. A directory under a home resolved at run time therefore cannot be declared from a literal: the config comes from
argv through `App.init_for_args`, and the launcher passes the path. An undeclared facility stops the app with a message
naming the declaration to add, which is why removing one is a usable negative control.

**basic-webserver 0.17.0 (2026-10-05) builds warning-free on this pin.** `tests/e2e.roc` rides basic-webserver; its
released platform source through 0.16.0 wrote `..` in return position at 60 sites, the compiler has opened those unions
implicitly since 2026-09-23 and warned on each, and `roc build` exits non-zero on any warning, so the harness could not
build on a released package until roc-lang/basic-webserver#237 removed the sites (60 in the platform, 121 in the
examples) and 0.17.0 carried it. Nothing in this repo worked around the wait: the two apps share one compiler on
purpose, there is no flag that downgrades a warning, and a wrapper that swallowed one would swallow the next real
warning too. Until the release, the engine side was verified against a patched copy of 0.15.0 supplied with
`roc build --replace-dep <the 0.15.0 URL> <copy>/main.roc`; on 0.17.0 the harness builds at zero warnings and both
suites pass on the released package.

## Toolchain pin: `nightly-2026-09-04-c125b82` (the hold below is LIFTED)

**Bumped 2026-09-04**, from `nightly-2026-08-27-8fa1a34`. Verified on x86_64 macOS with the nightly's own binary before
bumping: `roc check` clean, `just build` clean, `just test` and `just e2e` both `1111 == 1111` with ALL E2E CHECKS PASS.
Two source migrations were required.

First, roc#10975 replaced the ordering API: `compare` became `order_relative_to`, and the `[LT, GT, EQ]` tags became
`[Before, Same, After]`. That is 33 tag tokens and 4 call sites, and it is unavoidable for any bump past 08-27, because
the rename landed 2026-08-28, eight commits after that tag.

Second, **a record spread `{ ..acc, ... }` written in each branch of an `if`/`else` inside `List.fold` stops resolving
the accumulator's numeric type and defaults it to `Dec`**, so `I64` arithmetic on the accumulator fails to check.
Writing the record's fields out explicitly in each branch restores it; a single spread with no branching is fine.
`time_in_zones` and `band_step` are written that way for this reason. The same 13-line shape compiles on 08-27 and fails
from 08-30 on, so this is a change in the compiler rather than in the code.

**Bumped 2026-08-30**, from `nightly-2026-08-23-fb208ba`. No source change. Verified on x86_64 macOS before bumping:
`just test` → `1068 == 1068` and ALL E2E CHECKS PASS, every arm of `just e2e-sync` green.
**08-28 and 08-29 are MISCOMPILED — do not bump past 08-27 without re-measuring**: both crash ~20 pure `Metrics` expects
at runtime ("Roc application crashed: runtime error" in list-heavy code — resample/sort paths), measured on this machine
with each nightly's own binary. The regression entered between 08-27 and 08-28; whoever bumps next should check it
healed.

**Bumped 2026-08-24**, from `nightly-2026-08-17-b9ca140`. No migration cost this time — no source change of any kind.
Verified on x86_64 macOS before bumping: `roc check` clean, `just build` clean, `just test` → `653 == 653` and ALL E2E
CHECKS PASS, and every arm of `just e2e-sync` green (41, 18, 12, 10, 8, 7). The arm64 job is CI's to prove; it was not
run locally, because this machine is x86_64 and the apple_silicon nightly will not execute on it ("bad CPU type in
executable").

**Resolved 2026-08-17.** The segfault described in this section is fixed upstream, and the pin moved from
`nightly-2026-August-04-1cb06bc` to `nightly-2026-08-17-b9ca140`. Verified on the new pin: all eight modules green under
`roc test`, `just e2e` → ALL E2E CHECKS PASS. It was still broken on 2026-08-10 (`roc test` SIGSEGV on both `Render` and
`Streams`), so the fix landed between 08-10 and 08-17.

Bumping cost one migration: `Range` no longer coerces to `Iter`, so every `Iter.fold(0..<n, …)` needs
`Iter.fold((0..<n).iter(), …)` — 41 call sites. The 16 `.abs()`-on-an-unresolved-type-variable errors that appeared
alongside were downstream of the range typing and vanished with it.

The history below is kept because the traps in it are real and will apply to the next bump.

### What the hold was about (historical)

Every nightly from **2026-08-05 onward segfaulted the compiler** on this codebase. Verified on 2026-08-08: the
2026-08-05, 2026-08-06, 2026-08-07 and 2026-08-08 nightlies all crash; 2026-08-04 (the pin at the time) passes:
`roc test src/cli/Render.roc`. Nightlies live in `roc-lang/nightlies`, not `roc-lang/roc`; note the tag format changed
mid-window (`2026-August-05` → `2026-08-06`).

What breaks, precisely:

- `roc test src/cli/Render.roc` → `Segmentation fault (SIGSEGV) in the Roc compiler`, fault address 0x0. Bisected
  in-repo to the **24th** expect, the one calling `Render.progress_section(..., Ef, Asc)`.
- `roc check` is fine on the new nightlies. `roc build` is not — see below; an earlier version of this note said it was,
  because a successful build was mistaken for a working binary without ever running it.

Two traps if you re-test this:

- **`roc test` on a copy outside the repo silently runs 0 expects** and exits 0 or 1 — it needs the file in its project
  context under its own module name. A bisect done on `/tmp/RenderCut.roc` "passes" every variant and tells you nothing.
  Bisect in-place (copy the original aside, truncate `src/cli/Render.roc`, restore with a shell `trap`), and assert on
  the reported test COUNT, not just the exit code.
- The macOS asset you want is `roc_nightly-macos_x86_64-*`; `uname -m` on this machine reports `x86_64`, and the
  apple_silicon build dies with "bad CPU type in executable".

**Root cause: closures stored in tuples inside a list.** The heart of it, excerpted from the seven-line repro module:

```roc
cols = [("a", |r| F64.to_str(r.a)), ("b", |r| F64.to_str(r.a))]
Str.join_with(List.map(cols, |c| (c.1)(row)), ",")
```

(Both closures read `r.a` on purpose — that is the filed repro verbatim, and the second field is irrelevant to the
crash.)

That module fails with `hit a runtime error`. Put the same list behind a `match` on a tag union and it escalates to
`Segmentation fault (SIGSEGV) in the Roc compiler`. The runnable repros live in the upstream issue, not in this repo.

That second shape is exactly `RenderActivity.progress_section`, which picks its column list (header string + cell
closure per column) by lens — which is why that one expect takes the whole test run down.

**It is not confined to `roc test`.** `roc build` is hit too, and worse, a program can build with zero errors and then
crash at runtime. An app whose value comes from argv (so nothing folds at compile time) builds clean and dies with
`[ROC CRASHED]` when run; building stride itself with the 2026-08-08 nightly succeeds and the binary then exits 139 with
NO output at all on `progress <date>`. A green build proves nothing on these nightlies.

Filed upstream as [roc-lang/roc#10693](https://github.com/roc-lang/roc/issues/10693), which is **still open** — the
2026-08-17 nightly no longer reproduces it, but nobody has closed it, so "fixed upstream" is an observation and not a
provenance.

**Checklist for the next bump** (this part is live, not history): the compiler is pinned **once**, as the `roc-release`
input default in `.github/actions/setup-roc/action.yml`. Every workflow installs Roc through that composite action,
which also owns the download retry. A bump is that line plus the justfile's `viz_pin` path, and `just pin-check` fails
until the two agree.

**Bumping past `nightly-2026-08-27-8fa1a34` requires a source migration.** roc#10975 (merged 2026-08-28) replaced the
ordering API: `compare` became `order_relative_to` and the `[LT, GT, EQ]` tags became `[Before, Same, After]`. Measured
on x86_64 macOS against `nightly-2026-09-04-c125b82`: renaming 33 tag tokens and 4 `I64.compare` call sites takes
`just test` from 21 failures to 1, but `roc check` still reports 3 type mismatches where `I64` arithmetic inside the
`List.fold` accumulators of `time_in_zones` and `band_step` resolves to `Dec`. `nightly-2026-08-31-86e69b4` is not a
cheaper hop: it carries the same rename plus a `missing method` error in `Render.roc`.

## Behaviour that changed silently across a bump

`I64.from_str` / `U64.from_str` accept **exponent notation** on the 2026-08-17 pin and did not on 2026-08-04: `"1e3"`
was an error and is now 1000. Nothing in the suite could see it, because no test passed an exponent as an argument —
found only by differential-probing the two compilers over a battery of parse inputs.

It reaches judgment-tier MUTATING commands: `skip 1e1 "<reason>"` was "skip needs a numeric id" and now skips planned
session 10. Dates typed on the CLI are unaffected — `is_canonical_date` round-trips through `days_to_date_str`, so
`plan add 1e3-08-17 …` still refuses.

**Narrowed deliberately (#201), not pinned.** #197 pinned the accepting behaviour so a bump could not move it
silently; #201 then decided the surface on purpose. User-supplied numbers go through `Dates.arg_i64` / `arg_u64`
(optional minus, then digits) and `arg_f64` (the same, plus at most one dot), so the SHAPE stride accepts is defined by
those functions rather than inherited from whatever `from_str` does this month. The shape, not the whole set — overflow
stays the stdlib's call.

"User-supplied" turned out to mean more than argv, and each round of review found another tier of it: the ids AND the
other arguments of the same commands (`rate latest 1e1` wrote a 10/10 rating while `rate 1e1 5` was correctly refused),
the values behind `config set`, and the ids AND DATES in an imported CSV — where `7e2` became id 700 and the upsert
would have overwritten a real activity, and "Jul 1e2" stored a non-canonical `start_local` that string-windowing and day
arithmetic disagree about. Config values are validated at the WRITE now, not just narrowed at the read: refusing them
only at the read made `config set hr_z1_max 1.18e2` succeed, echo back, and then report missing_config. The e2e check
was INVERTED rather than deleted: it asserts the refusal, on a count argument and on a judgment-tier write, each
mutation-proved separately because the harness stops at the first failing check.

Do not "simplify" `arg_i64` back to a bare `from_str` — the narrowing is the fix. The lesson generalises: a green suite
proves the behaviour you TESTED is unchanged, and a compiler bump can move behaviour you never thought to test.
Differential-probe the primitives (float formatting, integer parsing and wrapping, sort stability, division and modulo
on negatives) against the old compiler before trusting a bump.

## CLI flags: `=`, never a space

`--output=stride`, `--main=src/cli/main.roc`, `--opt=dev`, `--target=x64musl`. A space-separated `--output stride` fails
with a confusing error — it broke a release build once and a `roc test --main` invocation another time.

**Build with `--opt=dev`** for build time: seconds for the command and the window, against minutes and hours with
`--opt=speed`, which only a release and `.github/workflows/optimised.yml` use, on GitHub's runners and never on an
athlete's or a developer's own machine. The hours are its specialization step (`--specialize=yes`, that mode's default),
which compiles a copy of a function for every function passed to it, and takes close to all the memory of a 16 GB
runner. A time or a frame rate measured on a dev build says nothing of the released app: the released one is about ten
times faster at scoring and at decoding a map tile. The miscompile below was fixed by the 2026-08-17 pin. Historically
the default `--opt=speed` MISCOMPILED this codebase (issue #32's intermittent SIGABRT; it also silently dropped the
`progress` pace column, which e2e catches).

## Syntax

- Module = **type-module**, no `module [...]` header. A namespace module: `Name :: [].{ <defs> }`. A tag-union module:
  `Name :: [Tag, Tag(Str), …].{ <defs> }`. A record-backed nominal type uses `:=`:
  `Name := { field : T }.{ <methods> }`.
- **Type application needs parens**: `List(Str)`, `Try(ok, err)`, `Dict(K, V)`.
- **`Result` → `Try(ok, err)`**; constructors stay `Ok`/`Err`.
- **`when … is` → `match … { Pattern => expr … }`** (braces, `=>` arms, no `is`).
- **`Bool.true`/`Bool.false` → `True`/`False`** (bare tags; `Bool.False` also works).
- Number parse/format live on the number type: **`U64.from_str(s)`**, `U64.to_str(n)` (NOT `Str.to_u64`/`Num.to_str`).
- **`expect`s go at file top level, OUTSIDE the `.{}` block, and reference members QUALIFIED** (`Command.parse(...)`).
  Inside the block they compile but `roc test` runs 0 of them — silent test loss, watch for it.
- **Filename MUST match the module type name** (`Csv.roc` → `Csv :: …`).
- **`if cond then a else b` → `if cond a else b`** (no `then`), or block form `if cond { … } else { … }`. Record
  branches work inline: `if c { ..r, x: 1 } else …`.
- **Record update `{ acc & f: v }` → spread `{ ..acc, f: v }`.**
- **Blocks with local bindings need `{ }`** — a `parse = |x| { y = …; z }` body, a match/if branch that binds, and an
  `expect { h = …; bool }` all need braces.
- **Number suffix `0u64` → `0.U64`.**
- **Multiline strings: `"""…"""` is GONE** → line-prefixed, each line starts with `\\` (Zig-style). Keep the CONTENTS
  byte-identical (SQL text/alignment/comments unchanged) — only the Roc delimiter changes.
- **Integer division is `//`.** Bare `/` produces a Frac and won't type-check where an integer is expected.

## Stdlib renames

- `List.walk` → `List.fold`; `List.walk_until` → `List.fold_until`; `List.walk_with_index` → `List.fold_with_index`
  (closure `|acc, elem, index|`).
- `List.range(...)` + walk → **`Iter.fold(a..<b, init, fn)`** (or `a..=b` inclusive). The
  **`|>` pipe operator is REMOVED**. `List.range`/`At`/`Before` gone.
- `List.set(l,i,v)` now returns `Try(List, [OutOfBounds])` → chain `.ok_or(acc)`.
- `Str.to_u64` → `U64.from_str`; `Str.to_i64` → `I64.from_str` (err tag `BadNumStr`).
- `Num.to_str(x)` → `<Type>.to_str(x)` e.g. `I64.to_str`. `Num.to_f64(x)` → `x.to_f64()`; `Num.to_u64`(I64→U64) →
  `x.to_u64_wrap()`; `Num.to_i64`(U64→I64) → `x.to_i64_wrap()`.
- **Narrowing needs the `_wrap` form** — `.to_u8()` on a value that may exceed the range fails; use `.to_u8_wrap()`.
- `Num.pow(x,y)` → `x.pow(y)`; `Num.max/min` → `x.max(y)/x.min(y)`; `Num.abs(x)` → `x.abs()`; `Num.rem(a,b)` → `a % b`;
  `Num.round(x)` → `x.round_to_u64_try().ok_or(0)` (or `_i64_`).
- **`Result` module is GONE → `Try` + methods**: `Result.with_default(r,d)` → `r.ok_or(d)`; `Result.map_ok` → `.map_ok`;
  `Result.map_err` → `.map_err`; `Result.is_ok/is_err` → `.is_ok()/.is_err()`.
- `Str.to_utf8(s)` → `s.to_utf8()` (method). `Str.split_first` err is now `NotFound`.
- **Record patterns are CLOSED by default** → partial destructure needs `{ field, .. }`.
- Number literals carry a typed suffix: `0.I64`, `0.0.F64`, `0.U64`, `3.5.F64`.
- Tag-union + `Try` equality IS auto-derived here, so `== Ok(x)` / `== SomeTag` often compiles — keep `==` when it does;
  fall back to match-based only when it errors.
- **Float `==` compiles and compares exactly**, so an expect on a computed float uses a tolerance:
  `(x - y).abs() < 0.001` (NOT `Num.abs` — see the method-style line above; it fails the build with DOES NOT EXIST).
- Unchanged:
  `List.sum/all/any/is_empty/len/append/concat/repeat/first/last/get/map/map2/ contains/find_first/keep_if/take_first/take_last`,
  `Str.trim/split_on/with_ascii_lowercased`, `${}` interpolation.

## Platform (basic-cli 0.23)

Written against 0.23. The 0.26 changes to SQLite, `Cmd` and `Http` are in the 2026-10-29 pin section at the top; the
engine reads SQLite through `src/cli/Sql.roc`, which keeps the call shapes below.

- Header: `app [main!] { pf: platform "…/0.23.0/….tar.zst" }`. HTTP data types (Method/Request/Response) come from the
  `http` package, not `pf`.

- **argv — decode with `OsStr.display`, never hand-match the tags.** `main!` receives
  `List([Utf8(Str), UnixBytes(List(U8)), WindowsU16s(List(U16))])`, which IS the platform's `OsStr` type. Use:

  ```roc
  args = List.map(raw_args, |a| OsStr.display(a))
  ```

  `OsStr.display` decodes all three arms (including Windows UTF-16) best-effort, invalid text → U+FFFD. Roc has no
  `Str.from_utf16` builtin, but the platform owns the decoding, so macOS + Linux + Windows all just work.

  > Matching the tags by hand and stubbing `WindowsU16s(_) => ""` is how stride shipped a Windows binary that ignored
  > every argument (fixed in #46). Don't.

- **Sqlite API is ~UNCHANGED**: `Sqlite.query!({path, query, bindings, row})`, `query_many!`, `execute!`; decoders
  `Sqlite.i64/str/f64/u64/nullable_*`; `decode_record`; `Binding {name, value}`;
  `Value [Null, Real, Integer, String, Bytes]` all identical. ONE change: `path` is `Path.Path`, not `Str` — wrap via
  `Path.utf8` (import pf.Path). There is no `Path.from_str`; reaching for it fails the build with DOES NOT EXIST.

- **Never `Sqlite.query!` a maybe-absent key.** Load optional config with `query_many!` and treat the empty list as
  absent. (On basic-cli 0.21 through 0.23 a missing row returns `Err(NoRowsReturned)`, so an unhandled `?` exits 1. The
  deterministic SIGABRT this note used to claim was the alpha4 / 0.20 behaviour — the rule is unchanged, the failure
  mode is milder than advertised.)

### Sqlite row decoders

The alpha4 record-builder form is GONE. New form is an explicit two-stage decoder:

```roc
row: |cols| |stmt| {
    id = Sqlite.i64("id")(cols)(stmt)?
    name = Sqlite.str("name")(cols)(stmt)?
    Ok({ id, name })
}
```

i.e. each `field: Sqlite.TYPE("col")` → `field = Sqlite.TYPE("col")(cols)(stmt)?`, wrapped in
`|cols| |stmt| { … Ok({ … }) }`. Single-column stays `row: Sqlite.str("x")`. Also: `?` can map errors
(`… ? |err| Tag(err)`); `for x in list { }` loops exist.

## Builtin JSON (roc-json is dropped)

- **Decode**: annotate the target type, then `Json.parse(str)`. Type-directed, no manual decoders. Returns
  `Try(T, [InvalidJson(Str), MissingRequiredField(Str), ..])`. `Json.parse_trailing_commas(str)` for lenient. Optional
  field: `Try(T, [Missing])`. So `Decode.from_bytes(Str.to_utf8(text), Json.utf8)` → `Json.parse(text)`.
- **Encode**: `Json.to_str(value) -> Str`. So `Encode.to_bytes(v, Json.utf8)` → `Json.to_str(v)`.
- **`null` inside a typed `List(F64)` is REJECTED** (the whole decode Errs). Fix: Str-replace `null` → `-1` in the raw
  JSON before parsing; stream values are never negative, so downstream `valid_hr`/`valid_watts` drop the `-1`s,
  preserving the index-aligned drop-nulls behaviour.
- A bare tag serializes as a STRING (`True` → `"True"`). Give JSON payload fields real `Bool` types, not bare tags.

## Traps in everyday code

Measured toolchain behaviour on the current pin, as opposed to the syntax changes above.

### Shaping data

- **`{ ..r, f: v }` only updates fields; it cannot add one.** To widen a record, construct it field by field (the
  `enriched` build in `Plan.roc`).
- **`Str` has no ordering operator.** `a < b` on two `Str`s fails with MISSING METHOD. Parse dates to a day number with
  `Dates.date_str_to_days` and compare `I64`. SQLite does compare text, which is why a stored date must be canonical
  `YYYY-MM-DD` (`Dates.is_canonical_date`).
- **A fractional literal that only arithmetic and `==` constrain defaults to `Dec`**, a decimal, so `0.1 * 3.0 == 0.3`
  holds; in `F64`, `0.1.F64 * 3.0 == 0.3` is false.
- **A float literal whose type nothing fixes has no methods.** In `(4.0 / 3.0).pow(3.0)` nothing decides the type, so
  `.pow` fails with MISSING METHOD ("this number's type never resolved"). A suffix on one literal, `4.0.F64`, fixes it.
- **A plain record type is never a nominal type with the same fields.** A record literal written where `Draw.Vector2`
  (roc-ray's `Math.Vec2`) or `Draw.Rect` is expected becomes one, but a value annotated `{ x : F32, y : F32 }` stays a
  plain record and fails with TYPE MISMATCH at a draw call. Annotate points and rectangles that reach roc-ray with its
  types (`Geo.Pt`, `Labels.Pt` and `Marks.Pt` are `Math.Vec2`); a module that draws through Marks uses `Marks.Pt`, since
  the marks guard refuses any `Draw` type there but `Draw.Frame`.

### Performance

- **`List.sort_with` degrades to O(n²) on already-sorted input**, which is how streams arrive. Check first and sort only
  when needed (`Metrics.ascending_by_t` / `sorted_by_t`).
- **`List.concat([x], acc)` inside a fold copies the accumulator every step**, so it is quadratic. Fold and prepend
  instead (`Render.reverse_list`).

### Compiler behaviour that reads like a bug

- **`if` without `else` is legal as a statement and has type `{}`**, so one used as a value fails with TYPE MISMATCH. A
  guard with more code after it drops the `} else {}`; one that is the block's value keeps it, which is why the draw
  loops carry them as each lambda's tail.
- **A compile-time-known condition is a warning, and roc exits 2 on any warning.** `if False { … }` raises UNCONDITIONAL
  CONDITION, so a guard stubbed off that way fails every gate. Delete the guard instead.
- **Interpolating a compile-time-constant `""` can crash the backend** in `str_concat` (a heap-corruption SIGABRT). Bind
  a `:flag = 0/1` in the WHERE rather than splicing an optional fragment into SQL.

### Testing

- **Effectful `expect`s do not run under the test runner**; the e2e harness covers everything effectful.
- **`roc test` caches.** A rerun of unchanged code prints the summary a fresh run prints; `--no-cache` forces every
  expect to run. Prove a new expect runs by breaking it and watching it fail.
- **`roc test` counts an expect that does not compile apart from passes and failures**: the summary reads
  `N passed / M failed / K compiler errors` and the run exits 1 while every compiled expect still runs. The exit code is
  the verdict; `--verbose` lists each expect that passed as `PASS: <file>:<line>`, which `tools/roc-viz.sh` matches
  against the expects the source declares to catch one that stops running.
- **`roc test --main=src/cli/main.roc <module>` runs every expect reachable from the app**, so its count is not that
  file's.
- **The e2e harness stops at the first failing `check!`.** A negative control that reverts two fixes at once proves only
  the first; revert one at a time.

### Platform

- **Verify an API against the platform's docs or its source in `~/.cache/roc/packages/` before writing against it.**
- **The engine reaches SQLite only through `src/cli/Sql.roc`.** Each call opens its own connection, so statements that
  must share one (BEGIN … COMMIT) go through `Sql.transaction!`; a BEGIN sent through `Sql.execute!` ends with its
  connection.
- **SQLite type affinity: an INTEGER column rejects an `Sql.f64` decoder.** `CAST(… AS REAL)` in the SELECT when unsure.
- **A crash at a host-boundary symbol names where corruption surfaced, not where it was caused.** Bisect by removing one
  ingredient at a time, and reach for guard-malloc early (`DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib` under lldb),
  which faults at the culprit instruction.

### Style

- **Layout is `roc fmt`'s.** A gate or probe that greps source must not anchor on indentation, on where a string literal
  starts, or on whether an `if` condition has parentheses: the formatter decides all three.
- **If/else braces:** braceless when both branches are single short expressions
  (`if (stamp == 0) Null else Integer(stamp)`); braces once a branch binds a local, spans lines, or nests another if or
  match.
