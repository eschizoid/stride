#!/usr/bin/env sh
# Captures every view of the real window beside the open coach panel and
# with it closed, and checks that the views keep to the views' pane and keep
# their text size. The window runs hidden (roc-ray's --host-hidden, which
# still draws and so needs a display server, and takes no focus) and still
# (STRIDE_VIZ_STILL=1, Ui.Model's `still`, so two runs capture the same
# bytes) on a copy of a fake athlete's home (tools/fake-athletes.sh), its
# ~/.stride/img seeded as a package's launcher seeds it, the lift demo
# library named by its full path with --demo= as a package's launcher names
# it, and the coach_panel flag on: once with the panel kept open at the
# default split, half each, once with the split at its narrowest, where the
# views keep their minimum and the coach takes the rest, and once with the
# panel kept closed. Each view is captured through the bus (view, capture
# 'png') and copied to <out dir>/<run>/<view>.png, the runs named
# split-0.5, split-0 and closed.
#
# The panel runs the real stride-term given, on a PATH that holds a
# stand-in for Claude Code, and config `coach_agent` names Claude Code, so
# the window starts that stand-in and never an agent installed on the
# machine. The stand-in prints a few lines of plain text that say what it
# is, then waits for its terminal to close; no AI program runs and nothing
# reaches the network. With the panel open the views are captured once the
# stand-in has started, so every open capture shows the live terminal, and
# the run fails unless the stand-in started under the helper and the
# athlete's directory holds the helper's session file naming a process
# that is running. Each run's helper is ended with its window.
#
# Before the lifts view is captured the window must say on its output that
# it opened the lift's clip from the library it was given (its "lift demo:"
# line), so the capture shows the 3D body; a clip that does not open, or no
# line within the time allowed, fails the run.
#
# Every open capture must hold the divider clean: the gap between the
# views' panel and the coach's is the window's ground from top to bottom but
# for the handle, so nothing a view draws crosses into the coach's side. On
# the map's three modes (routes, heat, play) the routes, the pixels drawn in
# a strong colour, must also sit inside the map's rectangle (Map.rect: 36
# points in from the views' sides, 48 above the bottom, and read from 100
# below the top, where the map starts unless the modes' titles take a row
# of their own above it), centred across it and clear of its bottom edge,
# so a picture laid back at the wrong size or place fails here. The scale
# is read from the capture: the views' panel starts 16 points in from the
# window's left edge (Pane.edge).
#
# Every view's wordmark, the bright ink of the title row's first word, must
# measure the same pixels wide and high beside the open panel, at both
# splits, as with the panel closed, so opening the panel never changes the
# size text is drawn at.
#
# A home whose sessions carry no GPS draws no routes; the map's check then
# fails by name, so run it on a shape with routes (the beginner's). Run it
# from the checkout's root, where it reads the design tokens and the lift
# demo library.
#
# usage: sh tools/viz-pane.sh <stride command> <window binary> <stride-term> <home> <out dir>
set -eu

[ $# -eq 5 ] || { echo "usage: sh tools/viz-pane.sh <stride command> <window binary> <stride-term> <home> <out dir>" >&2; exit 2; }
for t in sqlite3 ffmpeg awk od; do
  command -v "$t" >/dev/null 2>&1 || { echo "viz-pane: needs $t" >&2; exit 2; }
done
abs() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }
cli="$(abs "$1")"
viz="$(abs "$2")"
helper="$(abs "$3")"
[ -x "$helper" ] || { echo "viz-pane: $3 is not an executable stride-term" >&2; exit 2; }
src="$(cd "$4" && pwd -P)"
[ -f "$src/.stride/db.sqlite" ] || { echo "viz-pane: $src holds no .stride/db.sqlite" >&2; exit 2; }
[ -f assets/demo/data/catalog.json ] || { echo "viz-pane: no lift demo library at assets/demo/data; run it from the checkout's root" >&2; exit 2; }
demo="$(cd assets/demo/data && pwd -P)"
mkdir -p "$5"
out="$(cd "$5" && pwd -P)"

work="$(mktemp -d)"
pid=""
home=""
# ends the helper the athlete's directory names in its session file
# (`stride-term <protocol> <port> <pid> <token>`), so no run's helper
# outlives it
end_helper() {
  [ -n "$home" ] && [ -f "$home/.stride/term-session" ] || return 0
  hp="$(awk '{ print $4; exit }' "$home/.stride/term-session")"
  [ -n "$hp" ] && kill "$hp" 2>/dev/null || true
}
cleanup() {
  [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  end_helper
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
bin="$work/bin"
mkdir -p "$bin"
# the window runs `stride` from its PATH: this one refuses `sync`, so no run
# reaches Strava. The PATH also holds the helper given and the stand-in
# agent, which marks the home it ran in.
cat > "$bin/stride" <<EOF
#!/bin/sh
[ "\${1:-}" = sync ] && exit 3
exec "$cli" "\$@"
EOF
ln -s "$helper" "$bin/stride-term"
cat > "$bin/claude" <<'EOF'
#!/bin/sh
: > "$HOME/.stand-in-agent-ran"
echo "stand-in agent, no coach here"
echo "tools/viz-pane.sh runs this script in place of an agent,"
echo "so the panel's terminal shows these lines and nothing more."
echo "Waiting until the terminal closes."
exec cat > /dev/null
EOF
chmod +x "$bin/stride" "$bin/claude"

views="0 4 3 5 6 7 2 10 11 12 1 9 8 14 15"
limit="${STRIDE_PANE_TIMEOUT:-90}"
failed=""
fail() { echo "viz-pane: FAIL $1" >&2; failed=1; }

# the pixels of one capture's crop as "x y r g b" lines, x and y within the crop
pixels() {
  ffmpeg -v error -i "$1" -vf "crop=$2:$3:$4:$5,format=rgb24" -f rawvideo - | od -An -v -tu1 |
    awk -v w="$2" '{ for (i = 1; i <= NF; i++) { v[n % 3] = $i; n++; if (n % 3 == 0) { p = n / 3 - 1; print p % w, int(p / w), v[0], v[1], v[2] } } }'
}
size() { ffmpeg -i "$1" 2>&1 | sed -n 's/.*, \([0-9][0-9]*\)x\([0-9][0-9]*\).*/\1 \2/p' | head -n 1; }

# The wordmark's ink as "<width> <height>" in pixels: the bright pixels in
# the title row's first word's box (from 26 to 125 points in, from 20 to 58
# points down, the scale read from the views' panel's left edge as check
# reads it).
mark() {
  png="$1"
  set -- $(size "$png")
  h="$2"
  set -- $(pixels "$png" 1 1 2 2 | awk '{ print $3, $4, $5 }')
  br="$1"; bg="$2"; bb="$3"
  left="$(pixels "$png" "$(($(size "$png" | cut -d' ' -f1) / 4))" 1 0 "$((h / 2))" |
    awk -v br="$br" -v bg="$bg" -v bb="$bb" '(($3 - br) ^ 2 > 16 || ($4 - bg) ^ 2 > 16 || ($5 - bb) ^ 2 > 16) { print $1; exit }')"
  [ -n "$left" ] && [ "$left" -gt 0 ] || { echo "0 0"; return; }
  set -- $(awk -v s="$left" 'BEGIN { printf "%d %d %d %d\n", 26 * s / 16, 20 * s / 16, 99 * s / 16, 38 * s / 16 }')
  pixels "$png" "$3" "$4" "$1" "$2" |
    awk '$3 > 200 && $4 > 200 && $5 > 200 { if (n == 0 || $1 < x0) x0 = $1; if ($1 > x1) x1 = $1; if (n == 0 || $2 < y0) y0 = $2; if ($2 > y1) y1 = $2; n++ }
      END { if (n == 0) print "0 0"; else print x1 - x0 + 1, y1 - y0 + 1 }'
}

check() {
  png="$1"; view="$2"; tag="$3"
  set -- $(size "$png")
  w="$1"; h="$2"
  mid=$((h / 2))
  # the window's ground, read in its top left corner
  set -- $(pixels "$png" 1 1 2 2 | awk '{ print $3, $4, $5 }')
  br="$1"; bg="$2"; bb="$3"
  ground='function near(r, g, b) { return (r - br) ^ 2 <= 16 && (g - bg) ^ 2 <= 16 && (b - bb) ^ 2 <= 16 }'
  # the views' panel's left edge, which is 16 points in, gives the scale
  left="$(pixels "$png" "$((w / 4))" 1 0 "$mid" | awk -v br="$br" -v bg="$bg" -v bb="$bb" "$ground"' !near($3, $4, $5) { print $1; exit }')"
  [ -n "$left" ] && [ "$left" -gt 0 ] || { fail "$tag view $view: no views' panel on its middle row"; return; }
  # the divider: the first run of ground right of the views' first third
  # on the middle row's quarter above, wide enough to be the gap
  set -- $(pixels "$png" "$((w - w / 3))" 1 "$((w / 3))" "$((h / 4))" |
    awk -v br="$br" -v bg="$bg" -v bb="$bb" -v off="$((w / 3))" -v least="$left" "$ground"'
      near($3, $4, $5) { if (run == 0) at = $1; run++; if (run >= least / 2) { start = at } }
      !near($3, $4, $5) { if (start != "") { print start + off, run; exit } run = 0 }')
  [ $# -eq 2 ] || { fail "$tag view $view: no divider between the panels"; return; }
  gap_l="$1"; gap_w="$2"
  # the gap stays the ground from top to bottom, but for the handle
  dirty="$(pixels "$png" "$((gap_w - 4))" "$((h - 4 * left))" "$((gap_l + 2))" "$((2 * left))" |
    awk -v br="$br" -v bg="$bg" -v bb="$bb" -v mid="$((mid - 2 * left))" -v hw="$((2 * left))" "$ground"'
      !near($3, $4, $5) && ($2 < mid - hw || $2 > mid + hw) { n++ } END { print n + 0 }')"
  [ "$dirty" = 0 ] || fail "$tag view $view: $dirty pixels of the divider are not the window's ground, so something crosses into the coach's side"
  case "$view" in 10|11|12) ;; *) return ;; esac
  # the map's rectangle, in the capture's pixels; s pixels to a point
  set -- $(awk -v left="$left" -v gl="$gap_l" -v h="$h" 'BEGIN { s = left / 16; printf "%d %d %d %d\n", 36 * s, gl - 24 * s, 100 * s, h - 48 * s }')
  mx0="$1"; mx1="$2"; my0="$3"; my1="$4"
  # the routes: strongly coloured pixels inside the map, and the faint ink
  # playback paints the routes not yet travelled in (the design tokens'
  # color.ink.faint, read to within 8 of each channel, which the street
  # names' paler ink stays outside), but for the legend's swatches in its
  # bottom left corner
  faint="$(jq -r '.color.ink.faint."$value"' assets/design/tokens.json | sed 's/^#//')"
  set -- $(pixels "$png" "$((mx1 - mx0))" "$((my1 - my0))" "$mx0" "$my0" |
    awk -v lw="$((left * 19))" -v lh="$((left * 4))" -v mh="$((my1 - my0))" \
      -v fr="$(printf %d "0x${faint%????}")" -v fg="$(printf %d "0x$(printf %s "$faint" | cut -c3-4)")" -v fb="$(printf %d "0x${faint#????}")" '
      { hi = $3; lo = $3; if ($4 > hi) hi = $4; if ($5 > hi) hi = $5; if ($4 < lo) lo = $4; if ($5 < lo) lo = $5 }
      { inked = ($3 - fr) ^ 2 <= 64 && ($4 - fg) ^ 2 <= 64 && ($5 - fb) ^ 2 <= 64 }
      (hi - lo > 60 || inked) && !($1 < lw && $2 > mh - lh) { if (n == 0 || $1 < x0) x0 = $1; if ($1 > x1) x1 = $1; if (n == 0 || $2 < y0) y0 = $2; if ($2 > y1) y1 = $2; n++ }
      END { print n + 0, x0 + 0, x1 + 0, y0 + 0, y1 + 0 }')
  n="$1"; rx0="$2"; rx1="$3"; ry0="$4"; ry1="$5"
  [ "$n" -gt 100 ] || { fail "$tag view $view: the map draws no routes"; return; }
  verdict="$(awk -v x0="$rx0" -v x1="$rx1" -v y0="$ry0" -v y1="$ry1" -v mw="$((mx1 - mx0))" -v mh="$((my1 - my0))" -v s="$((left / 16))" 'BEGIN {
    off = (x0 + x1) / 2 - mw / 2
    if (off < 0) off = -off
    if (off > mw * 0.05) { printf "the routes are centred %d pixels off the map'"'"'s middle", off; exit }
    if (mh - y1 < 8 * s) { printf "the routes run to the map'"'"'s bottom edge"; exit }
    if (x0 < 2 || mw - x1 < 2) { printf "the routes run to the map'"'"'s side"; exit }
  }')"
  [ -z "$verdict" ] || fail "$tag view $view: $verdict"
}

for tag in split-0.5 split-0 closed; do
  case "$tag" in closed) open=0; split=0.5 ;; *) open=1; split="${tag#split-}" ;; esac
  home="$work/$tag"
  cp -R "$src" "$home"
  # the images every package's launcher seeds into ~/.stride/img (its
  # seed-img step): the splash's mark, the coach panel's emoji atlas and
  # every icon, so each capture draws them as an installed app does
  mkdir -p "$home/.stride/img/weather" "$home/.stride/img/icons"
  cp img/splash-mark.png img/emoji.png "$home/.stride/img/"
  cp img/weather/*.png "$home/.stride/img/weather/"
  cp img/icons/*.png "$home/.stride/img/icons/"
  launch="$work/$tag-launch"
  mkdir -p "$launch" "$out/$tag"
  db="$home/.stride/db.sqlite"
  log="$work/$tag.log"
  q() { sqlite3 -cmd '.timeout 5000' "$db" "$1"; }
  HOME="$home" PATH="$bin:$PATH" stride config set coach_panel on >/dev/null
  HOME="$home" PATH="$bin:$PATH" stride config set coach_agent claude >/dev/null
  q "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '$open'), ('coach_split', '$split');"
  (cd "$launch" && HOME="$home" PATH="$bin:$PATH" STRIDE_VIZ_STILL=1 exec "$viz" --host-hidden "$home/.stride" "$launch" "--demo=$demo") > "$log" 2>&1 &
  pid=$!
  # waits, while the window runs and at most $limit seconds, for a test to pass
  until_true() {
    waited=0
    until eval "$2"; do
      kill -0 "$pid" 2>/dev/null || { tail -n 20 "$log" >&2; echo "viz-pane: the window ended at $tag while waiting for $1" >&2; exit 1; }
      [ "$waited" -lt "$limit" ] || { tail -n 20 "$log" >&2; echo "viz-pane: FAIL $tag: no $1 within ${limit}s" >&2; exit 1; }
      sleep 1; waited=$((waited + 1))
    done
  }
  if [ "$open" = 1 ]; then
    until_true "stand-in agent started by the panel's helper" '[ -e "$home/.stand-in-agent-ran" ]'
    # a second for its lines to reach the screen the window draws
    sleep 1
  fi
  for v in $views; do
    if [ "$v" = 9 ]; then
      # the lifts view opens its first lift's clip from the library; its
      # capture waits for the window's line saying whether it opened
      q "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER, capture TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, result TEXT, applied_at TEXT); INSERT INTO viz_directives (view) VALUES (9);"
      until_true "line from the lifts view saying whether its clip opened" '/usr/bin/grep -q "^lift demo: " "$log"'
      opened="$(/usr/bin/grep "^lift demo: " "$log" | head -n 1)"
      case "$opened" in
        "lift demo: "*" opened from $demo") ;;
        *) fail "$tag view 9: the 3D body did not open from $demo: $opened" ;;
      esac
    fi
    id="$(q "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER, capture TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, result TEXT, applied_at TEXT); INSERT INTO viz_directives (view, capture) VALUES ($v, 'png'); SELECT last_insert_rowid();")"
    waited=0
    answer=""
    while [ -z "$answer" ]; do
      kill -0 "$pid" 2>/dev/null || { tail -n 20 "$log" >&2; echo "viz-pane: the window ended at $tag view $v" >&2; exit 1; }
      [ "$waited" -lt "$limit" ] || { echo "viz-pane: no answer within ${limit}s for $tag view $v" >&2; exit 1; }
      sleep 1; waited=$((waited + 1))
      answer="$(q "SELECT status || '|' || COALESCE(result, '') FROM viz_directives WHERE id = $id AND status <> 'pending'")"
    done
    file="${answer#*|}"
    if [ "${answer%%|*}" != applied ] || [ ! -f "$file" ]; then
      # the window's own reason for a directive it did not apply whole
      why="$(q "SELECT COALESCE(error, '') FROM viz_directives WHERE id = $id" || true)"
      echo "viz-pane: $tag view $v closed as '$answer': ${why:-no error recorded}" >&2
      exit 1
    fi
    cp "$file" "$out/$tag/$v.png"
    [ "$open" = 0 ] || check "$out/$tag/$v.png" "$v" "$tag"
  done
  # with the panel open, the helper the athlete's directory names is the
  # one running the stand-in; with it closed, the panel started nothing
  if [ "$open" = 1 ]; then
    session="$(cat "$home/.stride/term-session" 2>/dev/null || true)"
    hp="$(printf '%s\n' "$session" | awk '$1 == "stride-term" { print $4; exit }')"
    [ -n "$hp" ] && kill -0 "$hp" 2>/dev/null ||
      fail "$tag: the panel's helper is not running (its session file reads '${session:-nothing}')"
  elif [ -e "$home/.stand-in-agent-ran" ]; then
    fail "$tag: the closed panel started the stand-in agent"
  fi
  cp "$log" "$out/$tag/window.log"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=""
  end_helper
done

# the wordmark beside the open panel measures as it does with the panel closed
for v in $views; do
  shut="$(mark "$out/closed/$v.png")"
  [ "$shut" != "0 0" ] || { fail "closed view $v: no wordmark found"; continue; }
  for tag in split-0.5 split-0; do
    beside="$(mark "$out/$tag/$v.png")"
    [ "$beside" = "$shut" ] || fail "$tag view $v: the wordmark measures $beside pixels (width height) beside the panel and $shut with it closed, so opening the panel changed the text's size"
  done
done

[ -z "$failed" ] || exit 1
echo "viz-pane: beside the open coach panel, its helper running the stand-in agent at the default split and the narrowest, the lifts view opening the 3D body from $demo in every run, every view kept off the divider, the map's routes sat centred inside the map in all three modes, and every view's wordmark measured $(mark "$out/closed/0.png") pixels as with the panel closed (captures in $out)"
