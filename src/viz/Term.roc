import rr.App
import rr.Files
import http.Request
import http.Response
import Digest
import TermGrid
import net.Headers
import core.Zone

Term :: [].{
	# ── the coach terminal's transport ─────────────────────────────────────
	# The only code that talks to stride-term, the helper that holds the
	# coach's terminal (term/, ADR 0027). The window sees a Session and four
	# calls: start, poll, type and resize. How the helper is reached, the
	# port, the token and the challenge stay here, so a terminal facility
	# in the platform could replace the loopback hop without touching what
	# draws the grid.
	#
	# The values the two sides share are term/src/protocol.zig's: the
	# protocol version, its header, the variable the token travels in, the
	# session file, the ready word and the exit codes. The port is the
	# window's: its network grant names it, and the window passes it at
	# launch.
	protocol : Str
	protocol = "2"

	version_header : Str
	version_header = "Stride-Term-Protocol"

	token_env : Str
	token_env = "STRIDE_TERM_TOKEN"

	session_file : Str
	session_file = "term-session"

	ready_word : Str
	ready_word = "stride-term"

	exit_port_taken : I64
	exit_port_taken = 3

	port : Str
	port = "47821"

	# the origin the window's HttpOrigin grant names
	origin : Str
	origin = "http://127.0.0.1:47821"

	# The helper, as the window's Command grants name it: the build in a
	# dev checkout, which `just term` writes under the launch directory,
	# and otherwise the `stride-term` the launcher puts on the PATH.
	dev_helper : Str
	dev_helper = "term/zig-out/bin/stride-term"

	helper : Str
	helper = "stride-term"

	# How long one exchange may take. A grid is a few tens of kilobytes on
	# loopback; an answer this late is a helper that has stopped.
	request_ms : U64
	request_ms = 2000

	# How long the launch may take on macOS and linux: the helper binds,
	# forks, writes its session file and starts the program before it
	# answers. On Windows PowerShell starts first, and windows_ms applies.
	launch_ms : U64
	launch_ms = 10000

	Size : { cols : U64, rows : U64 }

	# The window's terminal: not started, starting, live with the last
	# screen the helper sent and whether a poll is out, or stopped, with the
	# reason in words.
	Link : [Idle, Starting, Live({ session : Session, grid : TermGrid.Grid, asking : Bool }), Gone(Str)]

	# a helper the window has proven holds its token, and whether the
	# window runs on macOS, which decides the paste chord and what Alt sends
	Session :: { token : Str, mac : Bool }.{
		is_eq : Session, Session -> Bool
		is_eq = |Session.(a), Session.(b)| a.token == b.token

		is_mac : Session -> Bool
		is_mac = |Session.(s)| s.mac
	}

	# what a poll brought: the screen unchanged, a new one, or why the
	# helper can no longer be reached
	Answer : [Same, Fresh(TermGrid.Grid), Lost(Str)]

	# the terminal once a start has answered
	started : Try(Session, Str) -> Link
	started = |st|
		match st {
			Ok(s) => Live({ session: s, grid: TermGrid.empty, asking: Bool.False })
			Err(why) => Gone(why)
		}

	# the terminal once a poll has answered: a new screen replaces the
	# last, the same screen keeps it, and a lost helper stops the terminal;
	# an answer that finds the terminal no longer live changes nothing
	landed : Link, Answer -> Link
	landed = |link, ans|
		match link {
			Live(l) =>
				match ans {
					Same => Live({ ..l, asking: Bool.False })
					Fresh(g) => Live({ ..l, grid: g, asking: Bool.False })
					Lost(why) => Gone(why)
				}
			other => other
		}

	# a live terminal holding a screen with no helper behind it, whose empty
	# token no helper takes, on macOS or elsewhere: what the gate lays the
	# view out over
	drawn : TermGrid.Grid, Bool -> Link
	drawn = |g, mac| Live({ session: Session.({ token: "", mac }), grid: g, asking: Bool.False })

	# the session a live terminal types through, whether or not a poll is out
	session_of : Link -> Try(Session, [NotLive])
	session_of = |link|
		match link {
			Live(l) => Ok(l.session)
			_ => Err(NotLive)
		}

	# whether a live terminal's window runs on macOS; false until it is live
	on_mac : Link -> Bool
	on_mac = |link|
		match link {
			Live(l) => Session.is_mac(l.session)
			_ => Bool.False
		}

	# the input modes the program on a live terminal has set
	modes : Link -> TermGrid.Modes
	modes = |link|
		match link {
			Live(l) => l.grid.modes
			_ => TermGrid.empty.modes
		}

	# the session a live terminal polls through, when it is live and no
	# poll is out
	pollable : Link -> Try({ session : Session, grid : TermGrid.Grid }, [NotPollable])
	pollable = |link|
		match link {
			Live(l) if !(l.asking) => Ok({ session: l.session, grid: l.grid })
			_ => Err(NotPollable)
		}

	# the terminal with a poll out
	asking : Link -> Link
	asking = |link|
		match link {
			Live(l) => Live({ ..l, asking: Bool.True })
			other => other
		}

	is_token : Str -> Bool
	is_token = |s| {
		b = Str.to_utf8(s)
		List.len(b) == 32 and List.all(b, |c| (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f'))
	}

	# The 32 lowercase hexadecimal characters printed for 16 random bytes,
	# by od on macOS and linux or by PowerShell on Windows, or Unread when
	# the output is anything else: a source that failed gives no token
	# rather than a weak one.
	hex_of : Str -> Try(Str, [Unread])
	hex_of = |out| {
		kept = Str.from_utf8_lossy(List.keep_if(Str.to_utf8(out), |c| c != ' ' and c != '\n' and c != '\r' and c != '\t'))
		if (is_token(kept)) Ok(kept) else Err(Unread)
	}

	# The system the window runs on, which decides how it reads random
	# bytes, starts the helper and finds the coach's agents. roc-ray names
	# no operating system, so the window asks `uname -s` through its `sh`
	# grant: macOS answers Darwin; Git for Windows' sh answers MINGW, MSYS
	# or CYGWIN, and busybox-w32's Windows_NT; and a Windows with no sh on
	# its PATH has no `sh` to run. Only that last, a command not found, is
	# taken for Windows without an answer. A `sh` that ran and failed, or
	# did not answer in time, is a macOS or linux one under load, so the
	# window keeps their path and carries why in `note`, which a start that
	# fails names.
	System : [Mac, Posix, Windows]

	Uname : [Answered(Str), NoShell, Failed(Str)]

	system_of : Uname -> { system : System, note : Str }
	system_of = |uname|
		match uname {
			NoShell => { system: Windows, note: "" }
			Failed(why) => { system: Posix, note: why }
			Answered(out) => {
				name = Str.trim(out)
				windows = name == "Windows_NT" or Str.starts_with(name, "MINGW") or Str.starts_with(name, "MSYS") or Str.starts_with(name, "CYGWIN")
				{ system: if (name == "Darwin") Mac else if (windows) Windows else Posix, note: "" }
			}
		}

	system! : App.Io => { system : System, note : Str }
	system! = |io|
		system_of(
			match io.commands().run_utf8!({ program: "sh", args: ["-c", "uname -s"], timeout_ms: 5000 }) {
				Ok(o) if o.status == Exited(0) => Answered(o.stdout)
				Ok(_) => Failed("`uname -s` through sh ended with an error")
				Err(CommandNotFound) => NoShell
				Err(Timeout(_)) => Failed("`uname -s` through sh did not answer within 5 seconds")
				Err(_) => Failed("`uname -s` through sh could not be run")
			},
		)

	# a start's failure with why the window could not tell its system, when
	# it could not
	noted : Try(a, Str), Str -> Try(a, Str)
	noted = |result, note|
		match result {
			Err(why) if note != "" => Err("${why} (the window took this for macOS or linux because ${note})")
			other => other
		}

	# PowerShell, by the name the window's grant gives it (core.Zone), with
	# a script. Data reaches a script through the environment, never as
	# script text, and no script holds a double quote, so Windows passes
	# each one to PowerShell as one argument with nothing to unquote.
	powershell : Str -> { program : Str, args : List(Str) }
	powershell = |script| { program: Zone.powershell, args: ["-NoProfile", "-NonInteractive", "-Command", script] }

	random_script : Str
	random_script = "$b=New-Object byte[] 16;[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b);-join($b|ForEach-Object{$_.ToString('x2')})"

	# 128 bits from the operating system, as a token or a nonce
	random_hex! : App.Io, System => Try(Str, Str)
	random_hex! = |io, system| {
		(source, out) = match system {
			Windows => {
				ps = powershell(random_script)
				("Windows' random number generator", io.commands().run_utf8!({ program: ps.program, args: ps.args, timeout_ms: windows_ms }))
			}
			_ => ("/dev/urandom", io.commands().run_utf8!({ program: "sh", args: ["-c", "od -An -tx1 -N16 /dev/urandom"], timeout_ms: 5000 }))
		}
		match out {
			Ok(o) if o.status == Exited(0) =>
				match hex_of(o.stdout) {
					Ok(h) => Ok(h)
					Err(_) => Err("the window could not read 16 random bytes from ${source}")
				}
			_ => Err("the window could not read 16 random bytes from ${source}")
		}
	}

	# How long a PowerShell script may take: Windows starts PowerShell in
	# seconds, more on a first run.
	windows_ms : U64
	windows_ms = 30000

	# the answer only a holder of the token can give to a nonce
	answer_for : Str, Str -> Str
	answer_for = |token, nonce| Digest.hex(Digest.hmac(Str.to_utf8(token), Str.to_utf8(nonce)))

	# A session file's line, `stride-term <protocol> <port> <pid> <token>`,
	# as its token, when it names this window's protocol and port.
	session_token : Str -> Try(Str, [Unread])
	session_token = |text|
		match List.keep_if(Str.split_on(Str.trim(text), " "), |w| w != "") {
			[w, p, pt, _, token] if w == ready_word and p == protocol and pt == port and is_token(token) => Ok(token)
			_ => Err(Unread)
		}

	# the ready line the launching process prints, `stride-term <protocol>
	# <port> <pid>`, read for this window's protocol and port
	ready : Str -> Bool
	ready = |out|
		match List.keep_if(Str.split_on(Str.trim(out), " "), |w| w != "") {
			[w, p, pt, _] => w == ready_word and p == protocol and pt == port
			_ => Bool.False
		}

	request : Str, Str -> Request
	request = |method_path, token| {
		base = Request.from_method(GET).with_uri(Str.concat(origin, method_path)).with_timeout(TimeoutMilliseconds(request_ms)).add_header(version_header, protocol)
		if (token == "") base else base.add_header("Authorization", "Bearer ${token}")
	}

	# One exchange, sent again once when the connection was refused or
	# dropped: the helper drops the oldest of the connections still waiting
	# to show the token when more arrive, so a burst of them can cost the
	# window one request. Every exchange sent here is safe to send twice.
	send_twice! : App.Io, Request => Try(Response, [Unreached])
	send_twice! = |io, req|
		match io.http().send!(req) {
			Ok(r) => Ok(r)
			Err(e) if again(e) =>
				match io.http().send!(req) {
					Ok(r) => Ok(r)
					Err(_) => Err(Unreached)
				}
			Err(_) => Err(Unreached)
		}

	# a failure that is sent again: a connection refused or dropped, and not a
	# deadline, which a helper that has stopped answering would only meet
	# twice
	again : [PermissionDenied, InvalidUrl(_), HttpError(_)] -> Bool
	again = |e|
		match e {
			HttpError(NetworkError) => Bool.True
			HttpError(MalformedResponse) => Bool.True
			_ => Bool.False
		}

	# Whether the process on the port holds the token: it is asked with a
	# fresh nonce and no token, and its answer is checked here.
	proven! : App.Io, System, Str => Try({}, Str)
	proven! = |io, system, token| {
		nonce = random_hex!(io, system)?
		match send_twice!(io, request("/challenge?nonce=${nonce}", "")) {
			Ok(r) if Response.status(r) == 200 and Str.from_utf8_lossy(Response.body(r)) == answer_for(token, nonce) => Ok({})
			Ok(_) => Err("the program on 127.0.0.1:${port} did not prove it is the window's stride-term, so the window sent it nothing")
			Err(_) => Err("stride-term did not answer on 127.0.0.1:${port}")
		}
	}

	# the session file's token, when the athlete's directory holds one
	stored_token! : App.Io, Str => Try(Str, [Unread])
	stored_token! = |io, dir|
		match (io.files().open_dir_read!(dir), Files.RelativePath.from_str(session_file)) {
			(Ok(d), Ok(p)) =>
				match d.read_bytes!(p) {
					Ok(b) => session_token(Str.from_utf8_lossy(b))
					Err(_) => Err(Unread)
				}
			_ => Err(Unread)
		}

	# The dev build on Windows, where `just term` writes an .exe; Windows
	# runs it through PowerShell, so no grant names it.
	dev_helper_exe : Str
	dev_helper_exe = "${dev_helper}.exe"

	# the helper this launch directory holds a build of, or the one on the
	# PATH
	helper_path! : App.Io, System => Str
	helper_path! = |io, system| {
		dev = if (system == Windows) dev_helper_exe else dev_helper
		match (io.files().open_working_directory_read!(), Files.RelativePath.from_str(dev)) {
			(Ok(d), Ok(p)) =>
				match d.stat!(At(p)) {
					Ok(md) if md.kind == File => dev
					_ => helper
				}
			_ => helper
		}
	}

	# Starts the helper with `program` on a terminal `size` big, or reuses
	# the one the session file in the athlete's directory names when it runs
	# that same program. A helper running another program is left to exit,
	# and a new one launched once it has. Either way the window sends the
	# token and a keystroke only to a helper that has answered its
	# challenge. Err carries the reason in words.
	start! : App.Io, System, Str, Size, List(Str) => Try(Session, Str)
	start! = |io, system, dir, size, program|
		match stored_token!(io, dir) {
			Ok(t) if proven!(io, system, t).is_ok() =>
				if reused(stored_program!(io, dir), program) {
					Ok(Session.({ token: t, mac: system == Mac }))
				} else {
					outlived!(io, system, dir)?
					launch!(io, system, dir, size, program)
				}
			_ => launch!(io, system, dir, size, program)
		}

	# The program the helper the window launched runs, as program_text
	# writes it, kept beside the session file: a window reuses a running
	# helper only for the program it would start itself, so what the panel
	# names is what runs.
	program_file : Str
	program_file = "term-program"

	# a program line as one text, each argument after its length in bytes,
	# so no argument's contents can make two lines read alike
	program_text : List(Str) -> Str
	program_text = |p| Str.join_with(List.map(p, |a| "${U64.to_str(Str.count_utf8_bytes(a))}:${a}"), "")

	# whether a running helper whose program file reads `running` is the
	# one to reuse for `program`; a helper with no program file is not
	reused : Str, List(Str) -> Bool
	reused = |running, program| running != "" and running == program_text(program)

	stored_program! : App.Io, Str => Str
	stored_program! = |io, dir|
		match (io.files().open_dir_read!(dir), Files.RelativePath.from_str(program_file)) {
			(Ok(d), Ok(p)) =>
				match d.read_bytes!(p) {
					Ok(b) => Str.from_utf8_lossy(b)
					Err(_) => ""
				}
			_ => ""
		}

	# records the program a launched helper runs; a record that cannot be
	# written leaves the next window to wait for that helper rather than
	# reuse it
	kept! : App.Io, Str, List(Str) => {}
	kept! = |io, dir, program|
		match (io.files().open_dir!(dir), Files.RelativePath.from_str(program_file)) {
			(Ok(d), Ok(p)) => {
				_ = d.write_text!({ path: p, contents: program_text(program) })
				{}
			}
			_ => {}
		}

	# How long a start waits for a helper running another program to exit.
	# The helper exits once no authenticated request has reached it for its
	# idle time and removes its session file; this window sends it none.
	wait_ms : U64
	wait_ms = 10000

	wait_script : Str
	wait_script = "i=0; while [ -e \"$1\" ]; do [ \"$i\" -lt ${U64.to_str(wait_ms // 100)} ] || exit 1; sleep 0.1; i=$((i + 1)); done"

	# why a helper running another program outlasted the wait: another
	# window still polls it
	replace_text : Str
	replace_text = "The coach terminal still runs another program for another Stride window. Close that window, then close and reopen the panel."

	# The wait on Windows, the session file's path in `path_env`.
	wait_windows_script : Str
	wait_windows_script = "$i=0;while(Test-Path -LiteralPath $env:${path_env}){if($i -ge ${U64.to_str(wait_ms // 100)}){exit 1};Start-Sleep -Milliseconds 100;$i++};exit 0"

	path_env : Str
	path_env = "STRIDE_TERM_SESSION_PATH"

	outlived! : App.Io, System, Str => Try({}, Str)
	outlived! = |io, system, dir| {
		path = "${dir}/${session_file}"
		ps = powershell(wait_windows_script)
		out = match system {
			Windows => io.commands().run_utf8!({ program: ps.program, args: ps.args, envs: [{ name: path_env, value: path }], timeout_ms: wait_ms + windows_ms })
			_ => io.commands().run_utf8!({ program: "sh", args: ["-c", wait_script, "sh", path], timeout_ms: wait_ms + 5000 })
		}
		match out {
			Ok(o) if o.status == Exited(0) => Ok({})
			_ => Err(replace_text)
		}
	}

	# The launch on Windows, through PowerShell's Start-Process: the helper
	# named in `helper_env` starts with the arguments `args_env` holds,
	# already one command line (command_line), its two streams are written
	# to files PowerShell then prints as its own, and its exit code is
	# PowerShell's, or windows_missing when no such program is found.
	# stride-term's launching process starts the helper as a process of its
	# own and exits once the helper is ready, as it does after its fork on
	# macOS and linux, so PowerShell waits for the launching process alone.
	# The variables naming the helper and its arguments are removed before
	# it starts, so neither reaches the program on the terminal; the token
	# goes on to the helper, which removes it in turn.
	launch_windows_script : Str
	launch_windows_script = "$ErrorActionPreference='Stop';$h=$env:${helper_env};$a=$env:${args_env};Remove-Item -Path Env:${helper_env},Env:${args_env};if(-not(Get-Command -Name $h -CommandType Application -ErrorAction SilentlyContinue)){exit ${I64.to_str(windows_missing)}};$o=[IO.Path]::GetTempFileName();$e=[IO.Path]::GetTempFileName();try{$p=Start-Process -FilePath $h -ArgumentList $a -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e;$null=$p.Handle;$p.WaitForExit();[Console]::Out.Write((Get-Content -LiteralPath $o -Raw));[Console]::Error.Write((Get-Content -LiteralPath $e -Raw));$c=$p.ExitCode}catch{[Console]::Error.Write($_.Exception.Message);$c=1}finally{Remove-Item -LiteralPath $o,$e -ErrorAction SilentlyContinue};exit $c"

	helper_env : Str
	helper_env = "STRIDE_TERM_HELPER"

	args_env : Str
	args_env = "STRIDE_TERM_ARGS"

	windows_missing : I64
	windows_missing = 127

	# One argument as Windows' C runtime splits a command line back into
	# arguments: as it is when it is not empty and holds no space, tab,
	# newline or quote, and otherwise in quotes, where a run of backslashes
	# is doubled before a quote or the closing quote and a quote is preceded
	# by one more backslash. term/src/cmdline.zig writes the helper's own
	# command lines by the same rule.
	quoted : Str -> Str
	quoted = |arg| {
		bytes = Str.to_utf8(arg)
		plain = !(List.is_empty(bytes)) and !(List.any(bytes, |c| c == ' ' or c == '\t' or c == '\n' or c == 11 or c == '"'))
		if plain {
			arg
		} else {
			pad = |out, n| List.fold(List.repeat('\\', n), out, |acc, c| List.append(acc, c))
			walked = List.fold(
				bytes,
				{ out: ['"'], slashes: 0 },
				|st, c|
					if c == '\\' {
						{ ..st, slashes: st.slashes + 1 }
					} else if c == '"' {
						{ out: List.append(pad(st.out, st.slashes * 2 + 1), c), slashes: 0 }
					} else {
						{ out: List.append(pad(st.out, st.slashes), c), slashes: 0 }
					},
			)
			Str.from_utf8_lossy(List.append(pad(walked.out, walked.slashes * 2), '"'))
		}
	}

	command_line : List(Str) -> Str
	command_line = |args| Str.join_with(List.map(args, quoted), " ")

	launch! : App.Io, System, Str, Size, List(Str) => Try(Session, Str)
	launch! = |io, system, dir, size, program| {
		token = random_hex!(io, system)?
		path = helper_path!(io, system)
		args = List.concat([protocol, port, dir, U64.to_str(size.cols), U64.to_str(size.rows)], program)
		ps = powershell(launch_windows_script)
		(out, deadline) = match system {
			Windows => (io.commands().run_utf8!({ program: ps.program, args: ps.args, envs: [{ name: token_env, value: token }, { name: helper_env, value: path }, { name: args_env, value: command_line(args) }], timeout_ms: windows_ms }), windows_ms)
			_ => (io.commands().run_utf8!({ program: path, args, envs: [{ name: token_env, value: token }], timeout_ms: launch_ms }), launch_ms)
		}
		match out {
			Ok(o) if o.status == Exited(0) and ready(o.stdout) => {
				proven!(io, system, token)?
				kept!(io, dir, program)
				Ok(Session.({ token, mac: system == Mac }))
			}
			Ok(o) if o.status == Exited(exit_port_taken) =>
				match other_release!(io, system) {
					Ok(why) => Err(why)
					Err(_) => Err(if (Str.trim(o.stderr) != "") Str.trim(o.stderr) else "127.0.0.1:${port} is held by another program")
				}
			Ok(o) if system == Windows and o.status == Exited(windows_missing) => Err("${path} is not installed; `just term` builds it")
			Ok(o) =>
				if (Str.trim(o.stderr) != "") Err(Str.trim(o.stderr))
				else Err("${path} ended without starting the terminal")
			Err(CommandNotFound) => Err("${if (system == Windows) Zone.powershell else path} is not installed; `just term` builds stride-term")
			Err(PermissionDenied) => Err("the window does not declare ${if (system == Windows) Zone.powershell else path}")
			Err(Timeout(_)) => Err("${path} did not start within ${U64.to_str(deadline // 1000)} seconds")
			Err(_) => Err("${path} could not be run")
		}
	}

	# The size the panel asks of the terminal and when it last changed. The
	# terminal is resized to it once it has held for settle_ms, so a drag of
	# the divider or of the window's edge resizes the terminal when it
	# stops, not on every frame of it.
	Want : { size : Size, at : U64 }

	settle_ms : U64
	settle_ms = 200

	wanted : Want, Size, U64 -> Want
	wanted = |w, size, now| if (size == w.size) w else { size, at: now }

	# the size a poll asks for: the one wanted once it has settled, and
	# until then the size the terminal has
	settled : Want, Size, U64 -> Size
	settled = |w, have, now| if (now >= w.at + settle_ms) w.size else have

	# A port another program holds may hold a stride-term from another
	# release, which answers a request in this window's protocol with 409
	# and its own version in the protocol header. Asked with a fresh nonce
	# and no token, it says which.
	other_release! : App.Io, System => Try(Str, [NotOther])
	other_release! = |io, system|
		match random_hex!(io, system) {
			Ok(nonce) =>
				match io.http().send!(request("/challenge?nonce=${nonce}", "")) {
					Ok(r) => release_text(Response.status(r), List.map(Response.headers(r), |h| h.to_str()), system)
					Err(_) => Err(NotOther)
				}
			Err(_) => Err(NotOther)
		}

	# how the athlete ends every stride-term by hand
	stop_command : System -> Str
	stop_command = |system| if (system == Windows) "Stop-Process -Name stride-term" else "pkill -f stride-term"

	# the sentence for a 409 from the port: a stride-term of another
	# protocol, older or newer, holds it, and how to stop it
	release_text : U16, List(Str), System -> Try(Str, [NotOther])
	release_text = |status, lines, system|
		if status != 409 {
			Err(NotOther)
		} else {
			theirs = List.fold(lines, "", |found, l| if (found != "") found else (Headers.named(l, version_header) ?? ""))
			age = match (U64.from_str(theirs), U64.from_str(protocol)) {
				(Ok(t), Ok(w)) if t < w => "an older"
				(Ok(t), Ok(w)) if t > w => "a newer"
				_ => "another"
			}
			named = if (theirs == "") "" else " (protocol ${theirs}; this window speaks ${protocol})"
			Ok("127.0.0.1:${port} is held by ${age} stride-term from another stride release${named}. It exits shortly after the window that started it stops polling it: quit that Stride window, or end it with `${stop_command(system)}`, then open the panel again.")
		}

	# Asks for the screen past generation `gen`. When the terminal is not
	# `want` big, it is resized first and the whole screen asked for.
	poll! : App.Io, Session, U32, Size, Size => Answer
	poll! = |io, Session.(s), gen, have, want| {
		resized = want != have and (resize!(io, Session.(s), want)).is_ok()
		ask = if (resized) 0 else gen
		match send_twice!(io, request("/grid?gen=${U32.to_str(ask)}", s.token)) {
			Ok(r) => answer_of(Response.status(r), Response.body(r))
			Err(_) => Lost("stride-term stopped answering on 127.0.0.1:${port}")
		}
	}

	# what a grid request's reply means
	answer_of : U16, List(U8) -> Answer
	answer_of = |status, body|
		if status == 204 {
			Same
		} else if status == 200 {
			match TermGrid.decode(body) {
				Ok(g) => Fresh(g)
				Err(_) => Lost("stride-term sent a screen the window cannot read")
			}
		} else if status == 401 {
			Lost("stride-term refused the window's token")
		} else {
			said = Str.trim(Str.from_utf8_lossy(body))
			Lost(if (said == "") "stride-term answered ${U16.to_str(status)}" else said)
		}

	# Sends bytes to the terminal as typed. Not sent twice: a request that
	# reached the helper before its connection dropped would type twice.
	type! : App.Io, Session, List(U8) => Try({}, Str)
	type! = |io, Session.(s), bytes| {
		req = request("/input", s.token).with_method(POST).with_body(bytes)
		match io.http().send!(req) {
			Ok(r) if Response.status(r) == 204 => Ok({})
			Ok(r) => Err(Str.trim(Str.from_utf8_lossy(Response.body(r))))
			Err(_) => Err("stride-term did not take the input")
		}
	}

	resize! : App.Io, Session, Size => Try({}, Str)
	resize! = |io, Session.(s), size| {
		req = request("/resize?cols=${U64.to_str(size.cols)}&rows=${U64.to_str(size.rows)}", s.token).with_method(POST)
		match send_twice!(io, req) {
			Ok(r) if Response.status(r) == 204 => Ok({})
			Ok(r) => Err(Str.trim(Str.from_utf8_lossy(Response.body(r))))
			Err(_) => Err("stride-term did not answer the resize")
		}
	}
}

# a token or nonce is 32 lowercase hexadecimal characters; od's spaced
# output reads as one, and anything short, long or uppercase does not
expect Term.hex_of(" 00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff\n") == Ok("00112233445566778899aabbccddeeff")
expect Term.hex_of(" 00 11 22 33\n") == Err(Unread) and Term.hex_of("") == Err(Unread) and Term.hex_of("00112233445566778899AABBCCDDEEFF") == Err(Unread)

# PowerShell's line, which ends in CRLF, reads as a token too
expect Term.hex_of("00112233445566778899aabbccddeeff\r\n") == Ok("00112233445566778899aabbccddeeff")

# uname names the system: Darwin is macOS; Git for Windows' sh names
# MINGW, MSYS or CYGWIN and busybox-w32 Windows_NT; no sh at all is
# Windows; any other answer is a POSIX system. A sh that failed or timed
# out keeps the POSIX path, with why, which a failed start then names.
expect {
	sys = |u| Term.system_of(u).system
	sys(Answered("Darwin\n")) == Mac and sys(Answered("Linux\n")) == Posix and sys(Answered("FreeBSD\n")) == Posix
		and sys(Answered("MINGW64_NT-10.0-26100\n")) == Windows and sys(Answered("MSYS_NT-10.0\n")) == Windows and sys(Answered("CYGWIN_NT-10.0\n")) == Windows
		and sys(Answered("Windows_NT\r\n")) == Windows
		and sys(NoShell) == Windows and sys(Answered("")) == Posix
		and Term.system_of(Failed("it timed out")) == { system: Posix, note: "it timed out" }
		and Term.system_of(NoShell).note == "" and Term.system_of(Answered("Darwin")).note == ""
		and Term.noted(Err("no helper"), "it timed out") == Err("no helper (the window took this for macOS or linux because it timed out)")
		and Term.noted(Err("no helper"), "") == Err("no helper")
		and Term.noted(Ok(1), "it timed out") == Ok(1)
}

# every PowerShell script runs through the grant's program, holds no
# double quote, and takes its data from the environment
expect {
	ps = Term.powershell(Term.random_script)
	scripts = [Term.random_script, Term.wait_windows_script, Term.launch_windows_script]
	ps.program == "powershell" and List.last(ps.args) == Ok(Term.random_script)
		and List.all(scripts, |s| !(Str.contains(s, "\"")))
		and Str.contains(Term.wait_windows_script, "$env:${Term.path_env}")
		and Str.contains(Term.launch_windows_script, "$env:${Term.helper_env}") and Str.contains(Term.launch_windows_script, "$env:${Term.args_env}")
		and Str.contains(Term.launch_windows_script, "Start-Process") and Str.contains(Term.launch_windows_script, "exit ${I64.to_str(Term.windows_missing)}")
		and Term.dev_helper_exe == "term/zig-out/bin/stride-term.exe"
}

# a command line splits back into its arguments by the C runtime's rules,
# which term/src/cmdline.zig's own tests pin: a plain argument as it is,
# others quoted, backslashes doubled only before a quote, and a quote
# escaped
expect {
	Term.command_line(["2", "47821", "C:\\Users\\A B\\.stride", "80", "24"]) == "2 47821 \"C:\\Users\\A B\\.stride\" 80 24"
		and Term.quoted("") == "\"\"" and Term.quoted("plain") == "plain" and Term.quoted("d\\") == "d\\"
		and Term.quoted("a b\\") == "\"a b\\\\\"" and Term.quoted("q\"") == "\"q\\\"\"" and Term.quoted("x\\\"y") == "\"x\\\\\\\"y\""
		and Term.quoted("tab\there") == "\"tab\there\""
}

# the challenge's answer is protocol.zig's: HMAC-SHA256 of the nonce's
# characters keyed by the token's, as lowercase hexadecimal, which RFC
# 4231's case 2 pins
expect Term.answer_for("Jefe", "what do ya want for nothing?") == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"

# a session file names this window's protocol and port, or it is not
# reused
expect {
	t = "00112233445566778899aabbccddeeff"
	Term.session_token("stride-term 2 47821 4242 ${t}\n") == Ok(t)
		and Term.session_token("stride-term 1 47821 4242 ${t}\n") == Err(Unread)
		and Term.session_token("stride-term 2 40000 4242 ${t}\n") == Err(Unread)
		and Term.session_token("stride-term 2 47821 4242 0011\n") == Err(Unread)
		and Term.session_token("stride-term 2 47821 4242 ${t} x\n") == Err(Unread)
		and Term.session_token("") == Err(Unread)
}
expect Term.ready("stride-term 2 47821 4242\n") and !(Term.ready("stride-term 2 47822 4242\n")) and !(Term.ready("stride-term 1 47821 4242")) and !(Term.ready(""))

# the origin the grant names is the port the helper is launched on
expect Term.origin == "http://127.0.0.1:${Term.port}"

# a grid request's reply: 204 is the same screen, 200 a new one, and
# anything else ends the session with the helper's own sentence
expect {
	grid = List.concat([1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0], ['x', 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0])
	ok = match Term.answer_of(200, grid) {
		Fresh(g) => g.cols == 1 and g.rows == 1
		_ => Bool.False
	}
	ok and Term.answer_of(204, []) == Same
		and Term.answer_of(401, []) == Lost("stride-term refused the window's token")
		and Term.answer_of(409, Str.to_utf8("stride-term speaks protocol 3\n")) == Lost("stride-term speaks protocol 3")
		and Term.answer_of(500, []) == Lost("stride-term answered 500")
		and Term.answer_of(200, [1, 2]) == Lost("stride-term sent a screen the window cannot read")
}

# A start that answered with a session is live with no screen yet, one that
# failed is stopped with its reason. A poll's new screen lands, the same
# screen keeps the last, a lost helper stops the terminal, and an answer
# to a terminal no longer live changes nothing.
expect {
	gone = Term.started(Err("no helper"))
	g = { ..TermGrid.empty, cols: 2, rows: 1, gen: 5 }
	gone == Gone("no helper")
		and Term.landed(gone, Fresh(g)) == Gone("no helper")
		and Term.landed(Idle, Same) == Idle
		and Term.pollable(gone).is_err()
}
expect {
	live = Term.started(Ok(Term.Session.({ token: "t", mac: Bool.False })))
	g = { ..TermGrid.empty, cols: 2, rows: 1, gen: 5 }
	out = Term.asking(live)
	Term.pollable(out).is_err() and Term.pollable(live).is_ok()
		and Term.landed(out, Fresh(g)) == Live({ session: Term.Session.({ token: "t", mac: Bool.False }), grid: g, asking: Bool.False })
		and Term.landed(Term.landed(out, Fresh(g)), Same) == Live({ session: Term.Session.({ token: "t", mac: Bool.False }), grid: g, asking: Bool.False })
		and Term.landed(out, Lost("gone")) == Gone("gone")
}

# a refused or dropped connection is sent again once; a deadline, a
# refused grant or a bad URL is not
expect Term.again(HttpError(NetworkError)) and Term.again(HttpError(MalformedResponse)) and !(Term.again(HttpError(Timeout))) and !(Term.again(PermissionDenied)) and !(Term.again(HttpError(Busy)))

# A resize waits until the size the panel asks for has held for settle_ms:
# a size that keeps changing keeps the terminal's, and the last one is
# sent once it settles
expect {
	a = { cols: 80, rows: 24 }
	b = { cols: 90, rows: 24 }
	c = { cols: 100, rows: 30 }
	w0 = { size: a, at: 0 }
	w1 = Term.wanted(w0, b, 1000)
	w2 = Term.wanted(w1, c, 1100)
	Term.settle_ms == 200 and Term.wanted(w0, a, 5000) == w0 and w1 == { size: b, at: 1000 }
		and Term.settled(w1, a, 1100) == a and Term.settled(w2, a, 1100 + Term.settle_ms - 1) == a and Term.settled(w2, a, 1100 + Term.settle_ms) == c
}

# the window types through a live terminal whether or not a poll is out,
# and reads its modes and system from it; a terminal not yet live has no
# modes set and is not taken for macOS
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 1, modes: { bracketed: Bool.True, cursor_keys: Bool.False } }
	live = Term.asking(Term.landed(Term.started(Ok(Term.Session.({ token: "t", mac: Bool.True }))), Fresh(g)))
	Term.session_of(live).is_ok() and Term.session_of(Starting).is_err() and Term.on_mac(Term.asking(live)) and !(Term.on_mac(Starting))
		and Term.modes(live) == g.modes and Term.modes(Idle) == { bracketed: Bool.False, cursor_keys: Bool.False }
}

# A 409 from the port names the other release's protocol and how to stop
# it on the window's system; any other answer is not a stride-term of
# another release
expect {
	older = Term.release_text(409, ["Content-Type: text/plain", "stride-term-protocol: 1"], Mac)
	newer = Term.release_text(409, ["Stride-Term-Protocol: 3"], Posix)
	on_windows = Term.release_text(409, ["Stride-Term-Protocol: 1"], Windows)
	match older {
		Ok(s) => Str.contains(s, "an older stride-term") and Str.contains(s, "(protocol 1; this window speaks ${Term.protocol})") and Str.contains(s, "pkill -f stride-term")
		Err(_) => Bool.False
	}
		and (
			match newer {
				Ok(s) => Str.contains(s, "a newer stride-term") and Str.contains(s, "pkill -f stride-term")
				Err(_) => Bool.False
			}
		)
		and (
			match on_windows {
				Ok(s) => Str.contains(s, "Stop-Process -Name stride-term") and !(Str.contains(s, "pkill"))
				Err(_) => Bool.False
			}
		)
		and Term.release_text(200, ["Stride-Term-Protocol: 1"], Mac) == Err(NotOther)
		and Term.release_text(401, [], Windows) == Err(NotOther)
}

# a running helper is reused only for the very program it was launched
# with, and a helper with no record of its program is not reused
expect {
	shell = ["sh", "-i"]
	claude = ["sh", "-c", "x", "sh", "/h/.stride/coach", "claude code", "claude", "hi"]
	Term.reused(Term.program_text(shell), shell) and !(Term.reused(Term.program_text(shell), claude)) and !(Term.reused("", shell)) and Term.wait_ms == 10000
		and Term.program_text(["ab", "c"]) != Term.program_text(["a", "bc"]) and Term.program_text(["a b"]) != Term.program_text(["a", "b"])
}
