#!/usr/bin/env sh
# engine-tests: runs every engine module's expects, then holds the runs to the
# expects the source declares.
#
# Usage: sh tools/engine-tests.sh   (ROC names the compiler; `roc` by default)
#
# Each line below is one `roc test --verbose` run; a module that imports a
# package resolves only through an app, so it runs with --main, which runs every
# expect the app reaches from it. The runs' PASS lines together go to
# tools/expects-ran.sh engine, which fails when an expect declared anywhere
# under src/cli, src/core, src/net or src/strength passed in none of them: a
# module whose expects no line below reaches fails, whichever line used to
# reach it. tools/test-baseline.sh engine then holds the declared counts against
# the base branch. `just test` and CI's check-and-test job both run this script,
# so the list is in one place. A new module with expects joins it here.
#
# What it cannot see: an expect that runs in some line but not in the one meant
# for it; whichever line reaches it, it ran.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/ran"
t() {
  "${ROC:-roc}" test --verbose "$@" > "$tmp/one" 2>&1 || { cat "$tmp/one"; exit 1; }
  grep -v '^PASS: ' "$tmp/one" || true
  cat "$tmp/one" >> "$tmp/ran"
}
# core first: both binaries depend on it, and its modules are
# self-contained so they need no app context
t src/core/Fit.roc
t src/core/Fmt.roc
t src/core/Sports.roc
t src/core/Units.roc
t src/core/Series.roc
t src/core/Bus.roc
t src/core/ConfigKeys.roc
t src/core/Route.roc
t src/core/Laps.roc
t src/core/RepMax.roc
t src/core/StrengthTrend.roc
t src/core/Load.roc
t src/core/Words.roc
t src/core/Weather.roc
t src/core/Platform.roc
t src/core/ZoneSource.roc
t src/core/WPrime.roc
t src/core/Cadence.roc
t src/core/WorkShare.roc
t src/core/Races.roc
t src/core/DemoNames.roc
t src/core/ExerciseWords.roc
t src/core/Say.roc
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
t --main=src/cli/main.roc src/cli/Told.roc
t --main=src/cli/main.roc src/cli/Render.roc
t --main=src/cli/main.roc src/cli/RenderSync.roc
t --main=src/cli/main.roc src/cli/RenderActivity.roc
t --main=src/cli/main.roc src/cli/RenderFitness.roc
t --main=src/cli/main.roc src/cli/RenderPlan.roc
t --main=src/cli/main.roc src/cli/RenderDoctor.roc
t --main=src/cli/main.roc src/cli/RenderWeather.roc
t --main=src/cli/main.roc src/cli/RenderExercises.roc
t --main=src/cli/main.roc src/cli/Picks.roc
t --main=src/cli/main.roc src/cli/Health.roc
t --main=src/cli/main.roc src/cli/Drain.roc
t --main=src/cli/main.roc src/cli/Csv.roc
t --main=src/cli/main.roc src/cli/Command.roc
t --main=src/cli/main.roc src/cli/Config.roc
t --main=src/cli/main.roc src/cli/Platform.roc
t --main=src/cli/main.roc src/cli/Output.roc
t --main=src/cli/main.roc src/cli/Streams.roc
t --main=src/cli/main.roc src/cli/WorkRest.roc
t --main=src/cli/main.roc src/cli/Sql.roc
t --main=src/cli/main.roc src/cli/OpenMeteo.roc
t --main=src/cli/main.roc src/cli/Strava.roc
t --main=src/cli/main.roc src/cli/ReportStrength.roc
t --main=src/cli/main.roc src/cli/ReportRaces.roc
# Strength carries the src/strength package's expects too: a package
# module that imports core resolves only through an app declaring both,
# so a bare run of src/strength/Peloton.roc cannot find Units, and
# --main reads its sibling import as an app path
t --main=src/cli/main.roc src/cli/Strength.roc
sh tools/expects-ran.sh engine "$tmp/ran"
sh tools/test-baseline.sh engine
