# stride — common actions. `just` alone runs the full test suite.

# overridable: ROC=/path/to/roc STRIDE_LINKER="--linker=legacy" just test
# The exact compiler version is pinned as the `setup-roc` action's roc-release default, which
# is what CI installs and what a contributor should match. This resolves whatever `roc` is
# on PATH rather than pinning a path, so set ROC= if you keep several versions around.
roc := env("ROC", "roc")
linker := env("STRIDE_LINKER", "")
# a loopback port nothing listens on, which the offline suite and the weather
# driver point STRIDE_WEATHER_BASE at so a fetch that should not happen fails
# rather than reaching the internet; below 1024, so no test run can bind it
wx_dead_port := env("WX_DEAD_PORT", "9")

default: test

# The recipes that run roc first check that it reports the pinned release
# (tools/roc-version-check.sh), so a local run cannot go green on a compiler
# CI does not use; the message names the install and the relink that fix it.
_roc-pin:
    sh tools/roc-version-check.sh "{{roc}}"

_roc-viz-pin:
    sh tools/roc-version-check.sh "{{roc_viz}}"

# type-check without building
check: _roc-pin
    {{roc}} check src/cli/main.roc

# rewrite every .roc file into `roc fmt` form; CI fails a PR that skips this
fmt: _roc-pin
    {{roc}} fmt src tests

# what CI runs: exits non-zero if any .roc file is not in `roc fmt` form
fmt-check: _roc-pin
    {{roc}} fmt --check src tests

# build the binary. --opt=dev on purpose, but for BUILD TIME (~14s against ~2min), not
# correctness: the optimized backend's miscompile (#32) was fixed by the 2026-08-17 pin.
# CI and the release workflow both pin dev, so match them here or `just test` tests a
# binary nobody ships.
build: _roc-pin
    {{roc}} build src/cli/main.roc --output=stride --opt=dev {{linker}}

# full suite: pure expects -> fresh build (must succeed!) -> effectful e2e.
# Every run is `roc test --verbose`; their PASS lines together go to
# tools/expects-ran.sh, which fails when an expect any engine module declares
# (src/cli, src/core, src/net, src/strength) passed in none of them, so a
# module whose expects no line below reaches fails here.
test: _roc-pin
    #!/usr/bin/env bash
    set -euo pipefail
    ran="$(mktemp)"
    one="$(mktemp)"
    trap 'rm -f "$ran" "$one"' EXIT
    t() {
        "{{roc}}" test --verbose "$@" > "$one" 2>&1 || { cat "$one"; exit 1; }
        grep -v '^PASS: ' "$one" || true
        cat "$one" >> "$ran"
    }
    # core first: both binaries depend on it, and its modules are
    # self-contained so they need no app context
    t src/core/Fit.roc
    t src/core/Fmt.roc
    t src/core/Sports.roc
    t src/core/Units.roc
    t src/core/Series.roc
    t src/core/Bus.roc
    t src/core/Route.roc
    t src/core/Laps.roc
    t src/core/RepMax.roc
    t src/core/Load.roc
    t src/core/Words.roc
    t src/core/Weather.roc
    t src/core/Platform.roc
    t src/core/ZoneSource.roc
    # net next: the HTTP package both binaries import. Its pure modules run
    # bare; Client imports http, so its expects run with OpenMeteo, which
    # imports it, below
    t src/net/Seam.roc
    t src/net/Status.roc
    t src/net/Headers.roc
    t src/net/Body.roc
    # every engine module takes --main: core is imported TRANSITIVELY (Command
    # reaches it through Metrics), and a bare module run carries no package
    # map, so every expect below the import fails to resolve
    t --main=src/cli/main.roc src/cli/Metrics.roc
    t --main=src/cli/main.roc src/cli/Dates.roc
    t --main=src/cli/main.roc src/cli/Pace.roc
    t --main=src/cli/main.roc src/cli/Intensity.roc
    t --main=src/cli/main.roc src/cli/Scoring.roc
    t --main=src/cli/main.roc src/cli/Targets.roc
    t --main=src/cli/main.roc src/cli/Fitness.roc
    t --main=src/cli/main.roc src/cli/Projection.roc
    t --main=src/cli/main.roc src/cli/Curves.roc
    t --main=src/cli/main.roc src/cli/Durability.roc
    t --main=src/cli/main.roc src/cli/Progress.roc
    t --main=src/cli/main.roc src/cli/Intervals.roc
    t --main=src/cli/main.roc src/cli/Thresholds.roc
    t --main=src/cli/main.roc src/cli/Render.roc
    t --main=src/cli/main.roc src/cli/RenderSync.roc
    t --main=src/cli/main.roc src/cli/RenderActivity.roc
    t --main=src/cli/main.roc src/cli/RenderFitness.roc
    t --main=src/cli/main.roc src/cli/RenderPlan.roc
    t --main=src/cli/main.roc src/cli/RenderDoctor.roc
    t --main=src/cli/main.roc src/cli/RenderWeather.roc
    t --main=src/cli/main.roc src/cli/Health.roc
    t --main=src/cli/main.roc src/cli/Drain.roc
    t --main=src/cli/main.roc src/cli/Csv.roc
    t --main=src/cli/main.roc src/cli/Command.roc
    t --main=src/cli/main.roc src/cli/Config.roc
    t --main=src/cli/main.roc src/cli/Platform.roc
    t --main=src/cli/main.roc src/cli/Streams.roc
    t --main=src/cli/main.roc src/cli/WorkRest.roc
    t --main=src/cli/main.roc src/cli/Sql.roc
    t --main=src/cli/main.roc src/cli/OpenMeteo.roc
    t --main=src/cli/main.roc src/cli/Strava.roc
    t --main=src/cli/main.roc src/cli/ReportStrength.roc
    # Strength carries the src/strength package's expects too: a package
    # module that imports core resolves only through an app declaring both,
    # so a bare run of src/strength/Peloton.roc cannot find Units, and
    # --main reads its sibling import as an app path
    t --main=src/cli/main.roc src/cli/Strength.roc
    just build
    sh tools/expects-ran.sh engine "$ran"
    sh tools/test-baseline.sh engine
    just build
    just e2e

# issue-state claims in comments vs the tracker. Needs `gh` auth, so its own recipe —
# a suite that fails without network is worse than no check.
issue-claims:
    sh tools/issue-claims.sh

# commands the docs name vs the binary's own table (#219/#252). Needs a built binary.
# `sh`, not `bash`: the script is POSIX and bash would let a bashism in unnoticed.
command-claims: build
    sh tools/command-claims.sh

# every repo path and ADR number named in AGENTS.md, the skill and docs/*.md exists.
# Reads the tree only: no binary, no database, no network.
doc-links:
    sh tools/doc-links.sh

# the skill's payload literals against schemas/v3. Deliberately NOT dependent on `build`:
# it reads source and schemas only, never runs the binary, so it cannot touch a database.
skill-shapes:
    sh tools/skill-shapes.sh

# src/core/WindowsZones.roc is what tools/windows-zones.sh generates from CLDR's
# zone files in tools/cldr/. Reads source only — no binary, no database.
windows-zones:
    sh tools/windows-zones.sh --check

# Every TEXT column decoded by `Sqlite.str` or `Sqlite.nullable_str` must be projected
# through CAST(... AS TEXT).
# Reads source only — no binary, no database.
blob-safety:
    sh tools/blob-safety.sh

# Every strength-set adapter (src/strength) is a row in src/cli/Strength.roc's
# ordered table, in pinned order, and ships a real sample of its source's text
# pinned by its own expect (ADR 0018). Reads source only — no binary, no
# database.
adapter-fixtures:
    sh tools/adapter-fixtures.sh

# validate this machine's real payloads against the published contract
# (schemas/v3/*.json). e2e runs the same validator against fixtures; this is the
# "does MY data conform" pass, for after a schema or payload change. Depends on
# build so it can never report "conforms" because ./stride was missing, and it
# EXITS NON-ZERO on a violation — a checker that always succeeds is decoration.
schema-check: build
    #!/usr/bin/env sh
    # No `set -e`: each capture is allowed to fail so the `if` below can PRINT
    # what went wrong. Under set -e the shell aborted on the failing pipeline
    # and the diagnostic — already captured, thanks to 2>&1 — was never shown.
    rc=0
    # `commands` needs no database, so it is the one payload check that can
    # never be skipped — a real contract test even on a fresh install
    errs=$(STRIDE_FORMAT=json ./stride --help 2>&1 | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/commands.json -f tools/validate.jq 2>&1 || true)
    if [ -n "$errs" ]; then echo "commands:"; echo "$errs"; rc=1; else echo "commands: conforms"; fi
    # DERIVED from the command table, never written out — a hand-written copy drifted.
    # `activity` is excluded and handled below (its argument comes from the data).
    # The `mutates == false` filter is a SAFETY property: it is why this recipe may run
    # against a real database — invoking a writing command is impossible by construction.
    checked=0
    rejected=0
    forms=$(mktemp) || { echo "schema-check: mktemp failed"; exit 4; }
    trap 'rm -f "$forms"' EXIT
    # command<TAB>arg<TAB>example — the satisfying value lives beside the argument in
    # the table (#257), so no second answer can drift.
    ARGEX=$(STRIDE_FORMAT=json ./stride --help | jq -r '.data.commands[] | .name as $n | .args[]? | [$n, .name, .example] | @tsv')
    # FIELD 3, not the whole variable: rows still emit when every example is empty, so a
    # whole-variable guard cannot detect the state its own message names.
    case "$(printf %s "$ARGEX" | cut -f3 | tr -d '\n')" in
      "") echo "schema-check: the help payload declares argument rows but no examples — the TABLE is broken, not the payloads" >&2; exit 4 ;;
    esac
    STRIDE_FORMAT=json ./stride --help | jq -r '
        .data.commands[]
        | select(.mutates == false and .network == false and .interactive == false and .schema != "")
        | select(.name != "activity")
        | [.name, .schema, ([.args[] | select(.required) | .name] | join(" "))]
        | @tsv' > "$forms"
    # A derivation yielding nothing looks like a suite with nothing to say — count it.
    nforms=$(wc -l < "$forms" | tr -d ' ')
    # DERIVED expectation: asking the table twice and comparing names which side moved,
    # and catches jq truncating mid-stream (`> "$forms"` discards jq's status, no set -e).
    want=$(STRIDE_FORMAT=json ./stride --help | jq -r '[.data.commands[] | select(.mutates == false and .network == false and .interactive == false and .schema != "" and .name != "activity")] | length')
    # NUMERIC first: an empty operand makes `[ "" -lt 15 ]` take the ELSE branch —
    # failing OPEN.
    case "$nforms" in ''|*[!0-9]*) echo "schema-check: could not count the derived forms (got '$nforms')"; exit 4 ;; esac
    case "$want" in ''|*[!0-9]*) echo "schema-check: could not read the expected form count from the table (got '$want')"; exit 4 ;; esac
    # TWO guards, two directions. ABSOLUTE on the TABLE side: both counts come from the
    # SAME predicate, so a collapsed predicate moves both together and the equality below
    # passes 0 == 0.
    if [ "$want" -lt 15 ]; then
        echo "schema-check: the command table declares only $want read-only schema-bearing forms — the selector is broken, not the table"
        exit 4
    fi
    # RELATIVE on the DERIVATION side: catches jq truncating mid-stream, which the
    # floor alone shrugs at — deleting `.args` from one entry drops the derived count by
    # one while leaving the floor satisfied.
    if [ "$nforms" -ne "$want" ]; then
        echo "schema-check: derived $nforms forms but the command table declares $want — the derivation is broken, not the payloads"
        exit 4
    fi
    echo "schema-check: $nforms forms derived from the command table"
    # Globbing OFF for the loop only: $req/$inv are unquoted on purpose (form names must
    # word-split), so a placeholder like <file*> would otherwise expand against the repo
    # root. Restored after — the schema-lint sweep below needs its glob.
    set -f
    while IFS="$(printf '\t')" read -r c schema req; do
        inv="$c"
        skipform=""
        # Two opposite verdicts: `skipform` = this recipe cannot supply a value (its own
        # bug, FAILS); `nodata` = the database has nothing to name (a data fact, skips).
        nodata=""
        keyfault=""
        for a in $req; do
            v=""
            case "$a" in
                # Values come FROM THE TABLE (#257) — the same place the argument's
                # existence does, so three drifting copies became none, and a derived
                # argument the command rejects is structurally impossible (#253). An
                # EMPTY example = "not statically knowable" and FAILS rather than skips:
                # a new required argument must break loudly, not quietly drop its form.
                "<key>")
                    keyout=$(STRIDE_FORMAT=json ./stride config 2>&1)
                    keyerr=$(printf '%s' "$keyout" | jq -r '.error.code // empty' 2>/dev/null)
                    if [ -n "$keyerr" ]; then
                        keyfault="$keyerr"
                        v=""
                    else
                        # the listing marks rather than filters; only readable rows
                        # have a payload for `config get`
                        v=$(printf '%s' "$keyout" | jq -r '[.data.keys[] | select(.status == "settable" or .status == "managed")][0].key // empty')
                        [ -z "$v" ] && nodata="no config key this database has set is one config get returns a payload for"
                    fi ;;
                *)
                    v=$(printf %s "$ARGEX" | awk -F"\t" -v c="$c" -v a="$a" '$1 == c && $2 == a { print $3; exit }')
                    [ -z "$v" ] && skipform="no example declared for required argument $a — the command table must supply one"
                    ;;
            esac
            inv="$inv $v"
        done
        if [ -n "$skipform" ]; then echo "$c: FAILED ($skipform)"; rc=1; continue; fi
        # a fault reading the LISTING is a fault, not an absence — same wording the data-fault
        # arm below uses, so the two cannot be told apart by the reader either
        if [ -n "$keyfault" ]; then echo "$c: FAILED ($keyfault) — the database holds a value the engine cannot read; no payload was produced"; rc=1; rejected=$((rejected + 1)); continue; fi
        if [ -n "$nodata" ]; then echo "$c: skipped ($nodata)"; checked=$((checked + 1)); continue; fi
        out=$(STRIDE_FORMAT=json ./stride $inv </dev/null 2>&1 || true)
        # THREE outcomes: legitimately-nothing-to-say skips; a broken install fails
        # (envelopes made those skippable, which is why they are enumerated); a rejected
        # INVOCATION is this recipe's own bug — the third arm.
        code=$(printf '%s' "$out" | jq -r '.error.code // empty' 2>/dev/null)

        # ALLOWLIST, not denylist: under a denylist a wrong derived argument read as
        # "skipped (bad_metric)" — indistinguishable from a thin database, exit 0, nothing
        # validated. Only codes that genuinely mean "nothing to say" skip.
        # KNOWN GAP: the e2e mutation sweep grew a `stalled` check for `usage` (it asserts
        # every read-only form reached its handler); this recipe never inherited one.
        case "$code" in
            "") ;;
            # `not_set` moved to the REJECTED arm (#254): after the filler started coming
            # from `stride config`, seeing it means the binary contradicted itself within
            # one run. `irregular_anchor` is the definition of nothing-to-say — one
            # measurement found 372 of 389 real sessions irregular, and in the rejected
            # arm that made an intermittent false red, which teaches the reader to ignore
            # it. The three date-message codes (`no_workout_on_date`,
            # `no_intervals_on_date`, `unscorable`) have argument-dependent messages, so
            # they would belong in the rejected arm if this loop could ever derive a wrong
            # date for a form that emits them. It cannot: the only emitters are `progress`
            # and `reps`, both declare ZERO required arguments, and the loop supplies
            # required ones only — so they run bare and no date is derived at all.
            # (`project` DOES take a required date but emits neither, only `bad_date` and
            # `bad_target` — which no skip arm claims, so they reach the unclassified
            # catch-all and are loud at rc=1 rather than skipped.) What to watch: `progress`
            # or `reps` making its date required would derive the table's example, answer
            # `no_workout_on_date`, and silently skip.
            no_activities|no_data|no_power_data|no_cp_fit|no_cs_fit|missing_config|no_scorable_workouts|no_workout_on_date|no_detected_intervals|no_intervals_on_date|unscorable|irregular_anchor|no_viz_capabilities)
                echo "$inv: skipped ($code)"; checked=$((checked + 1)); continue ;;
            # DATA FAULTS — true statements about the DATABASE, not about the invocation,
            # so they must not get the rejection message below, which says the opposite and
            # would send the reader hunting for a bug in this recipe while their database is
            # corrupt. #183's arm plus the unreadable_* family (#206, #247).
            #
            # Not skipped, for a reason worth stating: `season`, `summary`, `plan` and
            # `compare` can ALL raise the #247 date codes, so allowing them to skip would
            # silently drop four forms' worth of coverage, on exactly the
            # databases where payload validation matters most. They are also
            # argument-independent, so failing on them can never be a false accusation
            # caused by this recipe's own derived filler.
            no_database|unreadable_database|corrupt_database|database_error|unreadable_config|unreadable_activity_date|unreadable_daily_load_day)
                echo "$inv: FAILED ($code) — the database holds a value the engine cannot read; no payload was produced"
                rc=1; rejected=$((rejected + 1)); continue ;;
            # the ENGINE broke — a third thing, and neither of the two above. The recipe
            # discards $out, so without echoing it the CLI's own "please open an issue"
            # text never reaches the reader.
            internal_error)
                echo "$inv: FAILED (internal_error) — stride hit an unhandled failure; this is a bug, not the data and not the invocation"
                printf '%s\n' "$out" | jq -r '.error.message' 2>/dev/null
                rc=1; rejected=$((rejected + 1)); continue ;;
            # REJECTED INVOCATIONS, enumerated. This is the recipe's own bug: it derived an
            # argument the command would not take.
            usage|unknown_command|bad_count|bad_metric|bad_pace|bad_period|bad_value|bad_watts|derived_key|unknown_key|not_set)
                echo "$inv: FAILED ($code) — the derived invocation was rejected, not the database"; rc=1; rejected=$((rejected + 1)); continue ;;
            # ...and the TRUE catch-all, which knows nothing and says so. `*)` used to do
            # two jobs — "genuinely a rejected invocation" and "nobody has classified this
            # code" — and only the first deserved that message. Conflating them is how
            # `irregular_anchor` spent this PR telling users their invocation was wrong
            # about a perfectly healthy database.
            *)
                echo "$inv: FAILED ($code) — schema-check has not classified this code; it does not know whether this is the data or the invocation"
                rc=1; rejected=$((rejected + 1)); continue ;;
        esac
        errs=$(printf '%s' "$out" | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/$schema -f tools/validate.jq 2>&1 || true)
        checked=$((checked + 1))
        if [ -n "$errs" ]; then echo "$inv:"; echo "$errs"; rc=1; else echo "$inv: conforms"; fi
    done < "$forms"
    # reconcile the counts — announcing "N derived" without counting executions lets the
    # output say N while validating zero.
    set +f
    # rejections counted separately, so this fires only on a genuine drop-out.
    if [ "$((checked + rejected))" -ne "$nforms" ]; then
        echo "schema-check: derived $nforms forms but reached only $((checked + rejected)) — the loop dropped some"
        rc=1
    fi
    # `activity` sampling. #249 hoists undateable rows to the TOP of `activities` and
    # `activity <id>` refuses exactly those, so the sampler WALKS rows rather than taking
    # .data[0] — otherwise the databases that most need activity.json validated only ever
    # exercise the refusal path. A DECLARED refusal is a pass (a correct refusal has no
    # payload to match; the envelope check covers the error shape); only an UNDECLARED
    # code is a finding. PER-COMMAND codes only, never the universal set:
    # `internal_error` is universal BECAUSE it is the catch-all, and accepting it here
    # once turned a real crash into a green run.
    acts=$(STRIDE_FORMAT=json ./stride activities 20 2>&1 || true)
    acode=$(printf '%s' "$acts" | jq -r '.error.code // empty' 2>/dev/null || true)
    ids=$(printf '%s' "$acts" | jq -r '.data[]?.id // empty' 2>/dev/null || true)
    # PARSEABILITY first, its own branch: both derivations suppress jq errors, so
    # unparseable output leaves both empty and would read as "no activities yet" at rc=0
    # over a full database — `// empty` cannot tell "no rows" from "could not parse".
    if ! printf '%s' "$acts" | jq -e . >/dev/null 2>&1; then
        echo "activity: cannot sample — \`activities\` did not return JSON"; rc=1
    elif [ -n "$acode" ]; then
        echo "activity: cannot sample — \`activities\` itself refused with $acode"; rc=1
    elif [ -z "$ids" ]; then
        # Can fail open (no-id rows land here at rc=0) — but every such shape violates
        # activities.json, which the forms loop validates in the same run, so the recipe
        # is red anyway. That redundancy is load-bearing: if `activities` ever joins the
        # `select(.name != "activity")` exclusion, this becomes a genuine silent pass.
        echo "activity: skipped (no activities yet)"
    else
        decl=$(STRIDE_FORMAT=json ./stride --json --help | jq -r '[.data.commands[] | select(.name == "activity") | .error_codes // []] | flatten | join(" ")' 2>/dev/null || true)
        # The universal set, read so it can be REFUSED rather than trusted. Safe only
        # while no form declares a universal code in its own error_codes — true today,
        # enforced nowhere; adding `internal_error` to a form list would silently return
        # this to passing on it.
        uni=$(STRIDE_FORMAT=json ./stride --json --help | jq -r '(.data.universal_error_codes // []) | join(" ")' 2>/dev/null || true)
        validated=0
        lastcode=""
        for id in $ids; do
            raw=$(STRIDE_FORMAT=json ./stride activity "$id" 2>&1 || true)
            code=$(printf '%s' "$raw" | jq -r '.error.code // empty' 2>/dev/null || true)
            if [ -z "$code" ]; then
                # ONE payload by design — the walk stops at the first row that yields one;
                # widening to structural variation means deciding "enough shapes".
                errs=$(printf '%s' "$raw" | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/activity.json -f tools/validate.jq 2>&1 || true)
                if [ -n "$errs" ]; then echo "activity $id:"; echo "$errs"; rc=1; else echo "activity $id: conforms"; fi
                validated=1; break
            fi
            lastcode="$code"
            case " $uni " in
                *" $code "*) echo "activity $id: refused with UNIVERSAL code $code, which is never a correct answer for a form"; rc=1; validated=1; break ;;
            esac
            case " $decl " in
                *" $code "*) echo "activity $id: refused with declared code $code — sampling the next row" ;;
                *) echo "activity $id: refused with UNDECLARED code $code"; rc=1; validated=1; break ;;
            esac
        done
        if [ "$validated" = "0" ]; then
            # provably not a false red: the date-sweeping forms already failed above by
            # the time this state is reachable.
            echo "activity: every sampled row refused (last: $lastcode), so activity.json was never validated against a payload"; rc=1
        fi
    fi
    # the envelope schema covers BOTH arms, so this one is never skipped
    errs=$(STRIDE_FORMAT=json ./stride summary 2>&1 | jq -r --slurpfile schema schemas/v3/envelope.json -f tools/validate.jq 2>&1 || true)
    if [ -n "$errs" ]; then echo "envelope:"; echo "$errs"; rc=1; else echo "envelope: conforms"; fi
    for f in schemas/v3/*.json; do
        lint=$(jq -r -f tools/schema-lint.jq "$f" 2>&1 || true)
        if [ -n "$lint" ]; then echo "$lint"; rc=1; fi
    done
    exit $rc

# sync integration: one binary as mock server (E2E_MODE=mock) + drivers against it.
# Binds loopback only, needs no credential — runs in CI. SINGLE-SHOT: the 5x retry
# that absorbed bug C's flake died with the bug; a new flake deserves investigation.
# Do NOT read a green run as "sync works": every mock string is short enough to live
# inline in a RocStr, so this suite is structurally blind to heap-string bugs — real
# payloads need a real sync. Depends on `build` or editing source silently tests the
# PREVIOUS ./stride binary.
#
# Every mock binds a free loopback port picked for this run, so runs in two
# checkouts on one machine never share one. A mock's port is pinned for
# debugging by the variable named beside its start_mock line (MOCK_PORT for
# the main one, BAD_STREAM_PORT, WX_PORT and so on).
#
# Every driver run's output is kept together and handed to tools/e2e-checks.sh
# at the end, which fails when a check the drivers declare in tests/e2e.roc
# reported fewer times than the source says it runs, and tools/test-baseline.sh
# then holds the declared count against the base branch.
e2e-sync: build
    #!/usr/bin/env bash
    set -uo pipefail
    # --no-cache: a harness built from a cache that `roc check`/`roc test`
    # warmed can segfault as the mock server starts
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache || exit 1
    # Every mock this run started, the files each keeps keyed by its port, and
    # the mocks' logs go on ANY exit, or an interrupted run leaves its ports
    # bound. EXIT alone, deliberately: adding INT/TERM to a handler that does
    # not itself exit REPLACES terminate-on-signal, so Ctrl-C would run the
    # cleanup and carry on.
    mocks=""
    kept=""
    logs="$(mktemp -d)" || exit 1
    trap 'kill $mocks 2>/dev/null; rm -f $kept; rm -rf "$logs"' EXIT
    checks="$logs/drivers.out"
    # start_mock NAME PIN [VAR=value ...]: starts a mock with the E2E_* flags
    # given and sets NAME to the port it holds. With PIN empty the port is
    # drawn from 20000-31999, below the ephemeral range of macOS, linux and
    # Windows, so no outgoing connection holds it. A port another program
    # holds fails the bind and ends the mock, and another port is drawn. The
    # mock's own `Listening on` line naming the port is what shows this mock,
    # rather than another run's, holds it. A PIN is tried once.
    start_mock() {
        local name=$1 pin=$2 port pid log tries=0 waited
        shift 2
        while :; do
            port=${pin:-$((20000 + RANDOM % 12000))}
            log="$logs/$name.$port"
            rm -f ".e2e-mock-reads.$port" ".e2e-wx-requests.$port"
            env "$@" E2E_MODE=mock MOCK_PORT="$port" ./e2e > "$log" 2>&1 &
            pid=$!
            waited=0
            while [ "$waited" -lt 100 ] && kill -0 "$pid" 2>/dev/null; do
                if grep -qF "Listening on <http://127.0.0.1:$port>" "$log"; then
                    mocks="$mocks $pid"
                    kept="$kept .e2e-mock-reads.$port .e2e-wx-requests.$port"
                    printf -v "$name" '%s' "$port"
                    return 0
                fi
                sleep 0.1
                waited=$((waited + 1))
            done
            kill "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            tries=$((tries + 1))
            if [ -n "$pin" ] || [ "$tries" -ge 20 ]; then
                echo "e2e-sync: the $name mock did not listen on 127.0.0.1:$port:"
                cat "$log"
                exit 1
            fi
        done
    }
    start_mock main "${MOCK_PORT:-}"
    # single shot, no retry — see the recipe header
    E2E_MODE=sync STRIDE_API_BASE="http://127.0.0.1:$main" ./e2e | tee -a "$checks" || exit 1
    # second mock: non-UTF-8 stream bodies for the skip path (a separate instance —
    # the sync scenario's 404-marker fixture must stay as it is)
    start_mock bad_stream "${BAD_STREAM_PORT:-}" E2E_BAD_STREAM=1
    E2E_MODE=skips STRIDE_API_BASE="http://127.0.0.1:$bad_stream" ./e2e | tee -a "$checks" || exit 1
    # budget_reached needs no special mock — just a read budget of 1 against the main one
    E2E_MODE=stops STRIDE_API_BASE="http://127.0.0.1:$main" ./e2e | tee -a "$checks" || exit 1
    # rate_limited needs a mock that 429s forever on one id
    start_mock rate_limit "${RATE_LIMIT_PORT:-}" E2E_RATE_LIMIT=1
    E2E_MODE=stops E2E_EXPECT_RATE_LIMIT=1 STRIDE_API_BASE="http://127.0.0.1:$rate_limit" ./e2e | tee -a "$checks" || exit 1
    # the DAILY cap (#246), against the same mock as the budget arm. It needs no 429 —
    # the stop comes from stride's own count, which is the whole point: the cap is
    # respected by counting rather than by waiting to be refused.
    E2E_MODE=stops E2E_EXPECT_DAILY_CAP=1 STRIDE_API_BASE="http://127.0.0.1:$main" ./e2e | tee -a "$checks" || exit 1
    # a persistent 401, to prove the token-refresh retry is bounded
    start_mock auth401 "${AUTH401_PORT:-}" E2E_STREAM_401=1 E2E_ROTATING_TOKEN=1
    E2E_MODE=stops E2E_EXPECT_401=1 STRIDE_API_BASE="http://127.0.0.1:$auth401" ./e2e | tee -a "$checks" || exit 1
    # a 5xx mid-drain, with rows already committed
    start_mock http500 "${HTTP500_PORT:-}" E2E_HTTP500=1
    E2E_MODE=stops E2E_EXPECT_500=1 STRIDE_API_BASE="http://127.0.0.1:$http500" ./e2e | tee -a "$checks" || exit 1
    # EVERY driver line ends `|| exit 1`: no `-e` here, so a bare line's failure is
    # swallowed unless it happens to be last.
    # a 429 on the LISTING (#235), and a FULL page then a 429 on page two (the
    # partial-progress half)
    start_mock list429 "${LIST429_PORT:-}" E2E_LIST_RATE_LIMIT=1
    start_mock list429p "${LIST429P_PORT:-}" E2E_LIST_RATE_LIMIT=2
    E2E_MODE=stops E2E_EXPECT_LIST_429=1 E2E_LIST_PARTIAL_BASE="http://127.0.0.1:$list429p" STRIDE_API_BASE="http://127.0.0.1:$list429" ./e2e | tee -a "$checks" || exit 1
    # the notes drain (#478): a listing with a strength Workout, whose detail
    # endpoint serves the pasted set breakdown
    start_mock strength "${STRENGTH_PORT:-}" E2E_STRENGTH=1
    E2E_MODE=notes STRIDE_API_BASE="http://127.0.0.1:$strength" ./e2e | tee -a "$checks" || exit 1
    # 64-bit activity ids (#901): one mock serving them as id_str, one listing
    # an activity without id_str, one an id_str past the largest I64
    start_mock ids "${IDS_PORT:-}" E2E_IDS=big
    start_mock ids_missing "${IDS_MISSING_PORT:-}" E2E_IDS=missing
    start_mock ids_overflow "${IDS_OVERFLOW_PORT:-}" E2E_IDS=overflow
    E2E_MODE=ids STRIDE_API_BASE="http://127.0.0.1:$ids" E2E_IDS_MISSING_BASE="http://127.0.0.1:$ids_missing" E2E_IDS_OVERFLOW_BASE="http://127.0.0.1:$ids_overflow" ./e2e | tee -a "$checks" || exit 1
    # a pool swim's laps (#887): a mock serving three swims from a fixture
    # directory, two with laps that mark their rests and one without laps
    start_mock laps "${LAPS_PORT:-}" E2E_FIXTURE_DIR="$PWD/tests/fixtures/pool-swim"
    E2E_MODE=laps STRIDE_API_BASE="http://127.0.0.1:$laps" ./e2e | tee -a "$checks" || exit 1
    # the waiting first sync (ADR 0021), against five mocks that send Strava's
    # read-limit headers (a two-second read window; ninety reads another app
    # already spent; a limit higher and one lower than the documented one; and
    # one 429ing a stream read with the day spent), the main one, which sends
    # none, the strength one, whose descriptions `sync --all` re-reads, and two
    # slow ones, answering every read 1.1 seconds late so a read outlives a test
    # day, one of them refusing every list read. The header mocks' read counts
    # live in files keyed by port, which start_mock clears first so a previous
    # run's reads do not count against this one.
    start_mock pace "${PACE_PORT:-}" E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=2
    start_mock paced "${PACED_PORT:-}" E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_EXTERNAL_READS=90 E2E_EXTERNAL_LIST_DAY=500 E2E_ODD_MAX_HR=1
    start_mock pace_hi "${PACE_HI_PORT:-}" E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_LIMIT_HEADER=300,3000
    start_mock pace_lo "${PACE_LO_PORT:-}" E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_LIMIT_HEADER=100,10
    start_mock slow "${SLOW_PORT:-}" E2E_SLOW_READ_MS=1100
    start_mock day429 "${DAY429_PORT:-}" E2E_RATE_LIMIT=1 E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_LIMIT_HEADER=100,10 E2E_EXTERNAL_READS=2
    start_mock slow_list "${SLOW_LIST_PORT:-}" E2E_LIST_RATE_LIMIT=1 E2E_SLOW_READ_MS=1100
    E2E_MODE=pace STRIDE_API_BASE="http://127.0.0.1:$pace" E2E_HEADER_BASE="http://127.0.0.1:$paced" E2E_PLAIN_BASE="http://127.0.0.1:$main" E2E_STRENGTH_BASE="http://127.0.0.1:$strength" E2E_HIGH_LIMIT_BASE="http://127.0.0.1:$pace_hi" E2E_LOW_LIMIT_BASE="http://127.0.0.1:$pace_lo" E2E_SLOW_BASE="http://127.0.0.1:$slow" E2E_DAY_429_BASE="http://127.0.0.1:$day429" E2E_SLOW_LIST_BASE="http://127.0.0.1:$slow_list" ./e2e | tee -a "$checks" || exit 1
    # the weather driver (ADR 0023): Open-Meteo's forecast and place search, one
    # mock per answer shape, the good one also serving Strava's endpoints so
    # sync and setup run against it, and a loopback port nothing listens on for
    # the unreachable case. Its request log is keyed by port.
    start_mock wx "${WX_PORT:-}"
    start_mock wx400 "${WX400_PORT:-}" E2E_WEATHER=400
    start_mock wx500 "${WX500_PORT:-}" E2E_WEATHER=500
    start_mock wxbad "${WXBAD_PORT:-}" E2E_WEATHER=bad
    start_mock wxslow "${WXSLOW_PORT:-}" E2E_WEATHER=slow
    E2E_MODE=weather STRIDE_WEATHER_BASE="http://127.0.0.1:$wx" E2E_WX_PORT="$wx" E2E_WX_400_BASE="http://127.0.0.1:$wx400" E2E_WX_500_BASE="http://127.0.0.1:$wx500" E2E_WX_BAD_BASE="http://127.0.0.1:$wxbad" E2E_WX_SLOW_BASE="http://127.0.0.1:$wxslow" E2E_WX_DEAD_BASE="http://127.0.0.1:{{wx_dead_port}}" ./e2e | tee -a "$checks" || exit 1
    sh tools/e2e-checks.sh sync "$checks" || exit 1
    sh tools/test-baseline.sh e2e

# build, then COPY the binary to ~/.local/bin/stride. A copy, not a link, so a later
# build in this checkout cannot change the command the shell runs. The old file or
# link is removed first: a copy onto a symlink would write through it.
install: build
    mkdir -p "$HOME/.local/bin"
    rm -f "$HOME/.local/bin/stride"
    cp ./stride "$HOME/.local/bin/stride"

# ── daily driving ────────────────────────────────────────────────────
# these depend on `build` so a fresh clone's `just up` works without a
# separate build step (the ./stride binary is gitignored)

# pull new activities + streams from Strava
sync: build
    ./stride sync

# recompute metrics + daily load, print the report
analyze: build
    ./stride analyze

# weekly planning payload (human tables in a terminal)
plan: build
    ./stride plan

# quick form check
summary: build
    ./stride summary

# sync + analyze + summary in one go
up: sync analyze summary

# ── e2e test suite (native Roc: tests/e2e.roc — sandboxed HOME, no network) ──
# The suite's output goes to tools/e2e-checks.sh, which fails when a check the
# offline driver declares in tests/e2e.roc reported fewer times than the source
# says it runs, and tools/test-baseline.sh then holds the declared count against
# the base branch.
e2e: _roc-pin
    #!/usr/bin/env bash
    set -euo pipefail
    # --no-cache for the reason the e2e-sync recipe gives
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache
    test -x ./stride || {  echo "e2e needs a ./stride binary — run \`just build\` first"; exit 1; }
    out="$(mktemp)"
    trap 'rm -f "$out"' EXIT
    STRIDE_WEATHER_BASE=http://127.0.0.1:{{wx_dead_port}} ./e2e | tee "$out"
    sh tools/e2e-checks.sh offline "$out"
    sh tools/test-baseline.sh e2e

# ── the app (src/viz/main.roc — the roc-ray window, ADR 0015) ─────────────────
# The viz builds on the same compiler as the engine: the `setup-roc` action's
# roc-release default is the one pin, and roc-ray names no compiler of its own.
# viz_pin is that release unpacked under ~/.local/share/roc/<release>/, when it
# is there; ROC_VIZ overrides it, and the PATH roc is the last resort.
viz_pin := `sh -c 'P="$HOME/.local/share/roc/0.1.0/roc"; [ -x "$P" ] && echo "$P" || echo roc'`
roc_viz := env("ROC_VIZ", viz_pin)

# The two arguments are the athlete's directory, the window's read-write grant
# (a home resolved at launch cannot be written into the source the grant lives
# in), and the directory it was launched from, which a capture's status row
# names its file under. Without them the window still opens and says it has no
# database. roc hands everything after the file to the app exactly as written,
# so no `--` separates them: one would arrive as the first argument and be
# taken for the athlete's directory.
# open the app window (ESC quits)
viz: _roc-viz-pin
    {{roc_viz}} src/viz/main.roc "$HOME/.stride" "$PWD"

# The wrapper passes roc's own exit code straight through for `check`, so a
# warning fails it.
# type-check the viz without opening a window
viz-check: _roc-viz-pin
    ROC="{{roc_viz}}" sh tools/roc-viz.sh check src/viz/main.roc

# Run the viz's pure expects (picker filters, ghost rules, axis steps): the
# window itself stays human-judged, but these are ordinary unit tests, and
# `just test` enumerates engine modules by name with no viz module among
# them, so they run only through this wrapper invocation - here and in the
# viz-check CI job. The wrapper holds the run to the expects the source
# declares, and its own header says how.
viz-test: _roc-viz-pin
    ROC="{{roc_viz}}" sh tools/roc-viz.sh test src/viz/main.roc

# Drive the window headless through its own bus against a fake home and read
# back what it wrote (tools/viz-bus.sh); needs ./stride from `just build`.
# the window's bus contract, proven headless
viz-bus: _roc-viz-pin
    #!/usr/bin/env sh
    set -eu
    out="$(mktemp -d)"
    trap 'rm -rf "$out"' EXIT
    ROC="{{roc_viz}}" sh tools/roc-viz.sh build src/viz/main.roc --output="$out/stride-viz" --opt=dev
    sh tools/viz-bus.sh ./stride "$out/stride-viz"

# Drive the coach terminal's view of the real window against the real
# stride-term in a fake home (tools/viz-term.sh); needs ./stride from `just
# build`. Pass a directory to run the window on the display and capture each
# state there; without one it runs headless. Paste reads a file, never the
# system's clipboard.
# the coach terminal, drawn from the real helper
viz-term *shots: _roc-viz-pin term
    #!/usr/bin/env sh
    set -eu
    out="$(mktemp -d)"
    trap 'rm -rf "$out"' EXIT
    ROC="{{roc_viz}}" sh tools/roc-viz.sh build src/viz/main.roc --output="$out/stride-viz" --opt=dev
    sh tools/viz-term.sh ./stride "$out/stride-viz" term/zig-out/bin/stride-term {{shots}}

# Every view of the real window over one fake athlete per data shape
# (tools/fake-athletes.sh builds them through `stride sync` against the e2e
# mock, tools/viz-shapes.sh captures them through the bus), PNGs under
# captures/shapes/<shape>/. The nopower shape is built by the stride 0.29.0
# release, which `gh` downloads for this Mac. The window runs from a bundle
# built into a temporary folder, never ~/Applications, and F reaches it
# through System Events, which needs the terminal to hold the Accessibility
# permission. CI's linux viz-shapes jobs run the same two tools on the package
# under a virtual display. Pass shapes to narrow the run.
# capture every view against every fake athlete (macOS)
viz-shapes *shapes: _roc-viz-pin _zig-pin build
    #!/usr/bin/env sh
    set -eu
    [ "$(uname)" = Darwin ] || { echo "viz-shapes: this recipe builds a macOS bundle; on linux run tools/viz-shapes.sh on a package (see build.yml's viz-shapes)" >&2; exit 2; }
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    # --no-cache for the reason the e2e-sync recipe gives
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache >/dev/null
    arch="$(uname -m)"; [ "$arch" = x86_64 ] || arch=arm64
    gh release download v0.29.0 -R eschizoid/stride -p "stride-cli-macos-$arch" -O "$work/stride-0.29.0"
    chmod +x "$work/stride-0.29.0"
    VIZ_APP_DIR="$work/app" STRIDE_CLI="$PWD/stride" ROC_VIZ="{{roc_viz}}" ZIG="{{zig}}" bash tools/make-viz-app.sh >/dev/null
    sh tools/fake-athletes.sh ./stride ./e2e "$work/homes" --old "$work/stride-0.29.0" {{shapes}}
    rm -rf captures/shapes
    bash tools/viz-shapes.sh "$work/app/Stride.app/Contents/MacOS/launcher" "$work/homes" captures/shapes "" {{shapes}}

# Every view beside the open coach panel, at the default split and the
# narrowest, and with the panel closed, captured from the real window running
# hidden over the beginner fake athlete, whose runs carry routes
# (tools/viz-pane.sh): the divider stays clear, the map's routes sit centred
# inside the map, and the wordmark measures the same open as closed. Needs
# ./stride from `just build`, ffmpeg, and a display server; PNGs under
# captures/pane/.
# the views keep to their pane beside the coach panel
viz-pane: _roc-viz-pin build
    #!/usr/bin/env sh
    set -eu
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    # --no-cache for the reason the e2e-sync recipe gives
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache >/dev/null
    ROC="{{roc_viz}}" sh tools/roc-viz.sh build src/viz/main.roc --output="$work/stride-viz" --opt=dev
    sh tools/fake-athletes.sh ./stride ./e2e "$work/homes" beginner >/dev/null
    rm -rf captures/pane
    sh tools/viz-pane.sh ./stride "$work/stride-viz" "$work/homes/beginner" captures/pane

# ADR 0016: every engine import points down the layer table; viz stays behind the DB
layer-check:
    bash tools/layer-check.sh

# every operating-system difference is in a Platform module or the helper's system files
platform-check:
    sh tools/platform-check.sh

# no module under src/ is longer than the line budget tools/module-size.sh sets
module-size:
    sh tools/module-size.sh

# no workflow chooses its own compiler, and the justfile's viz_pin names the one pin
pin-check:
    sh tools/pin-check.sh

# ── stride-term (term/, the coach panel's terminal helper) ─────────────────────
# A Zig program, not a Roc module: the Zig release and the ghostty commit it
# builds from are pinned in term/build.zig.zon, and term/build.zig refuses any
# other Zig. ZIG names an explicit compiler; the PATH zig is the default.
zig := env("ZIG", "zig")

# Another Zig fails inside ghostty's build files before term/build.zig can
# say why, so the recipes check the release first.
_zig-pin:
    #!/usr/bin/env sh
    want=$(sh tools/zig-release.sh)
    got=$("{{zig}}" version 2>/dev/null || echo none)
    [ "$got" = "$want" ] || { echo "stride-term builds with Zig $want (term/build.zig.zon), and {{zig}} is $got; set ZIG to a Zig $want" >&2; exit 1; }

# build stride-term into term/zig-out/bin
term: _zig-pin
    cd term && {{zig}} build -Doptimize=ReleaseFast

# stride-term's unit tests, then the driver that runs the helper it builds
term-test: _zig-pin
    cd term && {{zig}} build test --summary all

# stride-term's two pins live in term/build.zig.zon alone, and CI installs Zig only through setup-zig
term-pin-check:
    sh tools/term-pin-check.sh

# build the viz window as a macOS app in ~/Applications (Launchpad/Dock/Spotlight)
viz-app: _roc-viz-pin _zig-pin
    ROC_VIZ="{{roc_viz}}" ZIG="{{zig}}" bash tools/make-viz-app.sh
