#!/usr/bin/env sh
# Drives the coach panel of the real window (src/viz/TermView, Term,
# TermKeys, Pane) against the real stride-term, in a fake home, and reads
# back what the window did:
#
# - on a PATH of the system's directories: with the coach panel's flag
#   unset and no agent there, the window does not offer the panel, so a
#   directive naming the panel's number is refused as an unknown view and
#   no helper starts; with a stand-in agent there, its capabilities say it
#   offers the panel, which stays closed, and no helper or agent starts and
#   nothing is stored; with the flag off, the stand-in there or not, the
#   directive is refused and nothing starts;
# - a program holding one of the window's ports, named by a session file
#   the window finds, is asked the challenge without the token and never
#   sent it, and the window's own helper starts on another of its ports;
# - with the window started with STRIDE_TERM_PORT pinning its helper to a
#   port a program answering as a stride-term of protocol 1 holds, the
#   holder is sent no token and no helper runs (the capture shows the panel
#   saying the port is held);
# - with a port free, a directive naming the panel opens it beside the
#   views, the panel starts the helper with the size its grid holds, and
#   the window's connection keeps it past the helper's idle exit;
# - a shell on the terminal runs `ls --color`, `git log --color` and a
#   printf of box drawing, block elements, a status line of emoji, the
#   sixteen ANSI colours, a 256-colour bar, a truecolour gradient, the
#   attributes and characters the window's font lacks, typed over a
#   connection of this suite's with the session file's token, and the
#   screen the helper holds is the one the window asked for, each emoji in
#   two cells and the text after it in its column;
# - the window itself types into the shell from scripted keys and text:
#   text with é and 中, a line edited with Left, a letter and Backspace,
#   Ctrl+C interrupting `sleep`, a held Backspace repeating, a two-line
#   paste run as typed lines, and the same paste framed for a script that
#   set bracketed paste; paste reads a file the window's third argument
#   names, so no run touches the system's clipboard;
# - the window's mouse, moved by its --pointer script: a click at the
#   shell's prompt reaches nothing; a program that turns mouse reporting on
#   hears, in SGR's form, a click that also moves the keyboard to the
#   coach, nothing of presses on the header or beside the grid, the release
#   of a press dragged off the grid at the nearest cell and a turn of three
#   notches as three wheel reports, and in X10's form a press and a
#   release of button 3;
# - a window stopped outright for longer than the helper's idle time, as
#   one the system naps or a machine asleep, keeps its helper, and what it
#   types after the pause reaches the shell through it;
# - a window reopened with the coach at its narrowest reuses the helper
#   and resizes its terminal, which `stty size` in the shell reports;
# - with a capture directory, the window runs on the display and each
#   state is captured as a PNG of the window with the panel open; without
#   one it runs headless and captures nothing, since a headless host
#   writes no file;
# - once the window is gone the helper exits and removes its session file;
# - the coach's agent, on a PATH of the system's directories and stand-in
#   agents: Codex named and missing starts nothing; no agent found runs the
#   shell, which says how to install one; a stand-in `claude` starts in
#   ~/.stride/coach with the checkout's plugin, the permission file the
#   window wrote in the coach folder's `.claude` (named by `--settings`,
#   allowing stride, asking before a credential write, reading the plugin
#   and giving the sandbox the stride folder), no `--add-dir`, and the first
#   prompt, begins a new conversation and leaves the panel's marker, runs
#   stride's doctor and summary, greets and hears a typed line; started
#   again it resumes with `--continue`, the plugin and the same permission
#   file and no prompt, so it runs nothing, says nothing and hears the next
#   typed line; over a marker an older window left empty, and again after
#   a reference file of the skill changes, its resume is sent nothing and
#   the stride command it runs carries the notice naming the skill's file,
#   reopened again too, until the notice's time is over, when the marker
#   takes the mark and the next command carries none; its helper killed under the window, hiding and
#   showing the panel starts a new one where it resumes the same way; a
#   resume it refuses for want of a conversation starts a new one with the
#   first prompt, which greets, and says why; launched outside a checkout,
#   the window hands it the plugin seeded in ~/.stride/plugin and names
#   that copy's skill; and with coach_resume off it starts a new one; a
#   stand-in `codex`, chosen and opened at once after Claude Code's window
#   quits, waits out the helper still running Claude Code and starts a new
#   one rather than reuse it, with the first prompt naming the skill's
#   file, no plugin flag or permission file, and the rules the window wrote
#   in the coach folder's `.codex/rules` allowing stride and prompting
#   before a credential write, and started again resumes with `resume
#   --last` under the same rules and no prompt, after an update with no
#   prompt and the notice, and after its time with none; a stand-in `agy`, chosen,
#   starts with its first prompt by `-i`, no plugin flag and no grant, and
#   started again resumes with `--continue` and no prompt, after an update
#   with no prompt and no `-i` and the notice, and after its time with none; an agent
#   that fails at its first start leaves its words and how to choose
#   another on the screen, and removes the marker it wrote; and a
#   coach_agent row the window cannot read starts nothing.
#
# No AI program runs: the shell runs while config names it, and the agent
# runs stop before starting the window when the system's directories hold
# a real `claude`, `codex` or `agy`.
#
# usage: sh tools/viz-term.sh <stride command> <window binary> <stride-term binary> [capture dir]
set -eu

[ $# -ge 3 ] || { echo "usage: sh tools/viz-term.sh <stride command> <window binary> <stride-term binary> [capture dir]" >&2; exit 2; }
for t in sqlite3 git nc od lsof; do
  command -v "$t" >/dev/null 2>&1 || { echo "viz-term: needs $t" >&2; exit 2; }
done
repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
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
# the window's side of the connection that `zig build` leaves beside the
# helper, which this suite reads the screen and types through
client="$(dirname "$helper")/stride-term-client"
[ -x "$client" ] || { echo "viz-term: $client is not an executable; zig build in term/ builds it beside the helper" >&2; exit 2; }


# the window's paste chord here: Cmd+V on macOS, Ctrl+Shift+V elsewhere
if [ "$(uname -s)" = Darwin ]; then paste_keys="343+86"; else paste_keys="341+340+86"; fi

# the ports the window may launch its helper on and its network grant
# names, read from the window's source. The helper listens on the first one
# free and names it in its session file, where this suite reads it, so two
# runs of this suite on one machine, or a run beside the athlete's own
# window, each reach their own helper.
port_first="$(sed -n 's/^	port_first = \([0-9]*\)$/\1/p' "$repo_root/src/viz/Term.roc")"
port_count="$(sed -n 's/^	port_count = \([0-9]*\)$/\1/p' "$repo_root/src/viz/Term.roc")"
[ -n "$port_first" ] && [ -n "$port_count" ] || { echo "viz-term: cannot read the helper's ports from src/viz/Term.roc" >&2; exit 2; }
port_last=$((port_first + port_count - 1))
ports="$port_first-$port_last"
# the protocol the window and this helper speak, from its one source
proto="$(sed -n 's/^pub const version: u16 = \([0-9]*\);$/\1/p' "$repo_root/term/src/protocol.zig")"
[ -n "$proto" ] || { echo "viz-term: cannot read the protocol version from term/src/protocol.zig" >&2; exit 2; }
# where a grid's cells start, past its header
header_len="$(sed -n 's/^pub const header_len = \([0-9]*\);$/\1/p' "$repo_root/term/src/protocol.zig")"
[ -n "$header_len" ] || { echo "viz-term: cannot read the grid header's length from term/src/protocol.zig" >&2; exit 2; }
work="$(mktemp -d)"
pid=""
nc_pids=""
cleanup() {
  [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  for p in $nc_pids; do kill "$p" 2>/dev/null || true; done
  # a helper this run started exits on its own once no window holds it
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
home="$work/home"; launch="$work/launch"; bin="$work/bin"; demo="$work/demo"
mkdir -p "$home" "$launch/term/zig-out/bin" "$bin" "$demo"
# the helper where a dev checkout's `just term` leaves it, under the
# launch directory, which is where the window looks first
command cp -f "$helper" "$launch/term/zig-out/bin/stride-term"
# the emoji atlas where a dev checkout keeps it, under the launch
# directory's img, so the panel draws its emoji as pictures
mkdir -p "$launch/img"
command cp -f "$repo_root/img/emoji.png" "$launch/img/emoji.png"

# the window runs `stride` from its PATH; this one refuses `sync`, so no
# run of this suite can reach Strava
cat > "$bin/stride" <<EOF
#!/bin/sh
[ "\${1:-}" = sync ] && { echo "viz-term: a sync reached the refusing stride" >&2; exit 3; }
exec "$cli" "\$@"
EOF
chmod +x "$bin/stride"
st() { HOME="$home" PATH="$bin:$PATH" stride "$@"; }
# the PATH the window starts with: this suite's stride first, then the caller's
winpath="$bin:$PATH"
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

# a helper of this run's, the one launched for its fake home
helper_running() { pgrep -f "stride-term $proto $ports $home/.stride " >/dev/null 2>&1; }

# starts the window; with $term_port set, it starts with STRIDE_TERM_PORT
# naming that port, which pins the helper to it
start_window() {
  if [ -n "$shots" ]; then shown=""; else shown="--host-headless --host-headless-frames=1000000"; fi
  if [ -n "${term_port:-}" ]; then
    (cd "$launch" && HOME="$home" PATH="$winpath" STRIDE_TERM_PORT="$term_port" exec "$viz" $shown "$home/.stride" "$launch") > "$work/window.log" 2>&1 &
  else
    (cd "$launch" && HOME="$home" PATH="$winpath" exec "$viz" $shown "$home/.stride" "$launch") > "$work/window.log" 2>&1 &
  fi
  pid=$!
  await "the window's first bus poll" "SELECT 1 FROM sqlite_master WHERE name = 'viz_directives'"
}

# Starts the window with scripted input: roc-ray's --host-keys holds keys on
# the cycles it names (a ~ taps one; codes are raylib's) and --host-text
# types text on them. Paste reads the launch directory's paste.txt, which
# the window's --paste-file names, in place of the system's clipboard. A
# third argument is the window's --pointer script, which moves the pointer
# over the coach's grid on the cycles it names.
start_scripted() {
  if [ -n "$shots" ]; then shown=""; else shown="--host-headless --host-headless-frames=1000000"; fi
  pointer="${3:+--pointer=$3}"
  (cd "$launch" && HOME="$home" PATH="$winpath" exec "$viz" $shown "--host-keys=$1" "--host-text=$2" "$home/.stride" "$launch" --paste-file=paste.txt $pointer) > "$work/window.log" 2>&1 &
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

# the helper's grid, read and typed into over a connection of this suite's
# own with the session file's token (term/test/client.zig)
session_port() { cut -d' ' -f3 "$session"; }
grid() {
  "$client" grid "$session" > "$work/grid.bin" 2>/dev/null
}
# a little-endian u16 of the grid's header
header_u16() { od -An -tu2 -j "$1" -N2 "$work/grid.bin" | tr -d ' '; }
# the grid's text, one line per row, each character a byte: printable ASCII
# as itself and anything else as a dot
grid_text() {
  cols="$(header_u16 0)"
  od -An -v -tu1 -j"$header_len" "$work/grid.bin" | tr -s ' \n' '\n' | sed '/^$/d' | awk 'NR % 13 == 1' |
    awk -v cols="$cols" '{ c = ($1 >= 32 && $1 < 127) ? sprintf("%c", $1) : "."; line = line c; if (NR % cols == 0) { print line; line = "" } }'
}
type_text() {
  "$client" type "$session" "$1"
}

# ── the panel offered by default, and the flag off ──────────────────────────
# With coach_panel unset the window offers the panel to an athlete with a
# coaching agent on its PATH and to no one else, and offering it starts
# nothing. These runs give the window a PATH of the system's directories
# and this suite's, so no real agent is found; a stand-in `claude` on it
# records any start in a file, and is never opened here.
early="$work/early"; mkdir -p "$early"
cat > "$early/claude" <<EOF2
#!/bin/sh
: > "$work/early-claude-ran"
EOF2
chmod +x "$early/claude"
syspath="$bin:/usr/bin:/bin:/usr/sbin:/sbin"
for real in claude codex agy; do
  if PATH="$syspath" command -v "$real" >/dev/null 2>&1; then
    echo "viz-term: a $real sits in the system's directories, so the window would find it; these runs stop here" >&2
    exit 2
  fi
done
# what the window's capabilities say it offers, once they say it
await_offer() {
  await "the capabilities to say the panel is $1 ($2)" "SELECT value FROM viz_capabilities WHERE key = 'coach_panel' AND value = '$1'"
}
# a directive for view 13 is refused as unknown, and no helper and no
# agent starts
refuses_panel() {
  direct "view" "13"
  [ "$answer" = "applied_partial|view 13 unknown|" ] || [ "$answer" = "refused|view 13 unknown|" ] || fail "$1: a directive for view 13 closed '$answer'"
  sleep 2
  [ ! -e "$session" ] && ! helper_running || fail "$1: a helper started"
  [ ! -e "$work/early-claude-ran" ] || fail "$1: the stand-in agent started"
}

# unset, and no agent on the PATH: the window is the window without the
# panel
winpath="$syspath"
start_window
await_offer off "unset, no agent"
refuses_panel "unset with no agent"
ok "unset with no agent on the PATH: the panel is not offered, view 13 is refused as unknown and nothing starts"
stop_window

# unset, and an agent on the PATH: the panel is offered, and stays closed
# with no helper and no agent started
winpath="$early:$syspath"
start_window
await_offer on "unset, an agent"
sleep 3
[ ! -e "$session" ] && ! helper_running || fail "unset with an agent: a helper started before the panel was opened"
[ ! -e "$work/early-claude-ran" ] || fail "unset with an agent: the agent started before the panel was opened"
[ -z "$(q "SELECT value FROM viz_state WHERE key = 'coach_open'" 2>/dev/null || true)" ] || fail "unset with an agent: the window saved the panel open"
[ -z "$(st config get coach_panel --json 2>/dev/null | sed -n 's/.*"data".*/stored/p')" ] || fail "unset with an agent: the window stored coach_panel"
ok "unset with an agent on the PATH: the panel is offered, nothing is stored, and no helper or agent starts until it is opened"
stop_window

# off, with the agent on the PATH: not offered, whatever the PATH holds
st config set coach_panel off >/dev/null
start_window
await_offer off "off, an agent"
refuses_panel "the flag off"
ok "the flag off: view 13 is refused as unknown and no helper starts, an agent on the PATH or not"
stop_window
winpath="$bin:$PATH"

st config set coach_panel on >/dev/null
# the shell, whatever agents the caller's PATH holds
st config set coach_agent shell >/dev/null

# ── an impostor on one of the ports ─────────────────────────────────────────
# A session file naming a port with a token, and a program on that port
# that answers nothing: it must hear a challenge and never the token, and
# the window's own helper starts on another of its ports. The impostor
# takes the first port of the range it can listen on, since another run of
# this suite or the athlete's own window may hold the others.
# listens with nc on a free port of the range, sending it what the command
# $1 prints when there is one, writing what it hears to $2, and leaves the
# port in $held. It tries every port once, from one this run's pid picks.
# A port counts as taken only when this nc is the only one listening on
# it: nc shares a port with another nc, as when another run of this suite
# takes the same port at the same moment, and then both let it go, so the
# pid-picked start and a pid-length pause keep two runs from meeting at
# every port.
listen_free() {
  held=""
  start=$((port_first + $$ % port_count))
  tries=0
  while [ "$tries" -lt "$port_count" ]; do
    p=$((port_first + (start - port_first + tries) % port_count))
    tries=$((tries + 1))
    if [ -z "$1" ]; then nc -lk 127.0.0.1 "$p" > "$2" 2>/dev/null &
    else ( eval "$1" ) | nc -lk 127.0.0.1 "$p" > "$2" 2>/dev/null &
    fi
    l=$!
    sleep 0.3
    listeners="$(lsof -t -nP -iTCP:"$p" -sTCP:LISTEN 2>/dev/null | sort -u)"
    if kill -0 "$l" 2>/dev/null && [ "$listeners" = "$l" ]; then held=$p; nc_pids="$nc_pids $l"; return 0; fi
    kill "$l" 2>/dev/null || true
    if [ "$(printf '%s\n' "$listeners" | wc -l)" -gt 1 ]; then sleep "0.$(( $$ % 9 + 1 ))"; fi
  done
  return 1
}
stop_listeners() {
  for p in $nc_pids; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done
  nc_pids=""
}
impostor_token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
listen_free "" "$work/impostor.log" || fail "no port of $ports is free for the impostor"
impostor=$held
printf 'stride-term %s %s 1 %s\n' "$proto" "$impostor" "$impostor_token" > "$session"
chmod 600 "$session"
start_window
direct "view" "13"
[ "$answer" = "applied||" ] || fail "with the flag on a directive for view 13 closed '$answer'"
await "the window's focus row beside the opened panel" "SELECT 1 FROM viz_focus"
waited=0
until helper_running && [ -s "$session" ] && [ "$(session_port)" != "$impostor" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 60 ] || fail "no helper of the window's own started beside the impostor on $impostor"
  sleep 0.5
done
# what the program on a port heard, as the kinds of its frames: hellos (1)
# and nothing else, so no token and no keystroke
only_hellos() {
  kinds="$("$client" kinds < "$1" | sort -u)"
  [ "$kinds" = 1 ]
}
only_hellos "$work/impostor.log" || fail "the program on the port was not sent a hello alone: kinds $(printf '%s' "$kinds" | tr '\n' ' ')"
if grep -q "$impostor_token" "$work/impostor.log"; then
  fail "the window sent the program on the port a token"
fi
grid || fail "the window's own helper on $(session_port) refused the session file's token"
ok "an impostor on 127.0.0.1:$impostor hears the challenge and no token, and the window's helper starts on $(session_port)"
capture "coach-terminal-impostor"
stop_window
stop_listeners
waited=0
while helper_running || [ -e "$session" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 40 ] || fail "the helper beside the impostor did not exit once the window was gone"
  sleep 0.5
done

# ── the port the helper is pinned to held ───────────────────────────────────
# STRIDE_TERM_PORT, set where the window starts, pins the helper to one of
# the window's ports. With a program on that port answering every hello as
# a protocol-1 helper answers one in another protocol (a refusal naming its
# version), the helper cannot bind, no holder hears a token, no helper runs,
# and the panel says why. Only the pinned port is held, so a run of this
# suite beside this one still finds its own.
# the refusal: its length, its kind (65), protocol 1, then its sentence
older_reply='\040\000\000\000\101\001\000stride-term speaks protocol 1'
listen_free "while :; do printf '$older_reply'; sleep 0.2; done" "$work/older.log" || fail "no port of $ports is free for the older helper"
term_port=$held
start_window
direct "view" "13"
[ "$answer" = "applied||" ] || fail "with the pinned port held a directive for view 13 closed '$answer'"
sleep 6
helper_running && fail "a helper runs although the port it was pinned to, $term_port, was held"
[ ! -s "$work/older.log" ] || only_hellos "$work/older.log" || fail "the window sent the program holding $term_port more than a hello"
ok "with the port STRIDE_TERM_PORT pins it to held, the helper does not start and the holder hears no token"
capture "coach-terminal-port-held"
stop_window
term_port=""
stop_listeners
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
case "$2" in
list)
b 'ls --color'
ls --color -F
b 'git log --color --graph --decorate'
git --no-pager log --color --graph --decorate --oneline
;;
glyphs)
b 'box drawing'
printf '┌──────┬───────┐  ╔══╦══╗  ╭────╮  ┏━━┳━━┓  ┄┄┄ ┅┅┅ ╌╌\n'
printf '│ zone │ hours │  ║ab║cd║  │ ok │  ┃  ┃  ┃  ┆ ┇ ┊ ┋ ╎ ╏\n'
printf '├──────┼───────┤  ╠══╬══╣  ╰────╯  ┣━━╋━━┫  ╱╲╳ ╴╶╵╷\n'
printf '│ easy │  6.5  │  ╚══╩══╝  ╒═╕╓─╖  ┗━━┻━━┛  ┍┑┕┙┎┒┖┚\n'
printf '└──────┴───────┘  ╞══╡╟─╢  ╘═╛╙─╜  ┝┥┠┨┿╂╋ ╪╫ ╬\n'
b 'blocks and shades'
printf '▁▂▃▄▅▆▇█ ▏▎▍▌▋▊▉█ ▀▔▐▕ ░▒▓ ▖▗▘▙▚▛▜▝▞▟\n'
b 'emoji'
printf '📁 a 🧠 b ⚡ c 🔢 d 📊 e 💰 f\n'
printf '❤️ g ☀️ h ⛰️ i ⏱️ j 🏋️ k\n'
;;
colours)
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
;;
esac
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
# past the helper's idle time: the window it serves still runs
sleep 7
helper_running || fail "the helper exited although its window still runs"
grid || fail "the helper refused the session file's token"
cols="$(header_u16 0)"; rows="$(header_u16 2)"
[ "$cols" -ge 40 ] && [ "$cols" -lt 125 ] && [ "$rows" -gt 20 ] || fail "the terminal is ${cols}x${rows}, not the size the panel's grid holds"
ok "the panel started the helper at ${cols}x${rows}, and it stays past its idle time while its window runs"
capture "coach-terminal-prompt"

# the demo in three screens, each short enough for the panel's narrowest
# grid, so none scrolls what it is checked for off the screen
shown() {
  type_text "clear; sh $work/show.sh $demo $1
" || fail "the helper refused the typed command"
  sleep 3
  grid >/dev/null
  grid_text > "$work/screen.txt"
  # the rows joined, so a line the grid wrapped reads whole
  tr -d '\n' < "$work/screen.txt" > "$work/joined.txt"
  shift
  for want in "$@"; do
    grep -qF -- "$want" "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "the screen lacks '$want'"; }
  done
}
shown list 'ls --color' 'notes.txt' 'run.sh*' 'git log --color' 'merge the interval week'
# each wide emoji two cells, each one-cell emoji one, and every letter
# after it in its column; the grid's text reads a code point by its lowest
# byte, which for 🔢 (U+1F522) is a quote and for ❤ (U+2764) a d
shown glyphs 'box drawing' 'blocks and shades' '.. a .. b .. c ". d .. e .. f' 'd g . h . i . j . k'
shown colours 'col15' 'not in the font'
ok "the shell's output is on the screen the helper holds"
capture "coach-terminal-colour"
stop_window

# ── typing, paste and resize through the window ─────────────────────────────
# The window types into the shell from scripted keys and text, with the
# panel open (the window's own table) and the keyboard moved to the coach
# by Ctrl+Tab. The cycles are spaced so each line reaches the shell before
# the next: text typed before the terminal is live waits for it. Text is at
# most 30 characters a cycle, under the host's 32 a cycle.
q "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '1'), ('coach_split', '0.625');"
# a script that sets bracketed paste, reads two lines and says whether the
# paste arrived framed
cat > "$work/bracket.sh" <<'EOF2'
e=$(printf '\033')
printf '%s[?2004h' "$e"
IFS= read -r a; IFS= read -r b
printf '%s[?2004l' "$e"
case "$a" in "$e[200~"*) ;; *) echo bracketed-missing; exit 0 ;; esac
case "$b" in *"$e[201~") echo bracketed-ok ;; *) echo bracketed-missing ;; esac
EOF2
# text as --host-text entries from a cycle on: 30 characters a cycle
text_at() {
  printf '%s' "$2" | awk -v c="$1" '{ n = 0; while (length($0) > 0) { printf "%s%d:%s", (n ? "," : ""), c + n, substr($0, 1, 30); $0 = substr($0, 31); n++ } }'
}
[ -z "$(printf '%s' "$work" | tr -d -c ',:')" ] || fail "the work directory's path holds a comma or colon, which --host-text cannot carry"
printf 'echo pasted-one\necho pasted-two' > "$launch/paste.txt"
enter=257; left=263; backspace=259; ctrl_tab="341+258"; ctrl_c="341+67"
# cycle numbers past $o, the cycle Ctrl+Tab moves the keyboard to the
# coach, which comes once the window's first load has landed: that load
# sets the panel's state from the window's own table
o=150
at() { echo $((o + $1)); }
held=""; c=$(at 680); while [ "$c" -lt "$(at 740)" ]; do held="$held,$c:$backspace"; c=$((c + 1)); done
keys="$o:$ctrl_tab,$(at 50):$enter~,$(at 100):$enter~,$(at 140):$left~,$(at 230):$backspace~,$(at 260):$enter~,$(at 330):$enter~,$(at 540):$ctrl_c,$(at 610):$enter~$held,$(at 770):$enter~,$(at 810):$paste_keys,$(at 840):$enter~,$(at 910):$enter~,$(at 1040):$paste_keys,$(at 1070):$enter~,$(at 1140):$enter~"
text="$(text_at "$(at 30)" clear),$(text_at "$(at 70)" 'echo typed-é-中'),$(text_at "$(at 110)" 'echo helo'),$(text_at "$(at 170)" l),$(text_at "$(at 200)" X),$(text_at "$(at 300)" 'sleep 30 && echo slept'),$(text_at "$(at 580)" 'echo after-interrupt'),$(text_at "$(at 650)" 'echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),$(text_at "$(at 880)" "sh $work/bracket.sh"),$(text_at "$(at 1110)" 'echo all-typed')"
# This window launches a helper of its own: the last window's has exited.
waited=0
while helper_running || [ -e "$session" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 40 ] || fail "the last window's helper still runs 20 s after it ended"
  sleep 0.5
done
start_scripted "$keys" "$text"
# A window whose frames stop for longer than the helper's idle time, as
# they do while the system naps the window or the machine sleeps, keeps
# its helper: the window is stopped outright for 8 s, and this suite
# sends the helper nothing meanwhile. The keys are typed on the window's
# cycles, which stop with it, so what it types after the pause reaches
# the shell only through a terminal still live.
waited=0
until [ -s "$session" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 60 ] || fail "no session file within 30 s of the typing window's start"
  sleep 0.5
done
paused_helper="$(cut -d' ' -f4 "$session")"
kill -STOP "$pid"
sleep 8
kill -0 "$paused_helper" 2>/dev/null || { kill -CONT "$pid"; fail "the helper exited while its window was stopped for 8 s"; }
kill -CONT "$pid"
waited=0
until grep -qx 'all-typed' "$work/screen.txt" 2>/dev/null; do
  waited=$((waited + 1)); [ "$waited" -lt 300 ] || { cat "$work/screen.txt" >&2; fail "the typed lines did not reach the shell within 150 s"; }
  kill -0 "$pid" 2>/dev/null || fail "the window ended while typing"
  sleep 0.5
  grid >/dev/null && grid_text | sed 's/\.*$//' > "$work/screen.txt"
done
helper_pid="$(cut -d' ' -f4 "$session")"
[ "$helper_pid" = "$paused_helper" ] || fail "the window typed through a new helper, $helper_pid, rather than the one it had before its pause, $paused_helper"
ok "a window stopped for 8 s, past the helper's idle time, keeps its helper and types through it afterwards"
# the screen's code points, one per cell, to find what the text grid
# shows as dots
od -An -v -tu1 -j"$header_len" "$work/grid.bin" | tr -s ' \n' '\n' | sed '/^$/d' | awk '{ i = (NR - 1) % 13; if (i < 4) cp += $1 * 256 ^ i; if (i == 3) { print cp; cp = 0 } }' > "$work/codepoints.txt"
grep -qx 233 "$work/codepoints.txt" && grep -qx 20013 "$work/codepoints.txt" && grep -q '^typed-' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "the typed é and 中 did not reach the screen"; }
ok "typed text reaches the shell, é and 中 included"
grep -qx 'hello' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "Left, a typed letter and Backspace did not edit 'echo helo' into 'echo hello'"; }
ok "Left, typing and Backspace edit the line"
grep -qx 'after-interrupt' "$work/screen.txt" && ! grep -qx 'slept' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "Ctrl+C did not interrupt sleep"; }
ok "Ctrl+C interrupts the running program"
left_a="$(grep -x 'a*' "$work/screen.txt" | awk '{ print length($0) }' | head -n 1)"
[ -n "$left_a" ] && [ "$left_a" -ge 1 ] && [ "$left_a" -le 52 ] || { cat "$work/screen.txt" >&2; fail "a held Backspace did not repeat: ${left_a:-no} a's of 55 left"; }
ok "a held Backspace repeats: $((55 - left_a)) of 55 a's deleted"
grep -qx 'pasted-one' "$work/screen.txt" && grep -qx 'pasted-two' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "the pasted lines did not run"; }
ok "a two-line paste runs as typed lines when the shell has not asked for bracketed paste"
grep -qx 'bracketed-ok' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "a paste into a program that set bracketed paste was not framed"; }
ok "a paste is framed when the program has set bracketed paste"
capture "coach-terminal-typed"
cols1="$(header_u16 0)"; rows1="$(header_u16 2)"
stop_window

# the window reopens with the divider dragged to the coach's minimum, a
# split that gives the coach less room at every window size, and reuses
# the running helper, which it resizes to the panel's new grid; the
# shell's own terminal reports the new size
q "UPDATE viz_state SET value = '1.000' WHERE key = 'coach_split';"
start_scripted "$o:$ctrl_tab,$(at 70):$enter~,$(at 130):$enter~" "$(text_at "$(at 40)" 'stty size'),$(text_at "$(at 100)" 'echo resized')"
waited=0
until grep -qx 'resized' "$work/screen.txt" 2>/dev/null; do
  waited=$((waited + 1)); [ "$waited" -lt 120 ] || { cat "$work/screen.txt" >&2; fail "the window did not type after reopening within 60 s"; }
  kill -0 "$pid" 2>/dev/null || fail "the window ended after reopening"
  sleep 0.5
  grid >/dev/null && grid_text | sed 's/\.*$//' > "$work/screen.txt"
done
[ "$(cut -d' ' -f4 "$session")" = "$helper_pid" ] || fail "the reopened window started a new helper, so no resize was made"
cols2="$(header_u16 0)"; rows2="$(header_u16 2)"
[ "$cols2" -lt "$cols1" ] || fail "the terminal is ${cols2} columns with the coach at its minimum, as at the split before (${cols1})"
grep -qx "$rows2 $cols2" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "stty size does not report the panel's ${rows2}x${cols2}"; }
ok "a narrower panel resizes the terminal from ${cols1}x${rows1} to ${cols2}x${rows2}, and stty size reports it"
capture "coach-terminal-resized"
stop_window

# ── the mouse through the window ────────────────────────────────────────────
# A program on the coach's terminal that turns mouse reporting on hears the
# window's clicks and wheel at the pointer's cell. roc-ray's headless host
# scripts keys and text but not the mouse, so the window's `--pointer`
# script moves the pointer over the coach's grid on the cycles it names,
# by cell (0 is the margin before the first). mouse.sh turns reporting on
# in SGR's form or X10's, reads until a `q`, and prints each report it read
# on a line of its own with its ESC dropped.
cat > "$work/mouse.sh" <<'EOF2'
e=$(printf '\033')
printf '%s[?1000h' "$e"
[ "$1" = sgr ] && printf '%s[?1006h' "$e"
old=$(stty -g)
stty raw -echo
s=""
while :; do
  c=$(dd bs=1 count=1 2>/dev/null)
  [ "$c" = q ] && break
  s="$s$c"
done
stty "$old"
printf '%s[?1006l%s[?1000l' "$e" "$e"
printf '%s\n' "$s" | tr '\033' '\n' | sed '/^$/d' | sed "s/^/got-$1:/"
echo "mouse-$1-done"
EOF2
# The shell, which asks for no reports, hears nothing of a click between
# two halves of a typed line. mouse.sh in SGR's form, started with the
# keyboard then moved back to the views, hears: a click that moves the
# keyboard to the coach, press and release; nothing of a press on the
# header, nor of one in the margin beside the grid that moves onto it
# before its release; a press on the grid whose release comes off it, at
# the nearest cell; and a turn of the wheel by three notches as three
# reports. Its closing q is typed after the click, so it reaches the coach
# only because the click moved the keyboard there. mouse.sh in X10's form
# hears a click as press and release, the release as button 3.
mkeys="$o:$ctrl_tab,$(at 50):$enter~,$(at 160):$enter~,$(at 240):$enter~,$(at 300):$ctrl_tab,$(at 680):$enter~"
mtext="$(text_at "$(at 30)" clear),$(text_at "$(at 80)" 'echo'),$(text_at "$(at 130)" ' clean'),$(text_at "$(at 200)" "sh $work/mouse.sh sgr"),$(text_at "$(at 560)" q),$(text_at "$(at 640)" "sh $work/mouse.sh x10"),$(text_at "$(at 840)" q)"
mpointer="$(at 100):5.3+,$(at 102):5.3,$(at 360):5.3+,$(at 362):5.3,$(at 390):5.0+,$(at 392):5.0,$(at 420):0.5+,$(at 422):5.5+,$(at 424):5.5,$(at 450):7.2+,$(at 452):0.0+,$(at 454):0.0,$(at 480):5.3w-3,$(at 481):5.3,$(at 780):5.3+,$(at 782):5.3"
start_scripted "$mkeys" "$mtext" "$mpointer"
waited=0
until grep -qx 'mouse-x10-done' "$work/screen.txt" 2>/dev/null; do
  waited=$((waited + 1)); [ "$waited" -lt 120 ] || { cat "$work/screen.txt" >&2; fail "mouse.sh did not finish both runs within 60 s"; }
  kill -0 "$pid" 2>/dev/null || fail "the window ended while clicking"
  sleep 0.5
  grid >/dev/null && grid_text | sed 's/\.*$//' > "$work/screen.txt"
done
grep -qx 'clean' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "a click at the shell's prompt, which asks for no mouse reports, reached the shell"; }
ok "a click reaches nothing while the program has asked for no mouse reports"
got_sgr="$(grep '^got-sgr:' "$work/screen.txt" | tr '\n' ' ')"
want_sgr="got-sgr:[<0;5;3M got-sgr:[<0;5;3m got-sgr:[<0;7;2M got-sgr:[<0;1;1m got-sgr:[<65;5;3M got-sgr:[<65;5;3M got-sgr:[<65;5;3M "
[ "$got_sgr" = "$want_sgr" ] || { cat "$work/screen.txt" >&2; fail "mouse.sh in SGR's form heard '$got_sgr', not '$want_sgr'"; }
ok "a program in SGR's form hears a click that moves the keyboard to the coach, a release off the grid at the nearest cell and three notches as three reports, and nothing of presses on the header or in the margin"
got_x10="$(grep '^got-x10:' "$work/screen.txt" | tr '\n' '|')"
[ "$got_x10" = "got-x10:[M %#|got-x10:[M#%#|" ] || { cat "$work/screen.txt" >&2; fail "mouse.sh in X10's form heard '$got_x10'"; }
ok "a program in X10's form hears a click as a press and a release of button 3"
capture "coach-terminal-clicked"

stop_window
waited=0
while helper_running || [ -e "$session" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 24 ] || fail "the helper still runs 12 s after the window ended"
  sleep 0.5
done
ok "the helper exits and removes its session file once the window is gone"

# ── the coach's agent ────────────────────────────────────────────────────────
# The window runs Claude Code, Codex or Antigravity found on its PATH.
# These runs give it a PATH of the system's own directories and this
# suite's, holding stand-in agents and never the real ones, so no AI
# program runs and nothing reaches the network. A stand-in reports where it
# started and with what; given a prompt, it runs stride's doctor and
# summary as the first prompt asks and greets, and given none, it says so,
# runs nothing and waits; either way it echoes what it is typed. The
# launch directory holds the stride plugin as a checkout does, so the
# window hands Claude Code the plugin and names the skill's file in the
# first prompt.
agents="$work/agents"; mkdir -p "$agents" "$launch/skills/stride" "$launch/.claude-plugin"
command cp -Rf "$repo_root/skills/stride/." "$launch/skills/stride/"
command cp -f "$repo_root/.claude-plugin/plugin.json" "$launch/.claude-plugin/plugin.json"
cat > "$work/stand-in" <<'EOF2'
#!/bin/sh
me="$(basename "$0")"
echo "stand-in $me started"
# the grant the window wrote for this agent: Claude Code's permission file,
# which --settings names in the coach folder, and Codex's rules there
prev=""; settings=""
for a do [ "$prev" = --settings ] && settings="$a"; prev="$a"; done
if [ -n "$settings" ] && [ "$(cd "$(dirname "$settings")" 2>/dev/null && pwd -P)" = "$(cd "$HOME/.stride/coach/.claude" 2>/dev/null && pwd -P)" ] && grep -qF '"Bash(stride *)"' "$settings" && grep -qF '"Bash(stride auth *)"' "$settings" && grep -qF '"Bash(stride --json config set strava_client_secret *)"' "$settings"; then echo "grant: the permission file"; fi
if [ -n "$settings" ] && grep -qF "\"$HOME/.stride\"" "$settings" && grep -qF "\"allowWrite\"" "$settings" && grep -qF "\"Read(/$STAND_IN_LAUNCH/**)\"" "$settings"; then echo "grant: sandbox and reads"; fi
case " $* " in *" --add-dir "*) echo "add-dir: given" ;; *) echo "add-dir: none" ;; esac
rules="$HOME/.stride/coach/.codex/rules/stride.rules"
if [ "$me" = codex ] && [ -f "$rules" ] && grep -qF 'pattern = ["stride"],' "$rules" && grep -qF 'decision = "allow",' "$rules" && grep -qF 'pattern = ["stride", ["auth", "setup"]],' "$rules" && grep -qF 'decision = "prompt",' "$rules"; then echo "grant: the coach rules"; fi
[ "$(pwd -P)" = "$(cd "$HOME/.stride/coach" && pwd -P)" ] && echo "cwd: the coach directory"
# the resumes, as each agent spells its own: Claude Code's --continue
# refuses when it has no conversation, Codex's resume --last and
# Antigravity's --continue start a new one; Antigravity takes its prompt by
# -i. The stand-in keeps its record of a conversation in the home, as the
# real agents keep theirs outside the coach directory. A prompt is the
# argument that follows the resume flags and -i when it is not a flag
# itself; a resumed start is to carry none.
mode=fresh
if [ "${1:-}" = --continue ]; then mode=continue; shift
elif [ "${1:-}" = resume ] && [ "${2:-}" = --last ]; then mode=last; shift 2
fi
if [ "${1:-}" = -i ]; then echo "prompt: by -i"; shift; fi
record="$HOME/.stand-in-$me-conversation"
if [ "$mode" = fresh ] || [ ! -e "$record" ]; then
  [ "$mode" = continue ] && [ "$me" = claude ] && { echo "No conversation found to continue"; exit 1; }
  echo "conversation: new"
  : > "$record"
else
  echo "conversation: resumed by $mode"
fi
prompt=""
case "${1:-}" in -*|'') echo "prompt: none" ;; *) prompt="$1"; shift ;; esac
case "$prompt" in *'Stride was updated'*) echo "prompt: update" ;; esac
case "$prompt" in *'`stride doctor --json`'*'`stride summary --json`'*) echo "prompt: doctor and summary" ;; esac
skill="$(printf '%s' "$prompt" | sed -n 's|.*instructions are in \(/.*/skills/stride/SKILL\.md\)[.,].*|\1|p')"
if [ -n "$skill" ] && [ -f "$skill" ] && [ "$(cd "$(dirname "$skill")/../.." && pwd -P)" = "$STAND_IN_LAUNCH" ]; then echo "prompt: the skill's file"; fi
if [ "${1:-}" = --plugin-dir ] && [ -f "$2/skills/stride/SKILL.md" ] && [ "$(cd "$2" && pwd -P)" = "$STAND_IN_LAUNCH" ]; then echo "plugin: the checkout's root"; fi
seeded="$(cd "$HOME/.stride/plugin" 2>/dev/null && pwd -P)"
if [ -n "$seeded" ] && [ -n "$skill" ] && [ -f "$skill" ] && [ "$(cd "$(dirname "$skill")/../.." && pwd -P)" = "$seeded" ]; then echo "prompt: the seeded skill's file"; fi
if [ -n "$seeded" ] && [ "${1:-}" = --plugin-dir ] && [ -f "$2/skills/stride/SKILL.md" ] && [ "$(cd "$2" && pwd -P)" = "$seeded" ]; then echo "plugin: the seeded copy"; fi
[ -n "${STAND_IN_FAIL:-}" ] && { echo "stand-in $me cannot start"; exit "$STAND_IN_FAIL"; }
# what a command answered: data, or its error's code
answered() { out="$(stride "$@" --json 2>/dev/null || true)"; case "$out" in *'"data":'*) echo data ;; *) printf '%s' "$out" | sed -n 's/.*"code":"\([a-z_]*\)".*/\1/p' ;; esac; }
# what a stride command run now says of the instructions: the notice
# naming the skill's file the window hands the coach, or none
noticed() {
  out="$(stride doctor --json 2>/dev/null || true)"
  said="$(printf '%s' "$out" | sed -n 's|.*"notice":"[^"]*read \(/[^ ]*/skills/stride/SKILL\.md\) again.*|\1|p')"
  if [ -n "$said" ] && [ -f "$said" ]; then echo "notice: the skill's file"; else echo "notice: none"; fi
}
case "$prompt" in
  '') noticed; echo "coach-waiting from $me" ;;
  *'Stride was updated'*) echo "coach-updated from $me" ;;
  *) echo "coach-greeting from $me: doctor answered $(answered doctor), summary answered $(answered summary)" ;;
esac
while IFS= read -r line; do echo "heard: $line"; done
EOF2
chmod +x "$work/stand-in"
winpath="$agents:$bin:/usr/bin:/bin:/usr/sbin:/sbin"
for real in claude codex agy; do
  if PATH="$winpath" command -v "$real" >/dev/null 2>&1; then
    echo "viz-term: a $real sits in the system's directories, so these runs would start it; they stop here" >&2
    exit 2
  fi
done
STAND_IN_LAUNCH="$(cd "$launch" && pwd -P)"; export STAND_IN_LAUNCH

# waits up to 30 s for the helper to exit and remove its session file
await_gone() {
  waited=0
  while helper_running || [ -e "$session" ]; do
    waited=$((waited + 1)); [ "$waited" -lt 60 ] || fail "the helper still runs 30 s after the window ended ($1)"
    sleep 0.5
  done
}
# waits up to 30 s for the screen the helper holds to show some text, which
# may wrap across rows, leaving the screen in $work/screen.txt, a line per
# row, and in $work/joined.txt, its rows joined
await_screen() {
  waited=0
  until [ -s "$session" ] && grid && grid_text | sed 's/\.*$//' > "$work/screen.txt" && grid_text | tr -d '\n' > "$work/joined.txt" && grep -qF -- "$1" "$work/joined.txt"; do
    waited=$((waited + 1)); [ "$waited" -lt 60 ] || { cat "$work/screen.txt" >&2 2>/dev/null; fail "the screen did not show '$1' within 30 s"; }
    kill -0 "$pid" 2>/dev/null || fail "the window ended while waiting for '$1'"
    sleep 0.5
  done
}
open_panel() {
  start_window
  direct "view" "13"
  [ "$answer" = "applied||" ] || fail "a directive for view 13 closed '$answer' ($1)"
}
# A resumed start carries no prompt: the stand-in, named by the first
# argument, reports none and the other reports the rest name, and it runs
# neither doctor nor summary for a greeting, greets no one, is sent no
# update message, and the stride command it runs carries no notice.
assert_quiet() {
  label="$1"; shift
  for want in "$@" 'prompt: none' 'notice: none'; do
    grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "$label did not report '$want'"; }
  done
  ! grep -qxF 'prompt: doctor and summary' "$work/screen.txt" && ! grep -qxF 'prompt: update' "$work/screen.txt" && ! grep -qF 'coach-greeting' "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "$label was sent a prompt"; }
}
# A resume after an update is sent nothing either, and the stride command
# the agent runs carries the notice naming the skill's file: the stand-in,
# named by the first argument, reports no prompt and the notice, and the
# other reports the rest name.
assert_noticed() {
  label="$1"; shift
  for want in "$@" 'prompt: none' "notice: the skill's file"; do
    grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "$label did not report '$want'"; }
  done
  ! grep -qxF 'prompt: doctor and summary' "$work/screen.txt" && ! grep -qxF 'prompt: update' "$work/screen.txt" && ! grep -qF 'coach-greeting' "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "$label was sent a prompt"; }
}
# Moves the notice standing for the agent named by the first argument to
# when its time is over, as an athlete who asks again the next day finds
# it, and leaves its mark in $notice_mark.
age_notice() {
  p="$home/.stride/coach/.started-$1.notice"
  [ -s "$p" ] || fail "no notice stands for $1 ($p)"
  notice_mark="$(head -n 1 "$p")"
  printf '%s\n0\n' "$notice_mark" > "$p"
}
# The marker of the agent named by the first argument holds the mark the
# notice stood for, and no notice stands.
assert_read() {
  p="$home/.stride/coach/.started-$1"
  [ "$(cat "$p")" = "$notice_mark" ] && [ ! -e "$p.notice" ] || fail "$1's marker does not hold the mark its notice stood for, or a notice still stands"
}
# Changes a reference file of the skill the window hands the coach, as a
# release that rewrote the instructions would, so its mark moves.
update_skill() {
  printf '\nA line a newer release added (%s).\n' "$1" >> "$launch/skills/stride/references/window.md"
}

# an agent named and missing: the panel says how to install it or choose
# another, and nothing starts
st config set coach_agent codex >/dev/null
open_panel "codex named and missing"
sleep 4
[ ! -e "$session" ] && ! helper_running || fail "a helper started for a coach that is not installed"
ok "a coach named but not installed starts nothing"
capture "coach-agent-missing"
stop_window

# no setting and no agent: the shell, saying how to install one
st config unset coach_agent >/dev/null
open_panel "no agent installed"
await_screen "No Claude Code, Codex or Antigravity is on the PATH"
grep -qF 'coach_agent shell' "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "the shell's note does not say how to keep the shell"; }
ok "with no agent installed the panel runs the shell and says how to install one"
capture "coach-agent-none"
stop_window
await_gone "no agent installed"

# no setting and Claude Code installed: it starts in the coach directory
# with the plugin and the first prompt, reads doctor and summary, greets,
# and hears what is typed to it
ln -s "$work/stand-in" "$agents/claude"
open_panel "claude installed"
await_screen "coach-greeting from claude: doctor answered data, summary answered"
for want in 'stand-in claude started' 'cwd: the coach directory' 'prompt: doctor and summary' "prompt: the skill's file" "plugin: the checkout's root" 'grant: the permission file' 'grant: sandbox and reads' 'add-dir: none'; do
  grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "the stand-in for claude did not report '$want'"; }
done
type_text "how is my week
" || fail "the helper refused input for the coach"
await_screen "heard: how is my week"
ok "Claude Code starts in the coach directory with the plugin and the first prompt and no --add-dir, its settings giving the sandbox the stride folder and reading the plugin, greets from doctor and summary, and hears the athlete"
capture "coach-agent-claude"
grep -qxF 'conversation: new' "$work/screen.txt" && ! grep -qxF 'prompt: none' "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "Claude Code's first start in the coach directory did not begin a new conversation with the first prompt"; }
[ -e "$home/.stride/coach/.started-claude" ] || fail "Claude Code's first start left no marker in the coach directory"
stop_window
await_gone "claude installed"

# the next start in the same coach directory resumes the last conversation
# with --continue, the plugin and the permission file and no prompt, so it
# waits for what the athlete types next
open_panel "claude resumed"
await_screen "coach-waiting from claude"
assert_quiet "the stand-in for claude, started again," 'conversation: resumed by continue' "plugin: the checkout's root" 'grant: the permission file'
type_text "where were we
" || fail "the helper refused input for the resumed coach"
await_screen "heard: where were we"
ok "Claude Code started again in the coach directory resumes its last conversation, sends it nothing and hears the athlete"
capture "coach-agent-claude-resumed"
stop_window
await_gone "claude resumed"

# A marker an older window left empty names no skill the conversation
# read, so the next resume is sent nothing and the stride command the
# agent runs carries the notice; reopened again within the notice's time,
# it still does; once that time is over, the next command writes the mark
# to the marker and carries none. Then the instructions change, as after an
# update, and the same holds again.
: > "$home/.stride/coach/.started-claude"
open_panel "claude after an empty marker"
await_screen "coach-waiting from claude"
assert_noticed "the stand-in for claude, resumed over an empty marker," 'conversation: resumed by continue' "plugin: the checkout's root" 'grant: the permission file'
stop_window
await_gone "claude after an empty marker"
open_panel "claude reopened before the notice's time is over"
await_screen "coach-waiting from claude"
assert_noticed "the stand-in for claude, reopened before the notice's time is over," 'conversation: resumed by continue'
stop_window
await_gone "claude reopened before the notice's time is over"
age_notice claude
open_panel "claude after the notice's time"
await_screen "coach-waiting from claude"
assert_quiet "the stand-in for claude, resumed after the notice's time," 'conversation: resumed by continue'
assert_read claude
stop_window
await_gone "claude after the notice's time"
update_skill claude
open_panel "claude after an update"
await_screen "coach-waiting from claude"
assert_noticed "the stand-in for claude, resumed after an update," 'conversation: resumed by continue' "plugin: the checkout's root" 'grant: the permission file'
capture "coach-agent-claude-noticed"
stop_window
await_gone "claude after an update"
age_notice claude
open_panel "claude after the update's notice"
await_screen "coach-waiting from claude"
assert_quiet "the stand-in for claude, resumed after the update's notice," 'conversation: resumed by continue'
assert_read claude
ok "Claude Code resumed over an empty marker or after an update is sent nothing, its stride commands carry the notice until its time is over, and then none"
stop_window
await_gone "claude after the update's notice"

# A helper lost under a live window, killed here: hiding the panel and
# showing it again (Ctrl+` twice, on cycles past the kill) starts a new
# helper, where Claude Code resumes its last conversation. The panel opens
# at launch from the window's own table, with the keyboard on the views.
q "INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '1');"
start_scripted "900:341+96,930:341+96" "99999:x"
await_screen "coach-waiting from claude"
lost_helper="$(cut -d' ' -f4 "$session")"
[ "$(q "SELECT pane FROM viz_focus")" = views ] || fail "the panel was hidden before its helper was killed; the toggles' cycles came too soon"
kill -9 "$lost_helper"
waited=0
until [ -s "$session" ] && [ "$(cut -d' ' -f4 "$session")" != "$lost_helper" ] && helper_running; do
  waited=$((waited + 1)); [ "$waited" -lt 120 ] || fail "hiding and showing the panel did not start a new helper within 60 s of the last one's loss"
  kill -0 "$pid" 2>/dev/null || fail "the window ended while its helper was lost"
  sleep 0.5
done
await_screen "coach-waiting from claude"
assert_quiet "the helper started after a loss" 'conversation: resumed by continue'
ok "a helper killed under the window comes back when the panel is hidden and shown, and Claude Code resumes its last conversation"
capture "coach-agent-claude-recovered"
stop_window
await_gone "claude recovered"

# a resume Claude Code refuses, having no conversation there, starts a new
# one with the first prompt, so the athlete is greeted, and the terminal
# says why
rm -f "$home/.stand-in-claude-conversation"
open_panel "claude with nothing to resume"
await_screen "coach-greeting from claude: doctor answered data, summary answered"
for want in 'No conversation found to continue' 'conversation: new' 'prompt: doctor and summary'; do
  grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "a refused resume did not report '$want'"; }
done
grep -qF 'claude code could not resume a conversation here (it ended with code 1), so a new one starts.' "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "a refused resume does not say a new conversation starts, and why"; }
ok "a resume Claude Code refuses starts a new conversation and says why"
capture "coach-agent-claude-fallback"
stop_window
await_gone "claude with nothing to resume"

# A window launched outside a checkout hands Claude Code the plugin a
# package's launcher seeds under the athlete's directory, by --plugin-dir,
# and names that copy's skill in the first prompt; with resuming off the
# start is a fresh one, so the prompt shows
mv "$launch/.claude-plugin" "$launch/.claude-plugin.off"
mkdir -p "$home/.stride/plugin/.claude-plugin" "$home/.stride/plugin/skills"
command cp -f "$repo_root/.claude-plugin/plugin.json" "$home/.stride/plugin/.claude-plugin/plugin.json"
command cp -Rf "$repo_root/skills/stride" "$home/.stride/plugin/skills/"
st config set coach_resume off >/dev/null
open_panel "claude with the seeded plugin"
await_screen "coach-greeting from claude: doctor answered data, summary answered"
for want in 'plugin: the seeded copy' "prompt: the seeded skill's file"; do
  grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "Claude Code, started outside a checkout, did not report '$want'"; }
done
grep -qxF "plugin: the checkout's root" "$work/screen.txt" && fail "a window launched outside a checkout handed Claude Code the checkout's plugin"
ok "a window launched outside a checkout hands Claude Code the plugin seeded under the athlete's directory and names its skill"
capture "coach-agent-claude-seeded"
stop_window
await_gone "claude with the seeded plugin"
st config unset coach_resume >/dev/null
mv "$launch/.claude-plugin.off" "$launch/.claude-plugin"
rm -rf "$home/.stride/plugin"

# coach_resume off starts a new conversation although one is there
st config set coach_resume off >/dev/null
open_panel "claude with resuming off"
await_screen "coach-greeting from claude: doctor answered data, summary answered"
grep -qxF 'conversation: new' "$work/screen.txt" && ! grep -qxF 'prompt: none' "$work/screen.txt" && ! grep -qF 'could not resume' "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "with coach_resume off Claude Code did not start a new conversation with the first prompt"; }
ok "with coach_resume off Claude Code starts a new conversation"
st config unset coach_resume >/dev/null
claude_helper="$(cut -d' ' -f4 "$session")"
stop_window

# Codex, chosen while both are installed and opened at once, while the
# helper running Claude Code still waits out its idle time: that helper is
# left to exit and a new one runs Codex, so the panel never shows one
# program under the other's name. The first prompt names the skill's
# file, and Codex is given no plugin flag.
ln -s "$work/stand-in" "$agents/codex"
st config set coach_agent codex >/dev/null
open_panel "codex chosen"
# the window waits for the old helper to exit, and this suite sends that
# helper nothing meanwhile, or its requests would keep it running
waited=0
until [ -s "$session" ] && [ "$(cut -d' ' -f4 "$session")" != "$claude_helper" ]; do
  waited=$((waited + 1)); [ "$waited" -lt 60 ] || fail "no helper for Codex replaced the one running Claude Code within 30 s"
  kill -0 "$pid" 2>/dev/null || fail "the window ended while replacing the helper"
  sleep 0.5
done
await_screen "coach-greeting from codex: doctor answered data, summary answered"
for want in 'stand-in codex started' 'cwd: the coach directory' 'conversation: new' 'prompt: doctor and summary' "prompt: the skill's file" 'grant: the coach rules'; do
  grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "the stand-in for codex did not report '$want'"; }
done
grep -qxF "plugin: the checkout's root" "$work/screen.txt" && fail "codex was given Claude Code's plugin flag"
grep -qxF 'grant: the permission file' "$work/screen.txt" && fail "codex was given Claude Code's permission file"
[ "$(cut -d' ' -f4 "$session")" != "$claude_helper" ] || fail "the window reused the helper running Claude Code for Codex"
ok "Codex, chosen, starts in the coach directory with the first prompt naming the skill's file"
capture "coach-agent-codex"
stop_window
await_gone "codex"

# Codex started again in the coach directory resumes its last session
# with resume --last and no prompt
open_panel "codex resumed"
await_screen "coach-waiting from codex"
assert_quiet "the stand-in for codex, started again," 'conversation: resumed by last' 'grant: the coach rules'
ok "Codex started again in the coach directory resumes its last session and sends it nothing"
capture "coach-agent-codex-resumed"
stop_window
await_gone "codex resumed"

# after an update Codex's next resume is sent nothing, its stride command
# carries the notice, and once its time is over none
update_skill codex
open_panel "codex after an update"
await_screen "coach-waiting from codex"
assert_noticed "the stand-in for codex, resumed after an update," 'conversation: resumed by last' 'grant: the coach rules'
stop_window
await_gone "codex after an update"
age_notice codex
open_panel "codex after the update's notice"
await_screen "coach-waiting from codex"
assert_quiet "the stand-in for codex, resumed after the update's notice," 'conversation: resumed by last'
assert_read codex
ok "Codex resumed after an update is sent nothing, its stride command carries the notice, and once its time is over none"
stop_window
await_gone "codex after the update's notice"

# Antigravity, chosen: it starts in the coach directory with its first
# prompt given by -i, which names the skill's file, and no plugin flag;
# started again it resumes with --continue and no prompt, by -i or
# otherwise
ln -s "$work/stand-in" "$agents/agy"
st config set coach_agent agy >/dev/null
open_panel "agy chosen"
await_screen "coach-greeting from agy: doctor answered data, summary answered"
for want in 'stand-in agy started' 'cwd: the coach directory' 'prompt: by -i' 'conversation: new' 'prompt: doctor and summary' "prompt: the skill's file"; do
  grep -qxF -- "$want" "$work/screen.txt" || { cat "$work/screen.txt" >&2; fail "the stand-in for agy did not report '$want'"; }
done
grep -qxF 'prompt: none' "$work/screen.txt" && fail "Antigravity's first start was given no prompt"
grep -qxF "plugin: the checkout's root" "$work/screen.txt" && fail "agy was given Claude Code's plugin flag"
grep -qE '^grant: ' "$work/screen.txt" && fail "Antigravity was handed a permission grant, which it reads only from the athlete's own settings"
ok "Antigravity, chosen, starts in the coach directory with its first prompt by -i naming the skill's file"
capture "coach-agent-agy"
stop_window
await_gone "agy chosen"
open_panel "agy resumed"
await_screen "coach-waiting from agy"
assert_quiet "the stand-in for agy, started again," 'conversation: resumed by continue'
grep -qxF 'prompt: by -i' "$work/screen.txt" && fail "Antigravity, started again, was given -i"
ok "Antigravity started again in the coach directory resumes its last conversation with --continue and sends it nothing"
capture "coach-agent-agy-resumed"
stop_window
await_gone "agy resumed"

# after an update Antigravity's next resume is sent nothing, not even by
# -i, its stride command carries the notice, and once its time is over none
update_skill agy
open_panel "agy after an update"
await_screen "coach-waiting from agy"
assert_noticed "the stand-in for agy, resumed after an update," 'conversation: resumed by continue'
grep -qxF 'prompt: by -i' "$work/screen.txt" && fail "Antigravity, resumed after an update, was given -i"
stop_window
await_gone "agy after an update"
age_notice agy
open_panel "agy after the update's notice"
await_screen "coach-waiting from agy"
assert_quiet "the stand-in for agy, resumed after the update's notice," 'conversation: resumed by continue'
assert_read agy
ok "Antigravity resumed after an update is sent nothing, its stride command carries the notice, and once its time is over none"
stop_window
await_gone "agy after the update's notice"

# an agent that fails at its first start: the terminal keeps what it
# printed and says how to choose another, and the marker the start wrote
# is removed, so the next start begins a new conversation with the first
# prompt rather than resume one that was never saved
st config set coach_agent claude >/dev/null
rm -f "$home/.stride/coach/.started-claude"
export STAND_IN_FAIL=7
open_panel "claude failing"
await_screen "claude code ended with code 7"
grep -qxF 'stand-in claude cannot start' "$work/screen.txt" && grep -qF 'stride config set coach_agent' "$work/joined.txt" || { cat "$work/screen.txt" >&2; fail "a failed start does not show the agent's words and how to choose another"; }
[ ! -e "$home/.stride/coach/.started-claude" ] || fail "a first start that failed left its marker in the coach directory"
ok "an agent that fails at its first start leaves its words and how to choose another on the panel, and no marker"
capture "coach-agent-failed"
stop_window
unset STAND_IN_FAIL
await_gone "claude failing"

# a setting the window cannot read starts nothing, even with an agent on
# the PATH: a coach_agent row it cannot read as text is not an unset one
q "INSERT OR REPLACE INTO config (key, value) VALUES ('coach_agent', NULL);"
open_panel "coach_agent unreadable"
sleep 4
[ ! -e "$session" ] && ! helper_running || fail "a helper started although the window could not read coach_agent"
ok "a setting the window cannot read starts no coach"
capture "coach-agent-unread"
stop_window
st config unset coach_agent >/dev/null
echo "viz-term: every check passed"
