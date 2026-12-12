# stride — common actions. `just` alone runs the full test suite.

# overridable: ROC=/path/to/roc STRIDE_LINKER="--linker=legacy" just test
# The exact compiler version is pinned as the `setup-roc` action's roc-release default, which
# is what CI installs and what a contributor should match. This resolves whatever `roc` is
# on PATH rather than pinning a path, so set ROC= if you keep several versions around.
roc := env("ROC", "roc")
linker := env("STRIDE_LINKER", "")
# port the e2e-sync mock binds and the driver targets; overridable when 8799 is occupied
mock_port := env("MOCK_PORT", "8799")
# second mock instance, serving undecodable stream bodies (sync's undecodable-stream skip path)
bad_stream_port := env("BAD_STREAM_PORT", "8798")
# third instance, 429ing forever on one id (sync's rate_limited stop reason)
rate_limit_port := env("RATE_LIMIT_PORT", "8797")
# fifth instance, 500ing on one id (the 5xx boundary arm, salvaged from #225)
http500_port := env("HTTP500_PORT", "8795")
# sixth instance, 429ing on the LISTING (the list-429 stop, #235)
list429_port := env("LIST429_PORT", "8794")
# seventh instance, serving a FULL page then 429ing page two (the partial-progress half)
list429p_port := env("LIST429P_PORT", "8793")
# fourth instance, 401ing forever on one id (the token-refresh retry bound, #232)
auth401_port := env("AUTH401_PORT", "8796")
# eighth instance, listing a strength Workout + serving its description (the notes drain, #478)
strength_port := env("STRENGTH_PORT", "8792")
# the pace driver's two header-sending mocks: a two-second read window, and ninety
# reads another app already spent
pace_port := env("PACE_PORT", "8791")
paced_port := env("PACED_PORT", "8790")
# ...and two reporting a limit other than the documented one: higher, and lower
pace_hi_port := env("PACE_HI_PORT", "8786")
pace_lo_port := env("PACE_LO_PORT", "8785")
# ...and one answering every read 1.1 seconds late, so a read outlives a test day
slow_port := env("SLOW_PORT", "8784")
# ...one 429ing a stream read whose header reports the day spent, and one 429ing every
# list read late
day429_port := env("DAY429_PORT", "8783")
slow_list_port := env("SLOW_LIST_PORT", "8782")
# the weather mocks (ADR 0023): Open-Meteo's forecast and place search, a good
# answer and one instance per failure shape, plus a loopback port nothing
# listens on, which the offline suite points STRIDE_WEATHER_BASE at so a fetch
# that should not happen fails rather than reaching the internet
wx_port := env("WX_PORT", "8781")
wx400_port := env("WX400_PORT", "8780")
wx500_port := env("WX500_PORT", "8779")
wxbad_port := env("WXBAD_PORT", "8778")
wxslow_port := env("WXSLOW_PORT", "8777")
wx_dead_port := env("WX_DEAD_PORT", "9")
# the ids driver's mocks: 64-bit ids served as id_str, a listed activity
# without id_str, and an id_str past the largest I64
ids_port := env("IDS_PORT", "8776")
ids_missing_port := env("IDS_MISSING_PORT", "8775")
ids_overflow_port := env("IDS_OVERFLOW_PORT", "8774")
# the laps driver's mock: three pool swims served from tests/fixtures/pool-swim
laps_port := env("LAPS_PORT", "8773")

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

# full suite: pure expects -> fresh build (must succeed!) -> effectful e2e
test: _roc-pin
    # core first: both binaries depend on it, and its modules are
    # self-contained so they need no app context
    {{roc}} test src/core/Fit.roc
    {{roc}} test src/core/Fmt.roc
    {{roc}} test src/core/Sports.roc
    {{roc}} test src/core/Units.roc
    {{roc}} test src/core/Series.roc
    {{roc}} test src/core/Bus.roc
    {{roc}} test src/core/Route.roc
    {{roc}} test src/core/Laps.roc
    {{roc}} test src/core/RepMax.roc
    {{roc}} test src/core/Load.roc
    {{roc}} test src/core/Words.roc
    {{roc}} test src/core/Weather.roc
    {{roc}} test src/core/Zone.roc
    {{roc}} test src/core/ZoneSource.roc
    # net next: the HTTP package both binaries import. Its pure modules run
    # bare; Client imports http, so its expects run with OpenMeteo, which
    # imports it, below
    {{roc}} test src/net/Seam.roc
    {{roc}} test src/net/Status.roc
    {{roc}} test src/net/Headers.roc
    {{roc}} test src/net/Body.roc
    # every engine module takes --main: core is imported TRANSITIVELY (Command
    # reaches it through Metrics), and a bare module run carries no package
    # map, so every expect below the import fails to resolve
    {{roc}} test --main=src/cli/main.roc src/cli/Metrics.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Render.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Health.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Drain.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Csv.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Command.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Config.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Streams.roc
    {{roc}} test --main=src/cli/main.roc src/cli/WorkRest.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Sql.roc
    {{roc}} test --main=src/cli/main.roc src/cli/OpenMeteo.roc
    {{roc}} test --main=src/cli/main.roc src/cli/Strava.roc
    {{roc}} test --main=src/cli/main.roc src/cli/ReportStrength.roc
    # Strength carries the src/strength package's expects too: a package
    # module that imports core resolves only through an app declaring both,
    # so a bare run of src/strength/Peloton.roc cannot find Units, and
    # --main reads its sibling import as an app path
    {{roc}} test --main=src/cli/main.roc src/cli/Strength.roc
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

# every repo path and ADR number named in AGENTS.md, SKILL.md and docs/*.md exists.
# Reads the tree only: no binary, no database, no network.
doc-links:
    sh tools/doc-links.sh

# SKILL.md's payload literals against schemas/v3. Deliberately NOT dependent on `build`:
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
e2e-sync: build e2e-harness e2e-sync-run

# The drivers of `just e2e-sync` against the ./stride and ./e2e already in the
# checkout, building neither; CI runs it on cli-build-linux's binaries.
# the mock-backed suite, on binaries already built
e2e-sync-run:
    #!/usr/bin/env bash
    set -uo pipefail
    { test -x ./stride && test -x ./e2e; } || { echo "e2e-sync-run needs ./stride and ./e2e; \`just e2e-sync\` builds both"; exit 1; }
    E2E_MODE=mock MOCK_PORT={{mock_port}} ./e2e &
    MOCK=$!
    # kill the mock on ANY exit, or an interrupted run leaves the port bound. EXIT
    # alone, deliberately: adding INT/TERM to a handler that does not itself exit
    # REPLACES terminate-on-signal, so Ctrl-C would run the cleanup and carry on.
    trap 'kill $MOCK 2>/dev/null' EXIT
    # single shot, no retry — see the recipe header
    E2E_MODE=sync STRIDE_API_BASE=http://127.0.0.1:{{mock_port}} ./e2e || exit 1
    # second mock: non-UTF-8 stream bodies for the skip path (a separate instance —
    # the sync scenario's 404-marker fixture must stay as it is)
    E2E_MODE=mock E2E_BAD_STREAM=1 MOCK_PORT={{bad_stream_port}} ./e2e &
    BADMOCK=$!
    trap 'kill $MOCK $BADMOCK 2>/dev/null' EXIT
    E2E_MODE=skips STRIDE_API_BASE=http://127.0.0.1:{{bad_stream_port}} ./e2e || exit 1
    # budget_reached needs no special mock — just a read budget of 1 against the main one
    E2E_MODE=stops STRIDE_API_BASE=http://127.0.0.1:{{mock_port}} ./e2e || exit 1
    # rate_limited needs a mock that 429s forever on one id
    E2E_MODE=mock E2E_RATE_LIMIT=1 MOCK_PORT={{rate_limit_port}} ./e2e &
    RLMOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK 2>/dev/null' EXIT
    E2E_MODE=stops E2E_EXPECT_RATE_LIMIT=1 STRIDE_API_BASE=http://127.0.0.1:{{rate_limit_port}} ./e2e || exit 1
    # the DAILY cap (#246), against the same mock as the budget arm. It needs no 429 —
    # the stop comes from stride's own count, which is the whole point: the cap is
    # respected by counting rather than by waiting to be refused.
    E2E_MODE=stops E2E_EXPECT_DAILY_CAP=1 STRIDE_API_BASE=http://127.0.0.1:{{mock_port}} ./e2e || exit 1
    # a persistent 401, to prove the token-refresh retry is bounded
    E2E_MODE=mock E2E_STREAM_401=1 E2E_ROTATING_TOKEN=1 MOCK_PORT={{auth401_port}} ./e2e &
    A401MOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK 2>/dev/null' EXIT
    E2E_MODE=stops E2E_EXPECT_401=1 STRIDE_API_BASE=http://127.0.0.1:{{auth401_port}} ./e2e || exit 1
    # a 5xx mid-drain, with rows already committed
    E2E_MODE=mock E2E_HTTP500=1 MOCK_PORT={{http500_port}} ./e2e &
    P5MOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK 2>/dev/null' EXIT
    E2E_MODE=stops E2E_EXPECT_500=1 STRIDE_API_BASE=http://127.0.0.1:{{http500_port}} ./e2e || exit 1
    # EVERY driver line ends `|| exit 1`: no `-e` here, so a bare line's failure is
    # swallowed unless it happens to be last — appending a block once silently disarmed
    # the driver above it.
    # a 429 on the LISTING (#235)
    E2E_MODE=mock E2E_LIST_RATE_LIMIT=1 MOCK_PORT={{list429_port}} ./e2e &
    L429MOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK 2>/dev/null' EXIT
    E2E_MODE=mock E2E_LIST_RATE_LIMIT=2 MOCK_PORT={{list429p_port}} ./e2e &
    L429P=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK $L429P 2>/dev/null' EXIT
    E2E_MODE=stops E2E_EXPECT_LIST_429=1 E2E_LIST_PARTIAL_BASE=http://127.0.0.1:{{list429p_port}} STRIDE_API_BASE=http://127.0.0.1:{{list429_port}} ./e2e || exit 1
    # the notes drain (#478): a listing with a strength Workout, whose detail
    # endpoint serves the pasted set breakdown
    E2E_MODE=mock E2E_STRENGTH=1 MOCK_PORT={{strength_port}} ./e2e &
    STRMOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK $L429P $STRMOCK 2>/dev/null' EXIT
    E2E_MODE=notes STRIDE_API_BASE=http://127.0.0.1:{{strength_port}} ./e2e || exit 1
    # 64-bit activity ids (#901): one mock serving them as id_str, one listing
    # an activity without id_str, one an id_str past the largest I64
    E2E_MODE=mock E2E_IDS=big MOCK_PORT={{ids_port}} ./e2e &
    IDSMOCK=$!
    E2E_MODE=mock E2E_IDS=missing MOCK_PORT={{ids_missing_port}} ./e2e &
    IDSMISS=$!
    E2E_MODE=mock E2E_IDS=overflow MOCK_PORT={{ids_overflow_port}} ./e2e &
    IDSOVER=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK $L429P $STRMOCK $IDSMOCK $IDSMISS $IDSOVER 2>/dev/null' EXIT
    E2E_MODE=ids STRIDE_API_BASE=http://127.0.0.1:{{ids_port}} E2E_IDS_MISSING_BASE=http://127.0.0.1:{{ids_missing_port}} E2E_IDS_OVERFLOW_BASE=http://127.0.0.1:{{ids_overflow_port}} ./e2e || exit 1
    # a pool swim's laps (#887): a mock serving three swims from a fixture
    # directory, two with laps that mark their rests and one without laps
    E2E_MODE=mock E2E_FIXTURE_DIR="$PWD/tests/fixtures/pool-swim" MOCK_PORT={{laps_port}} ./e2e &
    LAPSMOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK $L429P $STRMOCK $IDSMOCK $IDSMISS $IDSOVER $LAPSMOCK 2>/dev/null' EXIT
    E2E_MODE=laps STRIDE_API_BASE=http://127.0.0.1:{{laps_port}} ./e2e || exit 1
    # the waiting first sync (ADR 0021), against five mocks that send Strava's
    # read-limit headers (three of them reporting limits other than the documented
    # one, one of those 429ing a stream read with the day spent), the main one,
    # which sends none, the strength one, whose descriptions `sync --all`
    # re-reads, and two slow ones, answering every read late, one of them
    # refusing every list read. The header mocks' read counts live in files keyed
    # by port, cleared first so a previous run's reads do not count against this
    # one.
    rm -f .e2e-mock-reads.{{pace_port}} .e2e-mock-reads.{{paced_port}} .e2e-mock-reads.{{pace_hi_port}} .e2e-mock-reads.{{pace_lo_port}} .e2e-mock-reads.{{day429_port}}
    E2E_MODE=mock E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=2 MOCK_PORT={{pace_port}} ./e2e &
    PACEMOCK=$!
    E2E_MODE=mock E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_EXTERNAL_READS=90 E2E_EXTERNAL_LIST_DAY=500 E2E_ODD_MAX_HR=1 MOCK_PORT={{paced_port}} ./e2e &
    PACEDMOCK=$!
    E2E_MODE=mock E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_LIMIT_HEADER=300,3000 MOCK_PORT={{pace_hi_port}} ./e2e &
    PACEHIMOCK=$!
    E2E_MODE=mock E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_LIMIT_HEADER=100,10 MOCK_PORT={{pace_lo_port}} ./e2e &
    PACELOMOCK=$!
    E2E_MODE=mock E2E_SLOW_READ_MS=1100 MOCK_PORT={{slow_port}} ./e2e &
    SLOWMOCK=$!
    E2E_MODE=mock E2E_RATE_LIMIT=1 E2E_RATE_HEADERS=1 E2E_WINDOW_SECONDS=86400 E2E_LIMIT_HEADER=100,10 E2E_EXTERNAL_READS=2 MOCK_PORT={{day429_port}} ./e2e &
    DAY429MOCK=$!
    E2E_MODE=mock E2E_LIST_RATE_LIMIT=1 E2E_SLOW_READ_MS=1100 MOCK_PORT={{slow_list_port}} ./e2e &
    SLOWLISTMOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK $L429P $STRMOCK $IDSMOCK $IDSMISS $IDSOVER $LAPSMOCK $PACEMOCK $PACEDMOCK $PACEHIMOCK $PACELOMOCK $SLOWMOCK $DAY429MOCK $SLOWLISTMOCK 2>/dev/null; rm -f .e2e-mock-reads.{{pace_port}} .e2e-mock-reads.{{paced_port}} .e2e-mock-reads.{{pace_hi_port}} .e2e-mock-reads.{{pace_lo_port}} .e2e-mock-reads.{{day429_port}}' EXIT
    E2E_MODE=pace STRIDE_API_BASE=http://127.0.0.1:{{pace_port}} E2E_HEADER_BASE=http://127.0.0.1:{{paced_port}} E2E_PLAIN_BASE=http://127.0.0.1:{{mock_port}} E2E_STRENGTH_BASE=http://127.0.0.1:{{strength_port}} E2E_HIGH_LIMIT_BASE=http://127.0.0.1:{{pace_hi_port}} E2E_LOW_LIMIT_BASE=http://127.0.0.1:{{pace_lo_port}} E2E_SLOW_BASE=http://127.0.0.1:{{slow_port}} E2E_DAY_429_BASE=http://127.0.0.1:{{day429_port}} E2E_SLOW_LIST_BASE=http://127.0.0.1:{{slow_list_port}} ./e2e || exit 1
    # the weather driver (ADR 0023): one mock per Open-Meteo answer shape, the
    # good one also serving Strava's endpoints so sync and setup run against it,
    # and a loopback port nothing listens on for the unreachable case. Its
    # request log is keyed by port and cleared first.
    rm -f .e2e-wx-requests.{{wx_port}}
    E2E_MODE=mock MOCK_PORT={{wx_port}} ./e2e &
    WXMOCK=$!
    E2E_MODE=mock E2E_WEATHER=400 MOCK_PORT={{wx400_port}} ./e2e &
    WX400MOCK=$!
    E2E_MODE=mock E2E_WEATHER=500 MOCK_PORT={{wx500_port}} ./e2e &
    WX500MOCK=$!
    E2E_MODE=mock E2E_WEATHER=bad MOCK_PORT={{wxbad_port}} ./e2e &
    WXBADMOCK=$!
    E2E_MODE=mock E2E_WEATHER=slow MOCK_PORT={{wxslow_port}} ./e2e &
    WXSLOWMOCK=$!
    trap 'kill $MOCK $BADMOCK $RLMOCK $A401MOCK $P5MOCK $L429MOCK $L429P $STRMOCK $IDSMOCK $IDSMISS $IDSOVER $LAPSMOCK $PACEMOCK $PACEDMOCK $PACEHIMOCK $PACELOMOCK $SLOWMOCK $DAY429MOCK $SLOWLISTMOCK $WXMOCK $WX400MOCK $WX500MOCK $WXBADMOCK $WXSLOWMOCK 2>/dev/null; rm -f .e2e-mock-reads.{{pace_port}} .e2e-mock-reads.{{paced_port}} .e2e-mock-reads.{{pace_hi_port}} .e2e-mock-reads.{{pace_lo_port}} .e2e-mock-reads.{{day429_port}} .e2e-wx-requests.{{wx_port}} .e2e-wx-requests.{{wx400_port}} .e2e-wx-requests.{{wx500_port}} .e2e-wx-requests.{{wxbad_port}} .e2e-wx-requests.{{wxslow_port}}' EXIT
    E2E_MODE=weather STRIDE_WEATHER_BASE=http://127.0.0.1:{{wx_port}} E2E_WX_PORT={{wx_port}} E2E_WX_400_BASE=http://127.0.0.1:{{wx400_port}} E2E_WX_500_BASE=http://127.0.0.1:{{wx500_port}} E2E_WX_BAD_BASE=http://127.0.0.1:{{wxbad_port}} E2E_WX_SLOW_BASE=http://127.0.0.1:{{wxslow_port}} E2E_WX_DEAD_BASE=http://127.0.0.1:{{wx_dead_port}} ./e2e || exit 1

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
e2e: e2e-harness e2e-run

# The offline suite against the ./stride and ./e2e already in the checkout,
# building neither; CI runs it on cli-build-linux's binaries.
# the offline suite, on binaries already built
e2e-run:
    test -x ./stride || {  echo "e2e needs a ./stride binary — run \`just build\` first"; exit 1; }
    test -x ./e2e || {  echo "e2e-run needs a ./e2e harness — run \`just e2e-harness\` first"; exit 1; }
    STRIDE_WEATHER_BASE=http://127.0.0.1:{{wx_dead_port}} ./e2e

# --no-cache: a harness built from a cache that `roc check` or `roc test`
# warmed can segfault as the mock server starts.
# build the e2e harness, ./e2e
e2e-harness: _roc-pin
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache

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

# The wrapper is the one place the assertion-count pins live; otherwise `check`
# passes roc's own exit code straight through, so a warning fails it.
# type-check the viz without opening a window
viz-check: _roc-viz-pin
    ROC="{{roc_viz}}" sh tools/roc-viz.sh check src/viz/main.roc

# Run the viz's pure expects (picker filters, ghost rules, axis steps): the
# window itself stays human-judged, but these are ordinary unit tests, and
# `just test` enumerates engine modules by name with no viz module among
# them, so they run only through this wrapper invocation - here and in the
# viz-check CI job. The wrapper carries the count pins both invocations
# share, and its own comment holds the rationale.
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
    # --no-cache for the reason the e2e-harness recipe gives
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache >/dev/null
    arch="$(uname -m)"; [ "$arch" = x86_64 ] || arch=arm64
    gh release download v0.29.0 -R eschizoid/stride -p "stride-cli-macos-$arch" -O "$work/stride-0.29.0"
    chmod +x "$work/stride-0.29.0"
    VIZ_APP_DIR="$work/app" STRIDE_CLI="$PWD/stride" ROC_VIZ="{{roc_viz}}" ZIG="{{zig}}" bash tools/make-viz-app.sh >/dev/null
    sh tools/fake-athletes.sh ./stride ./e2e "$work/homes" --old "$work/stride-0.29.0" {{shapes}}
    rm -rf captures/shapes
    bash tools/viz-shapes.sh "$work/app/Stride.app/Contents/MacOS/launcher" "$work/homes" captures/shapes "" {{shapes}}

# Every view beside the open coach panel, at the default split and the
# narrowest, captured from the real window running hidden over the beginner
# fake athlete, whose runs carry routes (tools/viz-pane.sh): the divider
# stays clear and the map's routes sit centred inside the map. Needs ./stride
# from `just build`, ffmpeg, and a display server; PNGs under captures/pane/.
# the views keep to their pane beside the coach panel
viz-pane: _roc-viz-pin build
    #!/usr/bin/env sh
    set -eu
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    # --no-cache for the reason the e2e-harness recipe gives
    {{roc}} build tests/e2e.roc --output=e2e --opt=dev --no-cache >/dev/null
    ROC="{{roc_viz}}" sh tools/roc-viz.sh build src/viz/main.roc --output="$work/stride-viz" --opt=dev
    sh tools/fake-athletes.sh ./stride ./e2e "$work/homes" beginner >/dev/null
    rm -rf captures/pane
    sh tools/viz-pane.sh ./stride "$work/stride-viz" "$work/homes/beginner" captures/pane

# ADR 0016: every engine import points down the layer table; viz stays behind the DB
layer-check:
    bash tools/layer-check.sh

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
