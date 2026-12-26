#!/bin/sh
# platform-check: every operating-system difference lives in one Platform
# module per app, and nothing else branches on the system.
#
# The engine's differences are in src/cli/Platform.roc, the window's in
# src/viz/Platform.roc, and what both apps share in src/core/Platform.roc;
# stride-term's are in term/src/plat.zig, which picks term/src/posix.zig or
# term/src/windows.zig, in the C library declarations those two read
# (term/src/sys.zig, term/src/win32.zig), and in the keyboard layout readers
# each of them calls (term/src/layout_macos.zig, term/src/layout_windows.zig).
# src/core/WindowsZones.roc is data, CLDR's mapping of Windows zone names,
# which core's Platform reads. Every other .roc file under src/ and every
# other .zig file under term/src/ must not name a system, detect one, or run
# a program only one system has; a match is printed with its file and line
# and the run fails.
#
# What it reads: code lines. A line whose first non-blank characters start a
# comment (`#` in Roc, `//` in Zig) is skipped, so prose may name a system.
# String literals are read, so a message or a script naming a system outside
# a Platform module fails too; such text belongs in Platform.
#
# What it cannot see:
# - a facility only one kind of system has, used with no named alternative:
#   a `sh` call, a /usr/share/zoneinfo path, `stty` or `chmod`, which on a
#   system without it fails or falls back without naming the system;
# - a branch on a value that stands for a system under another name, such
#   as a flag Platform computes and another module reads (the coach
#   terminal's Command keyboard): the gate reads names, not data flow;
# - a trailing comment on a code line, which is read as code;
# - term/build.zig and term/test/, where the build picks each target's
#   libraries and the driver tests each system's helper; tests/, tools/,
#   the workflows and the installers.
#
# Adding a Platform module, or moving a system's facility to a new file,
# means updating `allowed` below on purpose.
set -eu
cd "$(dirname "$0")/.."

allowed="src/core/Platform.roc src/cli/Platform.roc src/viz/Platform.roc src/core/WindowsZones.roc term/src/plat.zig term/src/sys.zig term/src/posix.zig term/src/windows.zig term/src/win32.zig term/src/layout_macos.zig term/src/layout_windows.zig"

# what names, detects or runs one system in Roc: the systems' names and the
# tags Platform gives them, the detection calls, and the programs, paths
# and variables only one system has
roc_pattern='\b(Windows|Darwin|Linux|macOS|MINGW|MSYS|CYGWIN|Mac|Posix|mac|on_mac|is_mac)\b|[Pp]ower[Ss]hell|powershell|uname|USERPROFILE|tzutil|xdg-open|/dev/urandom|"/proc"|\.exe\b|cmd\.exe|System\.target|\.os\(\)|\bwindows!'
# what branches on the system in Zig: the target's tag, or a system's file
zig_pattern='builtin\.os|\.os\.tag|@import\("(sys|posix|windows|win32)\.zig"\)'

# prints `file:line:text` for every code line of $1 matching $2, skipping
# lines whose first non-blank characters are $3, a comment; dies if the
# scan itself breaks, since grep's exit 1 is no match and above it a scan
# that could not read
scan() {
  st=0
  lines=$(grep -nE "$2" "$1") || st=$?
  if [ "$st" -gt 1 ]; then
    echo "platform-check: scanning $1 failed (exit $st), refusing to pass blind" >&2
    exit 1
  fi
  [ -n "$lines" ] || return 0
  code=$(printf '%s\n' "$lines" | grep -vE "^[0-9]+:[[:space:]]*$3" || true)
  [ -z "$code" ] || printf '%s\n' "$code" | sed "s|^|$1:|"
}

# ── self-test: each pattern flags the one branch in its probe, and neither
# a comment naming a system nor plain code ──
probe=$(mktemp "${TMPDIR:-/tmp}/platform-check.XXXXXX")
trap 'rm -f "$probe"' EXIT
printf '%s\n' '	x = if (system == Windows) 1 else 2' '	# Windows, in prose' '	y = Str.trim(s)' >"$probe"
hits=$(scan "$probe" "$roc_pattern" '#')
printf '%s\n' '    const plat = if (builtin.os.tag == .windows) 1 else 2;' '    // builtin.os, in prose' '    const x = 1;' >"$probe"
zhits=$(scan "$probe" "$zig_pattern" '//')
if [ "$(printf '%s\n' "$hits" | grep -c .)" != 1 ] || [ "$(printf '%s\n' "$zhits" | grep -c .)" != 1 ]; then
  echo "platform-check: SELF-TEST FAILED, the patterns no longer flag exactly the one branch in each probe" >&2
  exit 1
fi

fail=0

# every allowed file must exist, so a rename cannot leave an entry that
# excuses nothing
for a in $allowed; do
  [ -f "$a" ] || { echo "platform-check: $a is allowed but does not exist; update the list in tools/platform-check.sh" >&2; fail=1; }
done

is_allowed() { case " $allowed " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

found=$(
  for f in $(find src -name '*.roc' | sort); do
    is_allowed "$f" || scan "$f" "$roc_pattern" '#'
  done
  for f in $(find term/src -name '*.zig' | sort); do
    is_allowed "$f" || scan "$f" "$zig_pattern" '//'
  done
)

if [ -n "$found" ]; then
  echo "platform-check: these lines name or branch on an operating system outside the Platform modules; move the difference into the app's Platform module:" >&2
  printf '%s\n' "$found" >&2
  fail=1
fi

[ "$fail" = 0 ] && echo "platform-check: every operating-system difference is in a Platform module or the helper's system files"
exit "$fail"
