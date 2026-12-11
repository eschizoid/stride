#!/usr/bin/env sh
# Drives the coach panel of the real window (src/viz/TermView, Term, Pane)
# against the real stride-term, in a fake home, and reads back what the
# window did:
#
# - with the coach panel's flag off, a directive naming the panel's number
#   is refused as an unknown view and no helper starts;
# - a program holding the window's port, named by a session file the
#   window finds, is asked the challenge without the token and never sent
#   it; the helper the window then launches cannot bind the port, and the
#   window stops the terminal with the helper's sentence;
# - with the port free, a directive naming the panel opens it beside the
#   views, the panel starts the helper with the size its grid holds, and
#   the window keeps polling it past the helper's idle exit;
# - a shell on the terminal runs `ls --color`, `git log --color` and a
#   printf of box drawing, block elements, the sixteen ANSI colours, a
#   256-colour bar, a truecolour gradient, the attributes and characters
#   the window's font lacks, and the screen the helper holds is the one the
#   window asked for;
# - with a capture directory, the window runs on the display and each
#   state is captured as a PNG of the window with the panel open; headless
#   it captures nothing, since a headless host writes no file;
# - once the window is gone the helper exits and removes its session file.
#
# The shell is typed into through the helper's own route with the token
# from the session file, as the window's typing will. No AI program runs.
#
# usage: sh tools/viz-term.sh <stride command> <window binary> <stride-term binary> [capture dir]
set -eu

[ $# -ge 3 ] || { echo "usage: sh tools/viz-term.sh <stride command> <window binary> <stride-term binary> [capture dir]" >&2; exit 2; }
for t in sqlite3 curl git nc od; do
  command -v "$t" >/dev/null 2>&1 || { echo "viz-term: needs $t" >&2; exit 2; }
done
abs() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }
cli="$(abs "$1")"
viz="$(abs "$2")"
helper="$(abs "$3")"
shots=""
if [ $# -ge 4 ]; then
  mkdir -p "$4"
  shots="$(cd "$4" && pwd -P)"
fi
for x in "$cli" "$viz" "$helper"; do
  [ -x "$x" ] || { echo "viz-term: $x is not an executable" >&2; exit 2; }
done

port=47821
work="$(mktemp -d)"
pid=""
nc_pid=""
cleanup() {
  [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  [ -n "$nc_pid" ] && kill "$nc_pid" 2>/dev/null || true
  # a helper this run started exits on its own once no window polls it
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
home="$work/home"; launch="$work/launch"; bin="$work/bin"; demo="$work/demo"
mkdir -p "$home" "$launch/term/zig-out/bin" "$bin" "$demo"
# the helper where a dev checkout's `just term` leaves it, under the
# launch directory, which is where the window looks first
command cp -f "$helper" "$launch/term/zig-out/bin/stride-term"
# the brand fonts where a dev checkout holds them, so the grid draws in the
# window's monospace face
repo="$(cd "$(dirname "$0")/.." && pwd -P)"
mkdir -p "$launch/assets"
command cp -R "$repo/assets/fonts" "$launch/assets/fonts"

# the window runs `stride` from its PATH; this one refuses `sync`, so no
# run of this suite can reach Strava
cat > "$bin/stride" <<EOF
#!/bin/sh
[ "\${1:-}" = sync ] && { echo "viz-term: a sync reached the refusing stride" >&2; exit 3; }
exec "$cli" "\$@"
EOF
chmod +x "$bin/stride"
st() { HOME="$home" PATH="$bin:$PATH" stride "$@"; }
st init >/dev/null
db="$home/.stride/db.sqlite"
session="$home/.stride/term-session"
q() { sqlite3 -cmd '.timeout 20000' "$db" "$1"; }

fail() {
  echo "viz-term: FAIL $1" >&2
  echo "viz-term: the window's output:" >&2
  tail -n 40 "$work/window.log" >&2 2>/dev/null || true
  exit 1
}
ok() { echo "viz-term: ok - $1"; }

# waits up to 30 s, while the window runs, for a query to print something,
# and leaves it in $answer
await() {
  waited=0
  while [ "$waited" -lt 60 ]; do
    answer="$(q "$2" 2>/dev/null || true)"
    [ -n "$answer" ] && return 0
    kill -0 "$pid" 2>/dev/null || fail "the window ended while waiting for $1"
    sleep 0.5; waited=$((waited + 1))
  done
  fail "no answer within 30 s for $1"
}

helper_running() { pgrep -f "stride-term 1 $port " >/dev/null 2>&1; }

start_window() {
  if [ -n "$shots" ]; then
    (cd "$launch" && HOME="$home" PATH="$bin:$PATH" exec "$viz" "$home/.stride" "$launch") > "$work/window.log" 2>&1 &
  else
    (cd "$launch" && HOME="$home" PATH="$bin:$PATH" exec "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch") > "$work/window.log" 2>&1 &
  fi
  pid=$!
  await "the window's first bus poll" "SELECT 1 FROM sqlite_master WHERE name = 'viz_directives'"
}

stop_window() {
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=""
}

# writes a directive and leaves its closing status|error in $answer
direct() {
  id="$(q "INSERT INTO viz_directives ($1) VALUES ($2); SELECT last_insert_rowid();")"
  await "directive $id to close" "SELECT status || '|' || COALESCE(error, '') || '|' || COALESCE(result, '') FROM viz_directives WHERE id = $id AND status <> 'pending'"
}

# captures the window with the panel open as <capture dir>/<name>.png
capture() {
  [ -n "$shots" ] || return 0
  sleep 1
  direct "view, capture" "13, 'png'"
  file="$(printf '%s' "$answer" | cut -d'|' -f3)"
  [ -s "$file" ] || fail "the capture for $1 names no file: $answer"
  command cp -f "$file" "$shots/$1.png"
  ok "captured $shots/$1.png"
}

# the helper's grid, fetched with the session file's token
token() { cut -d' ' -f5 "$session"; }
grid() {
  curl -s -o "$work/grid.bin" -w '%{http_code}' -H "Authorization: Bearer $(token)" -H 'Stride-Term-Protocol: 1' "http://127.0.0.1:$port/grid?gen=0"
}
# a little-endian u16 of the grid's header
header_u16() { od -An -tu2 -j "$1" -N2 "$work/grid.bin" | tr -d ' '; }
# the grid's text, one line per row, each character a byte: printable ASCII
# as itself and anything else as a dot
grid_text() {
  cols="$(header_u16 0)"
  od -An -v -tu1 -j20 "$work/grid.bin" | tr -s ' \n' '\n' | sed '/^$/d' | awk 'NR % 13 == 1' |
    awk -v cols="$cols" '{ c = ($1 >= 32 && $1 < 127) ? sprintf("%c", $1) : "."; line = line c; if (NR % cols == 0) { print line; line = "" } }'
}
type_text() {
  curl -s -o /dev/null -w '%{http_code}' -X POST --data-binary "$1" -H "Authorization: Bearer $(token)" -H 'Stride-Term-Protocol: 1' "http://127.0.0.1:$port/input"
}

if helper_running; then
  echo "viz-term: a stride-term already serves 127.0.0.1:$port; quit the window that started it and run again" >&2
  exit 2
fi

# ── the flag off: the view is unknown and nothing starts ────────────────────
start_window
direct "view" "13"
[ "$answer" = "applied_partial|view 13 unknown|" ] || [ "$answer" = "refused|view 13 unknown|" ] || fail "with the flag off a directive for view 13 closed '$answer'"
sleep 2
[ ! -e "$session" ] && ! helper_running || fail "with the flag off a helper started"
ok "the flag off: view 13 is refused as unknown and no helper starts"
stop_window

st config set coach_panel on >/dev/null

# ── an impostor on the port ──────────────────────────────────────────────────
# a session file naming the port with a token, and a program on the port
# that answers nothing; it must hear a challenge and never the token
impostor_token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
printf 'stride-term 1 %s 1 %s\n' "$port" "$impostor_token" > "$session"
chmod 600 "$session"
nc -lk 127.0.0.1 "$port" > "$work/impostor.log" 2>/dev/null &
nc_pid=$!
sleep 0.5
start_window
direct "view" "13"
[ "$answer" = "applied||" ] || fail "with the flag on a directive for view 13 closed '$answer'"
await "the window's focus row beside the opened panel" "SELECT 1 FROM viz_focus"
sleep 6
grep -q 'GET /challenge?nonce=' "$work/impostor.log" || fail "the program on the port was not asked the challenge"
if grep -q "$impostor_token" "$work/impostor.log" || grep -qi 'authorization' "$work/impostor.log"; then
  fail "the window sent the program on the port a token"
fi
helper_running && fail "a helper runs although the port was held"
ok "an impostor on the port hears the challenge and no token, and no helper runs"
capture "coach-terminal-port-taken"
stop_window
kill "$nc_pid" 2>/dev/null || true
wait "$nc_pid" 2>/dev/null || true
nc_pid=""
rm -f "$session"

# ── the shell's fixtures: a directory to list and a repository to log ───────
mkdir -p "$demo/docs" "$demo/plans"
printf 'notes\n' > "$demo/notes.txt"
printf '#!/bin/sh\n' > "$demo/run.sh"; chmod +x "$demo/run.sh"
ln -s docs "$demo/latest"
(
  cd "$demo"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=Coach GIT_AUTHOR_EMAIL=coach@example.invalid GIT_COMMITTER_NAME=Coach GIT_COMMITTER_EMAIL=coach@example.invalid
  n=0
  commit() { n=$((n + 1)); d="2026-12-0${n}T07:00:00Z"; GIT_AUTHOR_DATE="$d" GIT_COMMITTER_DATE="$d" git commit -q --allow-empty -m "$1"; }
  git init -q -b main .
  commit "base week: three easy rides"
  commit "threshold block: 2 x 20 min"
  git checkout -q -b intervals
  commit "vo2 intervals: 5 x 4 min"
  git checkout -q main
  commit "long ride, 3 h zone 2"
  n=$((n + 1)); d="2026-12-0${n}T07:00:00Z"
  GIT_AUTHOR_DATE="$d" GIT_COMMITTER_DATE="$d" git merge -q --no-ff -m "merge the interval week" intervals
  git tag v1
)
cat > "$work/show.sh" <<'EOF'
e=$(printf '\033')
b() { printf '%s[1m%s%s[0m\n' "$e" "$1" "$e"; }
cd "$1"
b 'ls --color'
ls --color -F
b 'git log --color --graph --decorate'
git --no-pager log --color --graph --decorate --oneline
b 'box drawing'
printf '┌──────┬───────┐  ╔══╦══╗  ╭────╮  ┏━━┳━━┓  ┄┄┄ ┅┅┅ ╌╌\n'
printf '│ zone │ hours │  ║ab║cd║  │ ok │  ┃  ┃  ┃  ┆ ┇ ┊ ┋ ╎ ╏\n'
printf '├──────┼───────┤  ╠══╬══╣  ╰────╯  ┣━━╋━━┫  ╱╲╳ ╴╶╵╷\n'
printf '│ easy │  6.5  │  ╚══╩══╝  ╒═╕╓─╖  ┗━━┻━━┛  ┍┑┕┙┎┒┖┚\n'
printf '└──────┴───────┘  ╞══╡╟─╢  ╘═╛╙─╜  ┝┥┠┨┿╂╋ ╪╫ ╬\n'
b 'blocks and shades'
printf '▁▂▃▄▅▆▇█ ▏▎▍▌▋▊▉█ ▀▔▐▕ ░▒▓ ▖▗▘▙▚▛▜▝▞▟\n'
b 'the sixteen ANSI colours, then on their backgrounds'
for i in 0 1 2 3 4 5 6 7; do printf '%s[3%dm col%-3d%s[0m' "$e" "$i" "$i" "$e"; done
for i in 0 1 2 3 4 5 6 7; do printf '%s[9%dm col%-3d%s[0m' "$e" "$i" "$((i + 8))" "$e"; done; printf '\n'
for i in 0 1 2 3 4 5 6 7; do printf '%s[4%dm %-6d%s[0m' "$e" "$i" "$i" "$e"; done
for i in 0 1 2 3 4 5 6 7; do printf '%s[10%dm %-6d%s[0m' "$e" "$i" "$((i + 8))" "$e"; done; printf '\n'
b '256 colours'
i=16; while [ $i -le 123 ]; do printf '%s[48;5;%dm %s[0m' "$e" "$i" "$e"; i=$((i + 1)); done; printf '\n'
i=124; while [ $i -le 231 ]; do printf '%s[48;5;%dm %s[0m' "$e" "$i" "$e"; i=$((i + 1)); done; printf '\n'
i=232; while [ $i -le 255 ]; do printf '%s[48;5;%dm    %s[0m' "$e" "$i" "$e"; i=$((i + 1)); done; printf '\n'
b 'truecolour'
i=0; while [ $i -lt 108 ]; do printf '%s[38;2;%d;%d;%dm█%s[0m' "$e" $((255 - i * 2)) $((i * 2)) 128 "$e"; i=$((i + 1)); done; printf '\n'
printf '%s[1mbold%s[0m %s[2mfaint%s[0m %s[3mitalic%s[0m %s[4munderline%s[0m %s[7minverse%s[0m %s[9mstrike%s[0m %s[1;33mbold yellow%s[0m  not in the font: 中文 ✓ é → …\n' "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e" "$e"
EOF

# ── the terminal ─────────────────────────────────────────────────────────────
start_window
direct "view" "13"
[ "$answer" = "applied||" ] || fail "a directive for view 13 closed '$answer'"
waited=0
while [ ! -s "$session" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 60 ] || fail "no session file after 30 s"
  sleep 0.5
done
helper_running || fail "the session file names a helper that is not running"
# past the helper's idle time: only the window's polls keep it running
sleep 7
helper_running || fail "the helper exited although the window was polling it"
[ "$(grid)" = 200 ] || fail "the helper refused the session file's token"
cols="$(header_u16 0)"; rows="$(header_u16 2)"
[ "$cols" -ge 40 ] && [ "$cols" -lt 125 ] && [ "$rows" -gt 20 ] || fail "the terminal is ${cols}x${rows}, not the size the panel's grid holds"
ok "the panel started the helper at ${cols}x${rows}, and the window's polls keep it past its idle time"
capture "coach-terminal-prompt"

[ "$(type_text "clear; sh $work/show.sh $demo
")" = 204 ] || fail "the helper refused the typed command"
sleep 3
grid >/dev/null
grid_text > "$work/screen.txt"
for want in 'ls --color' 'notes.txt' 'run.sh*' 'git log --color' 'merge the interval week' 'box drawing' 'col15' 'not in the font'; do
  grep -qF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "the screen lacks '$want'"; }
done
ok "the shell's output is on the screen the window polls"
capture "coach-terminal-colour"

stop_window
waited=0
while helper_running || [ -e "$session" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 24 ] || fail "the helper still runs 12 s after the window ended"
  sleep 0.5
done
ok "the helper exits and removes its session file once the window is gone"
echo "viz-term: every check passed"
