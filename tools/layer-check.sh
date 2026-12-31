#!/usr/bin/env bash
# layer-check — ADR 0016's enforcement: the engine's layers are a rule about
# imports, checked here, because the compiler cannot yet follow subfolders.
#
# The table IS the config. A module may import its own layer and anything
# below it; core sits at the bottom. Renaming or adding a module without a
# row here fails the run — silence is never a pass.
set -euo pipefail
# Import scanning captures the pipeline status explicitly: grep exit 1 is the
# normal no-imports state, anything above it is a scan that FAILED — and a
# gate that could not read must not be green. The matcher reads LOCAL imports
# only — qualified package imports (pf.Sqlite, rr.App) are platform edges the
# layer table does not govern. Every importable local module is capitalized
# (main.roc is an entrypoint, imported by nothing), so [A-Z] covers them all.

# prints a file's local imports; dies if the scan itself breaks
scan() {
  local st=0 out
  out=$(grep -oE '^import [A-Z][A-Za-z]*' "$1" | sed 's/import //') || st=$?
  if [ "$st" -gt 1 ]; then
    echo "layer-check: scanning $1 failed (exit $st) — refusing to pass blind" >&2
    exit 1
  fi
  printf '%s\n' "$out"
}
cd "$(dirname "$0")/.."

layer_of() {
  case "$1" in
    Metrics|Dates|Pace|Intensity|Scoring|Told|Targets|Fitness|Projection|Curves|Durability|Progress|Intervals|Thresholds|Health|Csv|Streams|Strength|Config|Drain|Schema|Render|RenderSync|RenderActivity|RenderFitness|RenderPlan|RenderDoctor|RenderWeather|RenderExercises|Picks|WorkRest) echo core ;;
    Db|Strava|OpenMeteo|Output|Sql|Platform)               echo io ;;
    Analyze|Plan|Report|ReportHealth|ReportReview|ReportRaces|ReportSeason|ReportSessions|ReportStrength|Setup|ThresholdTest) echo analytics ;;
    main|Command|Import)                                   echo app ;;
    *) echo UNKNOWN ;;
  esac
}
# A layer name unknown to rank_of means the two tables drifted apart — say so
# instead of letting -gt choke on an empty string under set -e.
rank_of() { case "$1" in core) echo 0 ;; io) echo 1 ;; analytics) echo 2 ;; app) echo 3 ;; *) echo "layer-check: rank_of has no row for layer '$1' — layer_of and rank_of drifted apart" >&2; exit 1 ;; esac; }

# ── self-test: the table resolves its own vocabulary and flags a stranger ──
[ "$(layer_of Metrics)" = core ] && [ "$(layer_of Strava)" = io ] \
  && [ "$(layer_of Plan)" = analytics ] && [ "$(layer_of main)" = app ] \
  && [ "$(layer_of Nonesuch)" = UNKNOWN ] \
  || { echo "layer-check: SELF-TEST FAILED — the table no longer resolves its own rows" >&2; exit 1; }

fail=0

# ── the gate scans six homes, one folder each: src/cli/*.roc (the engine),
# src/viz/*.roc (the window), src/core/*.roc (the package BOTH apps import),
# src/net/*.roc (the HTTP package BOTH apps import), src/map/*.roc (the
# window's street-map package) and src/strength/*.roc (the engine's
# strength-notes parser package). A .roc anywhere else under src/ — src/
# itself included — or under term/ means the layout changed under the gate:
# fail loudly rather than let an unscanned file ride along. Only DIRECT
# children of the six folders count; a nested src/cli/sub/X.roc is outside
# the scan and must trip like any other stray. term/ is stride-term, a Zig
# program the window reaches over loopback TCP and never by import (ADR
# 0027), so it has no layer row and holds no Roc.
#
# The packages are scanned for STRAYS but have no layer rows: each sits
# beneath the app that declares it by construction, since a package cannot
# import an app's modules. The direction they must not take — a package
# importing engine or viz code — is not expressible in Roc, so no rule here
# has to enforce it. Between them, core's header declares no dependencies, so
# core cannot import strength or net; strength declares core and may. net
# sits beneath the io layer: its header may declare only http and core, so it
# names no platform and can reach the network only through a send function an
# app hands it, and its modules import only one another (checked below). map
# declares the window's platform alone, for its point type, and is imported
# only by the map view's modules (checked below).
stray=$(find src term -name '*.roc' ! \( -path 'src/cli/*' ! -path 'src/cli/*/*' \) ! \( -path 'src/viz/*' ! -path 'src/viz/*/*' \) ! \( -path 'src/core/*' ! -path 'src/core/*/*' \) ! \( -path 'src/net/*' ! -path 'src/net/*/*' \) ! \( -path 'src/map/*' ! -path 'src/map/*/*' \) ! \( -path 'src/strength/*' ! -path 'src/strength/*/*' \))
if [ -n "$stray" ]; then
  echo "layer-check: .roc files outside the scanned homes:" >&2
  echo "$stray" >&2
  fail=1
fi

# ── engine: src/cli/*.roc, dependency direction only ever points down ──
for f in src/cli/*.roc; do
  m=$(basename "$f" .roc)
  ml=$(layer_of "$m")
  if [ "$ml" = UNKNOWN ]; then
    echo "layer-check: $m has no layer — add it to the table in tools/layer-check.sh (and ADR 0016 if it starts a new layer)" >&2
    fail=1; continue
  fi
  deps=$(scan "$f") || exit 1
  for dep in $deps; do
    dl=$(layer_of "$dep")
    if [ "$dl" = UNKNOWN ]; then
      echo "layer-check: $m imports $dep, which has no layer row" >&2; fail=1; continue
    fi
    if [ "$(rank_of "$dl")" -gt "$(rank_of "$ml")" ]; then
      echo "layer-check: $m ($ml) imports $dep ($dl) — dependencies must point down the layers" >&2
      fail=1
    fi
  done
done

# ── net: a package beneath both apps — no platform, siblings only ──
# The header's dependency record names packages by key; anything but http and
# core (a platform above all) would let the package reach past the send
# function it is handed. Its modules import one another and, qualified,
# http and core, never an app module.
net_deps=$(sed -n 's/^package \[[^]]*\] *{\(.*\)}.*$/\1/p' src/net/package.roc | grep -oE '(^|[,{ ])[a-z][a-z_]*:' | tr -d ' ,{:' | sort | tr '\n' ' ')
case "$net_deps" in
  "http " | "core http ") ;;
  *) echo "layer-check: src/net/package.roc declares '$net_deps' — the net package may depend on http and core only" >&2; fail=1 ;;
esac
net_members=$(ls src/net/*.roc | xargs -n1 basename | sed 's/\.roc$//')
for f in src/net/*.roc; do
  m=$(basename "$f" .roc)
  deps=$(scan "$f") || exit 1
  for dep in $deps; do
    echo "$net_members" | grep -qx "$dep" || {
      echo "layer-check: net/$m imports $dep, which is not a net module" >&2
      fail=1
    }
  done
  q=$( (grep -oE '^import [a-z][a-z_]*\.' "$f" || true) | sed -E 's/^import ([a-z_]+)\./\1/' | sort -u | grep -vxE 'http|core' || true)
  if [ -n "$q" ]; then
    echo "layer-check: net/$m imports from '$q' — the net package reaches only http and core" >&2
    fail=1
  fi
done

# ── map: the street map's decoding and geometry, beneath the map view ──
# The package's header declares the window's platform and nothing else: Geo's
# point is roc-ray's Math.Vec2, the type every window module draws with, so
# the package names the same roc-ray release main.roc does, and a bump of one
# without the other fails here. Its modules import one another and, qualified,
# rr only. On the window's side, map.* is imported by the map view (Map, its
# street names MapNames, its playback and heat Motion, its input and update
# UpdateMap, and its state StateMap), by the map's queries and tile cache
# (DbMap, DbTiles), and by the modules that hold every view's share: main's
# wiring, Ui's model and the gate's expects (Gate and the Gate<View> modules
# beside it). Any other window module importing it fails.
rr_of() { grep -oE 'rr: platform "[^"]*"' "$1" || true; }
map_deps=$(sed -n 's/^package \[[^]]*\] *{\(.*\)}.*$/\1/p' src/map/package.roc | grep -oE '(^|[,{ ])[a-z][a-z_]*:' | tr -d ' ,{:' | sort | tr '\n' ' ')
[ "$map_deps" = "rr " ] || {
  echo "layer-check: src/map/package.roc declares '$map_deps' — the map package may depend on the window's platform (rr) only" >&2
  fail=1
}
map_rr=$(rr_of src/map/package.roc)
if [ -z "$map_rr" ] || [ "$map_rr" != "$(rr_of src/viz/main.roc)" ]; then
  echo "layer-check: src/map/package.roc names '$map_rr', src/viz/main.roc '$(rr_of src/viz/main.roc)' — the map package must name the window's roc-ray release" >&2
  fail=1
fi
map_members=$(ls src/map/*.roc | xargs -n1 basename | sed 's/\.roc$//' | grep -vx package)
for f in src/map/*.roc; do
  m=$(basename "$f" .roc)
  [ "$m" = package ] && continue
  deps=$(scan "$f") || exit 1
  for dep in $deps; do
    echo "$map_members" | grep -qx "$dep" || {
      echo "layer-check: map/$m imports $dep, which is not a map module" >&2
      fail=1
    }
  done
  q=$( (grep -oE '^import [a-z][a-z_]*\.' "$f" || true) | sed -E 's/^import ([a-z_]+)\./\1/' | sort -u | grep -vx rr || true)
  if [ -n "$q" ]; then
    echo "layer-check: map/$m imports from '$q' — the map package reaches only rr" >&2
    fail=1
  fi
done
for f in src/viz/*.roc; do
  m=$(basename "$f" .roc)
  grep -qE '^import map\.' "$f" || continue
  case "$m" in
    Map|MapNames|MapPicker|MapPlaces|Motion|UpdateMap|StateMap|DbMap|DbTiles|main|Ui|Gate|Gate[A-Z]*) ;;
    *) echo "layer-check: viz/$m imports the map package — only the map view (Map, MapNames, MapPicker, MapPlaces, Motion, UpdateMap, StateMap), its queries and tile cache (DbMap, DbTiles), and main, Ui and the gate (Gate, Gate<View>) may" >&2; fail=1 ;;
  esac
done

# ── viz: its own app, its own world — modules import only their siblings ──
viz_members=$(ls src/viz/*.roc | xargs -n1 basename | sed 's/\.roc$//')
for f in src/viz/*.roc; do
  m=$(basename "$f" .roc)
  deps=$(scan "$f") || exit 1
  for dep in $deps; do
    echo "$viz_members" | grep -qx "$dep" || {
      echo "layer-check: viz/$m imports $dep, which is not a viz module — the viz app reaches the engine through the database, never through imports (ADR 0015)" >&2
      fail=1
    }
  done
done

# ── viz: the coach terminal is reached only through the panel ──
# The coach terminal's modules (Term, TermGrid, TermKeys, TermView, Agent,
# UpdateCoach) are the window's side of the protocol whose one source is
# term/src/protocol.zig, plus the panel that draws and drives it and the
# frame's input and update for both. Outside them, only main (the wiring),
# StateCoach (the panel's state, which holds the session) and the gate (Gate
# and its Gate<View> modules, the expects) import them. Pane, the split
# between the views and the coach, is the panel's door for the rest of the
# window: beside those, Ui (the model, which holds the split), Chrome (the
# header and hint line), DbState and Load (the stored split, and the busy
# wait every connection opens with), and Map and UpdateMap (which keep the
# routes off the panel and fit them again when it moves) import it, and no
# other module does. Each named module must exist, so a rename cannot leave
# the rule excusing nothing.
coach_inner="Term TermGrid TermKeys TermView Agent UpdateCoach"
coach_all="$coach_inner Pane"
for c in $coach_all main StateCoach Gate Ui Chrome DbState Load Map UpdateMap; do
  [ -f "src/viz/$c.roc" ] || { echo "layer-check: the coach rule names $c, which is not a viz module — update the rule in tools/layer-check.sh" >&2; fail=1; }
done
for f in src/viz/*.roc; do
  m=$(basename "$f" .roc)
  case " $coach_all main StateCoach Gate " in *" $m "*) continue ;; esac
  case "$m" in Gate[A-Z]*) continue ;; esac
  deps=$(scan "$f") || exit 1
  for dep in $deps; do
    case " $coach_inner " in
      *" $dep "*) echo "layer-check: viz/$m imports $dep — only the coach's own modules, main, StateCoach and the gate (Gate, Gate<View>) may; a view reaches the coach through Pane" >&2; fail=1 ;;
    esac
    if [ "$dep" = Pane ]; then
      case "$m" in
        Ui|Chrome|DbState|Load|Map|UpdateMap) ;;
        *) echo "layer-check: viz/$m imports Pane — only the coach's own modules, main, StateCoach, the gate (Gate, Gate<View>), Ui, Chrome, DbState, Load, Map and UpdateMap may" >&2; fail=1 ;;
      esac
    fi
  done
done

# ── the window's source guards read every module ──
# Gate.roc's words gate and marks guard read the window's sources listed in
# Gate.sources, each imported as text and named in an entry. Every module
# of src/viz but the gate's own (Gate and the Gate<View> modules, whose
# literals are fixtures), imported by its bare file name, and every module
# of src/map, imported from ../map/, must be both, and nothing else may be,
# so a new module cannot slip past either guard and a removed one leaves no
# stale entry.
gate=src/viz/Gate.roc
want=$( { printf '%s\n' $viz_members | grep -vE '^Gate([A-Z][A-Za-z]*)?$'; printf '../map/%s\n' $map_members; } | sort)
imported=$( (grep -oE '^import "(\.\./map/)?[A-Za-z]+\.roc" as [a-z_]+ : Str' "$gate" || true) | sed -E 's/^import "([./A-Za-z]+)\.roc".*/\1/' | sort)
listed=$( (grep -oE '\{ name: "[A-Za-z]+", src: [a-z_]+ \}' "$gate" || true) | sed -E 's/^\{ name: "([A-Za-z]+)".*/\1/' | sort)
want_names=$(printf '%s\n' "$want" | sed 's|^\.\./map/||' | sort)
if [ "$want" != "$imported" ] || [ "$want_names" != "$listed" ]; then
  echo "layer-check: Gate.sources does not match src/viz and src/map — every module but the gate's own (Gate, Gate<View>) must be imported as text and listed, and nothing else:" >&2
  echo "  missing an import: $(comm -23 <(echo "$want") <(echo "$imported") | tr '\n' ' ')" >&2
  echo "  imported, no module: $(comm -13 <(echo "$want") <(echo "$imported") | tr '\n' ' ')" >&2
  echo "  missing an entry: $(comm -23 <(echo "$want_names") <(echo "$listed") | tr '\n' ' ')" >&2
  echo "  listed, no module: $(comm -13 <(echo "$want_names") <(echo "$listed") | tr '\n' ' ')" >&2
  fail=1
fi

# ── the window builds without its gates ──
# roc evaluates the constants of every module a build reaches, and the gates'
# are every page of every fixture athlete, size and face, which take
# gigabytes. Only the gates' own modules and Shapes, which holds fixtures too,
# import them; their root for the test runner is GateAll (tools/roc-viz.sh).
for f in src/viz/*.roc; do
  m=$(basename "$f" .roc)
  case "$m" in Gate|Gate[A-Z]*|Shapes) continue ;; esac
  found=$(grep -E '^import (Gate([A-Z][A-Za-z]*)?|Shapes)( |$)' "$f" | sed 's/^import //' | tr '\n' ' ' || true)
  if [ -n "$found" ]; then
    echo "layer-check: viz/${m} imports ${found% }, and only the gates' own modules may, so the window builds without the fixtures; put the expect that reads them in a Gate<View> module" >&2
    fail=1
  fi
done

[ "$fail" = 0 ] && echo "layer-check: every import points down; viz stays behind the database; net names no platform; map stays beneath the map view; the coach is reached through the panel; Gate reads every window module"
exit "$fail"
