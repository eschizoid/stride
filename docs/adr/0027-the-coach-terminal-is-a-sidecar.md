# 0027. The coach's terminal is a sidecar

Accepted 2026-12-10 (#849, from the spikes on #821). Applies to `stride-term`, the program in `term/` that holds the
coach panel's terminal, and to the window's side of its protocol.

## Context

The coach panel runs the athlete's own Claude Code or Codex inside the window, beside the views (#821). Those programs
are interactive terminal applications: they draw a full-screen interface, ask permission before they act, take slash
commands and log in through their own prompts. Running one needs a pseudo-terminal, a terminal emulator that keeps its
screen state, and a way for the window to draw that screen and type into it.

roc-ray 0.14.0, the platform the window is built on, runs a child only to completion: its one process effect,
`Cmd.run!`, closes the child's standard input and returns its output when the child exits. It has no pseudo-terminal and
no streaming read. #821 measured two ways around that, both on x86_64 macOS.

- **A roc-ray host change** (spike round 1). A patched 0.14.0 host with libghostty-vt linked in and `forkpty` added ran
  a shell on a pseudo-terminal, and the window drew its grid and typed into it. Shipping it needs new `Host.roc`
  functions, regenerated glue, five libc symbols added to roc-ray's macOS interface tree, a ReleaseFast host (a Debug
  host fails at the app's link because ghostty's vendored C is built with UBSan), and either an upstream pull request
  whose acceptance is unknown or a roc-ray fork pinned in this repo. The spike estimated 1.5 to 2 weeks for the facility
  and 1 to 2 weeks of upstream review.
- **A sidecar** (spike round 2). A Zig program owns the pseudo-terminal and libghostty-vt's state and serves them on
  127.0.0.1; the stock, unpatched roc-ray 0.14.0 window starts it with `Cmd.run!`, polls its grid and posts keystrokes
  through its ordinary HTTP effect. Polling every frame held 225 to 229 frames per second against 230.5 with no polling,
  keystroke to echo had a median of 13 ms (8.7 to 21.4 ms over 23 keystrokes, 2 to 5 frames), and `curl` fetched a full
  21 KB grid in 0.5 to 1.3 ms. The helper exited 5.09 s after a simulated crash of the window, leaving neither its shell
  nor its session file.

A third way needs no terminal at all: both CLIs have headless modes that take a prompt and stream their answer as
structured output. The panel would then be a chat client stride draws itself, one per provider's output format, and it
would lose what #821 sets out to keep: the agents' own prompts, slash commands, sessions, permission prompts and login.
#821 lists a custom LLM client among its non-goals.

## Decision

1. **The coach's terminal is a sidecar.** `stride-term` owns one program on a pseudo-terminal (`forkpty`) and that
   program's screen state (libghostty-vt), and serves both on 127.0.0.1 to the window. The window stays on stock
   roc-ray; nothing in this design waits on an upstream change.

2. **The protocol has one source.** Every value the window and the helper must agree on, from the launch arguments and
   routes to the grid layout, the session file's line, the exit codes and the idle time, is defined once, in
   `term/src/protocol.zig`, whose header comment is the protocol's reference. The port is the exception that proves the
   rule: the window's network grant names it in the window's source, the window passes it at launch, and the helper
   keeps no port of its own. A grid colour that is one of the sixteen ANSI colours, or the default foreground or
   background, arrives as that name rather than as RGB, so the window draws it in its own theme.

3. **Versions refuse each other.** The window passes its protocol version at launch and names it on every request; the
   helper names its own on every reply. A mismatch at launch ends the helper with a sentence naming both versions, and a
   mismatched request gets 409 with the same sentence. A window from one release therefore never drives a helper from
   another, which is the case when an update installs a new release while a helper from the last one still runs.

4. **The token keeps out other users and web pages, and the window can tell the helper from an impostor.** The window
   creates a 128-bit token and passes it in the helper's environment, where `ps` does not show it to other users as it
   would an argument. The helper overwrites the value in its own environment, which `ps eww` would otherwise still show,
   and removes it before starting the program. Every route but the challenge requires the token as a bearer token, so
   another user's process, or a web page that makes a browser send a request to 127.0.0.1, gets 401. The challenge
   closes the other direction: if the helper died and another process took the port, a window reusing the session file
   would type, and perhaps type a password, into that process. Before sending the token or a keystroke the window sends
   a fresh nonce, and only a holder of the token can answer with HMAC-SHA256 of the nonce keyed by the token; the answer
   reveals nothing about the token, and asking needs none. A launch that finds the port held by another program, on
   127.0.0.1 or on 0.0.0.0, says so in words and exits with its own code, before any program starts.

   **The boundary is the user, not the window.** The session file is mode 0600, so any process of the same user can read
   the token, the program on the terminal included, and can then drive the helper. That is accepted because such a
   process already holds what the token guards: it runs as the athlete, can start the same coach program itself, and
   reads and writes `~/.stride` directly. Narrowing the boundary to the window alone would need a secret that never
   reaches the disk, which gives up reuse by a second window, and an operating system that keeps one user's processes
   from reading that user's files, which macOS and Linux do not by default.

5. **Nothing outlives the window, and no connection holds up another.** The helper exits when no authenticated request
   has arrived for its idle time, removing its session file if the file still names it and hanging up its program unless
   the program has already been reaped, since a reaped process's pid may belong to another process. A challenge needs no
   token, so it keeps nobody alive. Each connection is served on its own thread, with one deadline for its whole
   request, and the connections that have not yet shown the token are capped, the oldest dropped to admit a new one, so
   connections that send nothing, or trickle bytes, delay neither the window's requests nor the heartbeat. A second
   window reuses a running helper through the session file, which the helper writes under the session directory the
   window passes (the window's granted `~/.stride`) and removes when it exits.

6. **The build is pinned in one place.** The Zig release and the ghostty commit libghostty-vt comes from are both in
   `term/build.zig.zon`; `term/build.zig` refuses any other Zig, because ghostty's Zig API follows the compiler release
   it is written for and is not promised stable between commits. CI installs Zig only through the `setup-zig` composite
   action, which reads the release through `tools/zig-release.sh`, and `tools/term-pin-check.sh` refuses every other way
   a workflow could install Zig and any second copy of the ghostty commit. It is a sibling of `tools/pin-check.sh`
   rather than an extension of it: the Roc pin and these two share no file.

7. **The helper lives in `term/`, outside `src/`.** `src/` holds Roc only, one folder per app or package, and
   `tools/layer-check.sh` scans it by import. The helper is a separate program in another language that the window
   reaches over HTTP and never by import, so it has no layer row; the layer gate's stray scan covers `term/` too, so a
   `.roc` placed there fails it rather than escaping every scan. The folder is named for the role and not the binary
   because the repo ignores top-level `stride-*` paths as scratch builds. It is a self-contained Zig package (its
   manifest, build script, sources and tests), so `zig build` runs from it with no flags.

## Consequences

- The window's side (#850 onward) declares `Command` for the helper and an `HttpOrigin` for the port, generates the
  token, and verifies the challenge with HMAC-SHA256 in pure Roc, checked against the RFC 4231 vector
  `term/src/protocol.zig`'s own test uses. roc-ray's `read_entropy!` is documented as falling back rather than failing,
  so the token is taken from a source that fails closed.
- Every package that carries the window also carries `stride-term` (#855), and the release gains a Zig build per
  platform. The helper's tests run on macOS and Linux in CI; Windows, which has ConPTY instead of `forkpty` and no
  `fork` to start a detached helper with, is separate work.
- An authenticated local port is attack surface the host change would not have; points 4 and 5 are its guards, and the
  driver in `term/test/` proves each of them against the built helper.
- If roc-ray gains a terminal facility, the window's grid decoding, drawing and key mapping carry over unchanged; only
  the transport, the port, the token and the extra binary go.

## Update, 2026-12-12

The packages that carry the window carry the helper (#855): the macOS bundle as `Contents/MacOS/stride-term`, built for
the window's own architecture and oldest macOS, the linux tarball as `bin/stride-term`, built for `x86_64-linux-gnu`,
and the windows zip as `bin\stride-term.exe`, built for `x86_64-windows-gnu`. Each launcher puts the package's helper
first on the window's PATH, so the window's `Command("stride-term")` grant runs the helper from its own release, and the
package checks refuse a package whose helper is missing, built for another target, or speaks another protocol version
(docs/packaging.md).

The helper runs on Windows too (#856), and the decision stands as written: one helper, one protocol, the same tests, run
natively on a Windows runner. Windows lacks `forkpty`, `fork`, `sh` and POSIX mode bits, so these parts differ there,
behind one interface (`term/src/posix.zig` and `term/src/windows.zig`):

- **The terminal is a ConPTY.** The helper creates a pseudoconsole with `CreatePseudoConsole` and resizes it with
  `ResizePseudoConsole`. A pseudoconsole's output stays open after its program ends until it is closed, so the helper
  closes it when the program ends, and hanging up closes it, which sends the program CTRL_CLOSE_EVENT, as closing a
  console window does.
- **The helper is a second process.** The launching process binds the port, then starts its own executable again,
  detached from any console, inheriting exactly two pipe ends: one it hands the listening socket (through
  `WSADuplicateSocketW`), the token and the idle time through, and one the helper reports back on. Neither secret is in
  the helper's environment.
- **The session file's access list names its owner alone**, protected from its folder's, the boundary mode 0600 draws
  elsewhere.

A hang-up ends everything the program started on every system: on macOS and linux the program's process group gets
SIGHUP and, two seconds later, SIGKILL; on Windows the program runs in a job that ends every process in it when the
helper terminates it or its last handle closes, a crashed helper's included.

libghostty-vt builds and passes its tests on Windows at the pinned commit with every feature the other systems use,
Kitty graphics included. The helper builds for Windows' GNU ABI, which needs nothing beyond what Zig ships; with Zig's
native MSVC ABI on a Windows runner, the Kitty-graphics image decoder's C did not compile. The window starts the helper
by its `Command("stride-term")` grant on every system and asks PowerShell, through its `powershell` grant, the questions
it asks `sh` elsewhere.

## Update, 2026-12-13

The helper no longer listens on one fixed port (#1026). With one port, two windows from different homes on one machine,
a test run of the panel beside another, or a test run while the athlete's own panel is open all asked for
127.0.0.1:47821, and the second could not start its helper. Point 2 stands, the ports still the window's: the window
grants sixteen loopback origins, `http://127.0.0.1:47821` to `:47836`, and passes them at launch as `47821-47836`. The
helper listens on the first of them no other program holds (on Windows, one the system has not reserved), names that
port in its ready line and in the session file it already writes, and the window reads the port from there as it reads
the token. When all sixteen are held the launch says so in words. `STRIDE_TERM_PORT`, set to one of the ports, pins the
helper to it for debugging; like the idle-time seam it can only narrow what the window passed. On Windows the launching
process hands the bound port to the helper's second process with the socket, since that process rereads the launch's
arguments, which name the range.

roc-ray grants HTTP by exact origin or everywhere (`HttpAny`), with no loopback range, so the grant names each port.
Sixteen is room for every window and test run one athlete's machine holds at once, and the grant still names no origin
off the machine and no port outside the sixteen. Point 4's guards are unchanged: every port needs the token, and the
window sends the token or a keystroke only to the process that answers its challenge on the port the session file names,
so a program that takes another of the sixteen gains nothing. The launch argument changed shape, so the protocol moved
to 4 (point 3), and a helper and window from releases on either side of the change refuse each other in words.

## Update, 2026-12-16

Point 5's idle exit ended the helper under a window that was still running (#1075). The window's requests ride its
frames, and frames stop or slow for as long as the system pleases: a window minimized, covered or unfocused, an app
macOS naps, a machine asleep, whose sleep macOS's monotonic clock counts. A window stopped outright for eight seconds
came back to a helper that had exited and a panel that called the terminal stopped.

Point 5 now reads: the helper lives as long as its window, and ends once its window has ended and no authenticated
request has arrived for its idle time. Its window is the process that ran the launch, the launching process's parent,
since the window's command call starts `stride-term` directly and waits for it. The helper watches that process for its
end where each system reports one: a kernel event queue's `NOTE_EXIT` on macOS, a process descriptor (`pidfd_open`) on
Linux, a process handle on Windows, where the launching process hands the window's pid to the helper's second process
with the socket. Nothing outlives the window by more than the idle time, as before. A second window that reuses a helper
through the session file keeps it running by its requests alone once the window that started it has ended. The launch
and the routes are unchanged, so the protocol stays at 4. When a helper is lost anyway, killed or crashed, hiding the
panel and showing it again starts a new one, and the panel says so in words.

## Update, 2026-12-18

The window reaches its helper over one TCP connection rather than a loopback HTTP request a frame (#1086). roc-ray 0.15
has a `Tcp` module: a connection's waiting reads and writes run in tasks, a task can wait on a read while another
writes, and the connection stays open between frames. Polling asked the helper for the grid on every frame no poll was
out, a new connection each time, and learned of a change only on its next poll. The helper stays a sidecar, as decided:
roc-ray still runs a child only to completion and has no pseudo-terminal, so `forkpty`, ConPTY, libghostty-vt and the
launch are unchanged. Only the transport changes.

Both sides send length-prefixed frames, each a little-endian u32 length, a kind byte and a payload, all defined in
`term/src/protocol.zig` (point 2). A connection opens with the window's hello, which names its protocol and carries a
fresh nonce; the helper answers with its own protocol and the challenge's HMAC, and only then does the window send the
token, and after it wants, keystrokes and resizes. A want names the generation the window holds and the rows it shows,
and the helper answers it with a grid as soon as the terminal's generation differs, then waits for the next want: the
helper sends a grid when the terminal changes, never faster than the window takes them, and one want out at a time keeps
a slow window from piling up grids it would only throw away. A task in the window waits on the connection for the next
frame and `update!` folds it into the model; keystrokes, wants and resizes go out one write at a time, in the order they
were made. A write that fails may leave part of a frame on the wire, after which the helper would read the next frame
from its middle, so the window closes the connection and calls the helper lost.

Point 3 stands with frames for headers: a hello in another protocol gets a refusal frame naming both versions in the
sentence a 409 carried. A window that reads an answer or a refusal in another protocol sends that port nothing more and,
when it cannot start a helper of its own instead, names both versions in the same words; the hello, the answer and the
refusal keep their shape in every later version so the two can always say so. Before it has shown the token, a window
reads a frame only as long as an answer or a refusal's sentence needs, so a program holding a port cannot make it read
more, and after it, a grid no larger than the largest terminal's. A window from this release meets a helper from an HTTP
release only through the session file, whose protocol it does not reuse, or when every port is held; then the helper
never answers the hello, and the panel says every port is held. The protocol moves to 5.

Point 4 stands: the token travels in the environment, the challenge comes before the token on every connection, the
token is compared in constant time, nothing but a hello is read before it, and a launch that finds every port held says
so before any program starts. The window's network grant is now sixteen `TcpConnect` grants, one for each of the
loopback ports, rather than `TcpLoopback`, which would grant every port on the machine.

Point 5 stands, with a connection in place of a request. Connections that have not shown the token are still capped and
still given one deadline, now for the hello and the token together. A connection that has shown the token keeps the
helper running for as long as it is open; the helper still watches its window's process, and still exits once the window
has ended and no such connection has been open for the idle time. The idle time is kept: a window that quits or crashes
closes its connection with it, so the helper sees the end of the stream at once, but a second window that reuses the
helper may be between connections, and the idle time is what keeps the helper for it, as it did between polls.

Point 7 stands with the transport named: the window reaches the helper over loopback TCP, and never by import. The test
driver and the panel suite speak the frames too: the driver in `term/test/driver.zig` proves each guard above against
the built helper, and on macOS and Linux `term/test/client.zig`, built beside the helper as `stride-term-client`, is the
window's side of the connection `tools/viz-term.sh` reads the screen and types through.

Measured on an x86_64 Mac with the window headless (`--host-headless`), the panel open on a shell, 25 letters typed by
`--host-keys` 30 frames apart and then a shell loop printing the date every 20 ms, three runs of each, polling and one
connection alternated back to back. Other programs held the machine's load average between 20 and 50 throughout, which
slows every frame, so the frame rates are comparable only with each other, not with the spikes' 230. Keystroke to echo
is from the frame the key is typed on to the frame that first draws a new screen after it.

|                                                  | polling (protocol 4) | one connection (protocol 5) |
| ------------------------------------------------ | -------------------- | --------------------------- |
| keystroke to echo, median of 25                  | 68, 78 and 91 ms     | 24, 33 and 34 ms            |
| frames from keystroke to echo                    | 2 in every keystroke | 1 in every keystroke        |
| frames per second while typing                   | 18.7 to 28.3         | 24.8 to 27.6                |
| frames per second while the shell streams output | 20.0 to 24.6         | 23.2 to 27.2                |

A poll that goes out on the keystroke's frame reaches the helper before the program has echoed, so polling draws the
echo two frames on; the helper pushes the echo as the program writes it, and the connection draws it on the next frame.

## Update, 2026-12-23

The coach panel was built behind `coach_panel`, off unless an athlete set it on, so most athletes never learned the
window holds a coach (#1147). With nothing set, the window now offers the panel to an athlete who has a coaching agent
where the window can find it, Claude Code, Codex or Antigravity on its PATH, and not to one who has none. `on` still
offers it whatever is installed, `off` still hides it for good, and a value an athlete set before keeps doing what it
did. Unset is never stored: the rule is `core.Bus.coach_offered`, and the window, its settings view, `stride config` and
the capabilities `stride viz` serves all read it there.

Offered is not opened. Offering the panel draws its button and answers its key and a directive naming it, and nothing
more: the panel stays closed, no helper and no agent start, and nothing is sent to an agent until the athlete opens the
panel. The agent then runs on the athlete's own account, as it does in their terminal, and so spends their plan; the
first time an agent starts in the panel, a line above its hint says which agent runs and that it runs on their account,
once, recorded in the window's own table.

The window learns whether an agent is there from one search of its PATH, the same search a start makes, run as a task on
its first cycle and again on R, never on a frame, so the first frame does not wait for it and the button can appear a
moment after the window. A GUI app inherits a short PATH, so the search finds what the launchers put on it (docs/viz.md
names each system's), and an agent installed elsewhere leaves the panel unoffered until the athlete sets
`coach_panel on`. The capabilities are published once the window knows what it offers, so `stride viz` never reports the
panel off while the search is still out.

## Update, 2026-12-24

Claude Code asked the athlete to trust the folder `~/.stride` at every start of the panel (#1156). The window passed
`--add-dir <home>/.stride` so the coach's `stride` could write the database under Claude Code's sandbox, and an
interactive `--add-dir` for a folder its workspace trust does not cover asks first, with an answer that holds for that
session only. Claude Code's lines now carry no `--add-dir`. The settings file the window already writes and names by
`--settings` gives what the coach needs instead, and no more: the sandbox's write access to that folder
(`sandbox.filesystem.allowWrite`, on macOS and linux, where the sandbox runs), and `Read` rules for the plugin the coach
is handed and the window's captures folder, written as Claude Code matches an absolute path, after `//` and on Windows
in its POSIX form. That is less access than `--add-dir` gave, which also made the folder a working directory the agent
could edit in. The window never answers or suppresses the question for the athlete and never writes Claude Code's own
record of trusted folders; the one question about the coach folder itself, asked at its first start, stays. Codex and
Antigravity keep `--add-dir`: neither's documentation describes a question it asks at each start for it.

## Update, 2026-12-25

A Control chord in the panel took its code from the key's position on a US layout, the only name roc-ray gives a key, so
on QWERTZ Ctrl+Y sent the code for z (#919). The helper is a native process beside the window and can ask the system
what roc-ray cannot: it now reads the athlete's active keyboard layout a few times a second while a window is connected
and sends what the layout types on each key in every grid's header (`term/src/protocol.zig`), and a change to the layout
counts as a change to the terminal. macOS answers through its input sources and Windows through the layout of the
foreground window's thread, each read in that system's file of the helper (`term/src/layout_macos.zig`,
`term/src/layout_windows.zig`). Linux answers nothing, since the layout lives in the display server, and there the
window learns each key's letter from the athlete's typing. The encoding rule stays the window's, pure and in one place
(`src/viz/TermKeys.roc`); the helper sends characters, never control codes.
