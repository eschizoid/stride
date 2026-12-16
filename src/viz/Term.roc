import rr.App
import rr.Files
import http.Request
import http.Response
import Digest
import TermGrid
import net.Headers
import Platform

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
	# session file, the ready word and the exit codes. The ports are the
	# window's: its network grant names each of them, and the window passes
	# them at launch. The helper listens on the first one no other program
	# holds and names it in its ready line and its session file, where the
	# window reads it, so two windows, or a test run beside the athlete's
	# own window, each reach a helper of their own.
	protocol : Str
	protocol = "4"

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

	# The loopback ports a helper may listen on: sixteen, from 47821, room
	# for as many windows and test runs on one machine at once.
	port_first : U64
	port_first = 47821

	port_count : U64
	port_count = 16

	ports : List(U64)
	ports = List.map_with_index(List.repeat(0.U8, port_count), |_, i| port_first + i)

	# the ports as the launch passes them, `<first>-<last>`
	ports_arg : Str
	ports_arg = "${U64.to_str(port_first)}-${U64.to_str(port_first + port_count - 1)}"

	# the origin of the helper on a port
	origin_of : U64 -> Str
	origin_of = |p| "http://127.0.0.1:${U64.to_str(p)}"

	# the origins the window's HttpOrigin grants name, one a port
	origins : List(Str)
	origins = List.map(ports, origin_of)

	# a port a session file or a ready line names, when it is one of the
	# window's
	port_of : Str -> Try(U64, [NotOurs])
	port_of = |text|
		match U64.from_str(text) {
			Ok(p) if List.contains(ports, p) => Ok(p)
			_ => Err(NotOurs)
		}

	# The helper, as the window's Command grants name it: the `stride-term`
	# the launcher puts on the PATH, and otherwise the build in a dev
	# checkout, which `just term` writes under the launch directory
	# (helper_choice).
	dev_helper : Str
	dev_helper = "term/zig-out/bin/stride-term"

	helper : Str
	helper = "stride-term"

	# How long one exchange may take. A grid is a few tens of kilobytes on
	# loopback; an answer this late is a helper that has stopped.
	request_ms : U64
	request_ms = 2000

	# How long the launch may take: the helper binds, starts itself apart,
	# writes its session file and starts the program before it answers.
	launch_ms : U64
	launch_ms = 10000

	Size : { cols : U64, rows : U64 }

	# The window's terminal: not started, starting, live, or stopped, with
	# the reason in words. A live terminal holds the last screen the helper
	# sent, whether a poll is out, the rows the panel shows (`scroll`), and
	# the rows the last poll asked for (`shown`), which the screen it holds
	# answers once that poll lands.
	Link : [Idle, Starting, Live({ session : Session, grid : TermGrid.Grid, asking : Bool, scroll : Scroll, shown : Scroll }), Gone(Str)]

	# The rows the panel shows: the live screen, or the screen's worth from
	# a row of the history on (protocol.zig's `/grid?top=`). A row is
	# counted from the oldest the helper keeps, so new output scrolling the
	# live screen on leaves the rows the athlete reads where they are.
	Scroll : [Bottom, From(U64)]

	# a helper the window has proven holds its token, the port it listens
	# on, and whether the window's keyboard is the Command one
	# (Platform.command_keys), which decides the paste chord and what Alt
	# sends
	Session :: { token : Str, port : U64, command : Bool }.{
		is_eq : Session, Session -> Bool
		is_eq = |Session.(a), Session.(b)| a.token == b.token and a.port == b.port

		uses_command : Session -> Bool
		uses_command = |Session.(s)| s.command
	}

	# what a poll brought: the screen unchanged, a new one, or why the
	# helper can no longer be reached
	Answer : [Same, Fresh(TermGrid.Grid), Lost(Str)]

	live_of : Session, TermGrid.Grid -> Link
	live_of = |s, g| Live({ session: s, grid: g, asking: Bool.False, scroll: Bottom, shown: Bottom })

	# the terminal once a start has answered
	started : Try(Session, Str) -> Link
	started = |st|
		match st {
			Ok(s) => live_of(s, TermGrid.empty)
			Err(why) => Gone(why)
		}

	# the terminal once a poll has answered: a new screen replaces the
	# last, the same screen keeps it, and a lost helper stops the terminal
	# with what happened and how to start it again (lost_text); an answer
	# that finds the terminal no longer live changes nothing
	landed : Link, Answer -> Link
	landed = |link, ans|
		match link {
			Live(l) =>
				match ans {
					Same => Live({ ..l, asking: Bool.False })
					Fresh(g) => Live({ ..l, grid: g, asking: Bool.False })
					Lost(why) => Gone(lost_text(why))
				}
			other => other
		}

	# What the panel says once the helper is lost: that the coach's
	# terminal stopped and why, and that hiding and showing the panel
	# starts it again (UpdateCoach.step!), where the agent picks up its last
	# conversation unless config coach_resume is off (Agent.start_of).
	lost_text : Str -> Str
	lost_text = |why| {
		said = Str.trim(why)
		reason = if (Str.ends_with(said, ".")) Str.drop_suffix(said, ".") else said
		"The coach's terminal stopped: ${reason}. Hide the panel and show it again (Ctrl+` or the coach button) to start it again; the coach picks up its last conversation unless coach_resume is off."
	}

	# a live terminal holding a screen with no helper behind it, whose empty
	# token no helper takes, with the Command keyboard or the other: what
	# the gate lays the view out over
	drawn : TermGrid.Grid, Bool -> Link
	drawn = |g, command| live_of(Session.({ token: "", port: 0, command }), g)

	# the session a live terminal types through, whether or not a poll is out
	session_of : Link -> Try(Session, [NotLive])
	session_of = |link|
		match link {
			Live(l) => Ok(l.session)
			_ => Err(NotLive)
		}

	# whether a live terminal's window has the Command keyboard; false until
	# it is live
	command_keys : Link -> Bool
	command_keys = |link|
		match link {
			Live(l) => Session.uses_command(l.session)
			_ => Bool.False
		}

	# the input modes the program on a live terminal has set
	modes : Link -> TermGrid.Modes
	modes = |link|
		match link {
			Live(l) => l.grid.modes
			_ => TermGrid.empty.modes
		}

	# the screen a live terminal holds, and the empty screen before then
	grid_of : Link -> TermGrid.Grid
	grid_of = |link|
		match link {
			Live(l) => l.grid
			_ => TermGrid.empty
		}

	# The terminal with its rows moved `delta` rows, back through the
	# history for a negative delta: from the rows the screen it holds shows,
	# so a move made while a poll is out moves from what the athlete sees.
	# A move past the history's oldest row stops there, and one that reaches
	# the live screen follows it again.
	scrolled : Link, I64 -> Link
	scrolled = |link, delta|
		match link {
			Live(l) if delta != 0 and TermGrid.has_history(l.grid) => {
				at = (U64.to_i64_try(l.grid.top) ?? 0) + delta
				row = if (at <= 0) 0 else (I64.to_u64_try(at) ?? 0)
				Live({ ..l, scroll: if (row >= TermGrid.live_top(l.grid)) Bottom else From(row) })
			}
			other => other
		}

	# the terminal back on its live screen, as a key sent to the program
	# brings it
	to_bottom : Link -> Link
	to_bottom = |link|
		match link {
			Live(l) => Live({ ..l, scroll: Bottom })
			other => other
		}

	# What a poll of a live terminal with no poll out sends: the session, the
	# screen it holds, the rows to ask for, and the generation to ask past,
	# 0 when the rows asked for are not the rows the screen holds, so the
	# helper sends them whether or not the terminal has changed.
	pollable : Link -> Try({ session : Session, grid : TermGrid.Grid, scroll : Scroll, gen : U32 }, [NotPollable])
	pollable = |link|
		match link {
			Live(l) if !(l.asking) => Ok({ session: l.session, grid: l.grid, scroll: l.scroll, gen: if (l.scroll == l.shown) l.grid.gen else 0 })
			_ => Err(NotPollable)
		}

	# the terminal with a poll out for the rows it shows
	asking : Link -> Link
	asking = |link|
		match link {
			Live(l) => Live({ ..l, asking: Bool.True, shown: l.scroll })
			other => other
		}

	is_token : Str -> Bool
	is_token = |s| {
		b = Str.to_utf8(s)
		List.len(b) == 32 and List.all(b, |c| (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f'))
	}

	# The 32 lowercase hexadecimal characters printed for 16 random bytes
	# (Platform.random_text!), or Unread when the output is anything else: a
	# source that failed gives no token rather than a weak one.
	hex_of : Str -> Try(Str, [Unread])
	hex_of = |out| {
		kept = Str.from_utf8_lossy(List.keep_if(Str.to_utf8(out), |c| c != ' ' and c != '\n' and c != '\r' and c != '\t'))
		if (is_token(kept)) Ok(kept) else Err(Unread)
	}

	# 128 bits from the operating system, as a token or a nonce
	random_hex! : App.Io, Platform.System => Try(Str, Str)
	random_hex! = |io, system| {
		failed = "the window could not read 16 random bytes from ${Platform.random_source(system)}"
		match Platform.random_text!(io, system) {
			Ok(out) =>
				match hex_of(out) {
					Ok(h) => Ok(h)
					Err(_) => Err(failed)
				}
			Err(_) => Err(failed)
		}
	}

	# the answer only a holder of the token can give to a nonce
	answer_for : Str, Str -> Str
	answer_for = |token, nonce| Digest.hex(Digest.hmac(Str.to_utf8(token), Str.to_utf8(nonce)))

	# A session file's line, `stride-term <protocol> <port> <pid> <token>`,
	# as its token and port, when it names this window's protocol and one
	# of its ports.
	session_token : Str -> Try({ token : Str, port : U64 }, [Unread])
	session_token = |text|
		match List.keep_if(Str.split_on(Str.trim(text), " "), |w| w != "") {
			[w, p, pt, _, token] if w == ready_word and p == protocol and is_token(token) =>
				match port_of(pt) {
					Ok(port) => Ok({ token, port })
					Err(_) => Err(Unread)
				}
			_ => Err(Unread)
		}

	# the port the ready line the launching process prints, `stride-term
	# <protocol> <port> <pid>`, names, when it is in this window's protocol
	# and one of its ports
	ready : Str -> Try(U64, [NotReady])
	ready = |out|
		match List.keep_if(Str.split_on(Str.trim(out), " "), |w| w != "") {
			[w, p, pt, _] if w == ready_word and p == protocol =>
				match port_of(pt) {
					Ok(port) => Ok(port)
					Err(_) => Err(NotReady)
				}
			_ => Err(NotReady)
		}

	request : U64, Str, Str -> Request
	request = |port, method_path, token| {
		base = Request.from_method(GET).with_uri(Str.concat(origin_of(port), method_path)).with_timeout(TimeoutMilliseconds(request_ms)).add_header(version_header, protocol)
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
	# fresh nonce and no token, and its answer is checked here. The check is
	# plain string equality, which needs no constant time: the answer is
	# never secret from the process that sent it, a timing difference could
	# tell that process only how much of one nonce's answer it guessed, and
	# the window checks one answer per nonce and sends that port nothing
	# after a wrong one.
	proven! : App.Io, Platform.System, U64, Str => Try({}, Str)
	proven! = |io, system, port, token| {
		nonce = random_hex!(io, system)?
		match send_twice!(io, request(port, "/challenge?nonce=${nonce}", "")) {
			Ok(r) if Response.status(r) == 200 and Str.from_utf8_lossy(Response.body(r)) == answer_for(token, nonce) => Ok({})
			Ok(_) => Err("the program on 127.0.0.1:${U64.to_str(port)} did not prove it is the window's stride-term, so the window sent it nothing")
			Err(_) => Err("stride-term did not answer on 127.0.0.1:${U64.to_str(port)}")
		}
	}

	# the session file's token and port, when the athlete's directory holds one
	stored_token! : App.Io, Str => Try({ token : Str, port : U64 }, [Unread])
	stored_token! = |io, dir|
		match (io.files().open_dir_read!(dir), Files.RelativePath.from_str(session_file)) {
			(Ok(d), Ok(p)) =>
				match d.read_bytes!(p) {
					Ok(b) => session_token(Str.from_utf8_lossy(b))
					Err(_) => Err(Unread)
				}
			_ => Err(Unread)
		}

	# The helper to run, given whether the PATH holds a stride-term and
	# whether the launch directory holds the build `just term` leaves. A
	# package's launcher puts the package's own folder first on the PATH,
	# so a stride-term the PATH holds is the package's and wins; the build
	# under the launch directory runs only when the PATH holds none, as in
	# a dev checkout. A launcher's launch directory is the home, so a
	# term/zig-out/bin/stride-term left there never shadows the package's.
	# Either is run by the name the window's grant gives it; Windows finds
	# the .exe of either name itself.
	helper_choice : Bool, Bool -> Str
	helper_choice = |on_path, dev_built| if (on_path) helper else if (dev_built) dev_helper else helper

	# whether the window's PATH holds a stride-term; a search that cannot
	# run finds none
	on_path! : App.Io, Platform.System => Bool
	on_path! = |io, system| Str.trim(Platform.helper_search!(io, system)) == helper

	# whether the launch directory holds the build `just term` leaves
	dev_built! : App.Io, Platform.System => Bool
	dev_built! = |io, system|
		match (io.files().open_working_directory_read!(), Files.RelativePath.from_str(Platform.program_file(system, dev_helper))) {
			(Ok(d), Ok(p)) =>
				match d.stat!(At(p)) {
					Ok(md) if md.kind == File => Bool.True
					_ => Bool.False
				}
			_ => Bool.False
		}

	helper_path! : App.Io, Platform.System => Str
	helper_path! = |io, system| helper_choice(on_path!(io, system), dev_built!(io, system))

	# Starts the helper with `program` on a terminal `size` big, or reuses
	# the one the session file in the athlete's directory names when it runs
	# that same program. A helper running another program is left to exit,
	# and a new one launched once it has. Either way the window sends the
	# token and a keystroke only to a helper that has answered its
	# challenge. Err carries the reason in words.
	start! : App.Io, Platform.System, Str, Size, List(Str) => Try(Session, Str)
	start! = |io, system, dir, size, program|
		match stored_token!(io, dir) {
			Ok(t) if proven!(io, system, t.port, t.token).is_ok() =>
				if reused(stored_program!(io, dir), program) {
					Ok(Session.({ token: t.token, port: t.port, command: Platform.command_keys(system) }))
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
	# The helper exits once the window that started it has ended and no
	# authenticated request has reached it for its idle time, and removes
	# its session file; this window sends it none.
	wait_ms : U64
	wait_ms = 10000

	# why a helper running another program outlasted the wait: the window
	# that started it still runs, or another window still polls it
	replace_text : Str
	replace_text = "The coach terminal still runs another program for another Stride window. Close that window, then close and reopen the panel."

	outlived! : App.Io, Platform.System, Str => Try({}, Str)
	outlived! = |io, system, dir|
		if (Platform.gone!(io, system, "${dir}/${session_file}", wait_ms)) Ok({}) else Err(replace_text)

	launch! : App.Io, Platform.System, Str, Size, List(Str) => Try(Session, Str)
	launch! = |io, system, dir, size, program| {
		token = random_hex!(io, system)?
		path = helper_path!(io, system)
		args = List.concat([protocol, ports_arg, dir, U64.to_str(size.cols), U64.to_str(size.rows)], program)
		match io.commands().run_utf8!({ program: path, args, envs: [{ name: token_env, value: token }], timeout_ms: launch_ms }) {
			Ok(o) if o.status == Exited(0) =>
				match ready(o.stdout) {
					Ok(port) => {
						proven!(io, system, port, token)?
						kept!(io, dir, program)
						Ok(Session.({ token, port, command: Platform.command_keys(system) }))
					}
					Err(_) => Err("${path} ended without naming a port the window may reach")
				}
			Ok(o) if o.status == Exited(exit_port_taken) =>
				match other_release!(io, system) {
					Ok(why) => Err(why)
					Err(_) => Err(if (Str.trim(o.stderr) != "") Str.trim(o.stderr) else "every port of 127.0.0.1:${ports_arg} is held by another program")
				}
			Ok(o) =>
				if (Str.trim(o.stderr) != "") Err(Str.trim(o.stderr))
				else Err("${path} ended without starting the terminal")
			Err(CommandNotFound) => Err("${path} is not installed; `just term` builds it")
			Err(PermissionDenied) => Err("the window does not declare ${path}")
			Err(Timeout(_)) => Err("${path} did not start within ${U64.to_str(launch_ms // 1000)} seconds")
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

	# When every port is held, the first may hold a stride-term from another
	# release, which answers a request in this window's protocol with 409
	# and its own version in the protocol header. Asked with a fresh nonce
	# and no token, it says which.
	other_release! : App.Io, Platform.System => Try(Str, [NotOther])
	other_release! = |io, system|
		match random_hex!(io, system) {
			Ok(nonce) =>
				match io.http().send!(request(port_first, "/challenge?nonce=${nonce}", "")) {
					Ok(r) => release_text(Response.status(r), List.map(Response.headers(r), |h| h.to_str()), Platform.stop_command(system))
					Err(_) => Err(NotOther)
				}
			Err(_) => Err(NotOther)
		}

	# the sentence for a 409 from the port: a stride-term of another
	# protocol, older or newer, holds it, and how to stop it, by `stop`, the
	# system's command that ends every stride-term (Platform.stop_command)
	release_text : U16, List(Str), Str -> Try(Str, [NotOther])
	release_text = |status, lines, stop|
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
			Ok("127.0.0.1:${U64.to_str(port_first)} is held by ${age} stride-term from another stride release${named}. It exits shortly after the window that started it quits: quit that Stride window, or end it with `${stop}`, then open the panel again.")
		}

	# Asks for the rows `scroll` names past generation `gen`. When the
	# terminal is not `want` big, it is resized first and the whole screen
	# asked for.
	poll! : App.Io, Session, U32, Scroll, Size, Size => Answer
	poll! = |io, Session.(s), gen, scroll, have, want| {
		resized = want != have and (resize!(io, Session.(s), want)).is_ok()
		ask = if (resized) 0 else gen
		match send_twice!(io, request(s.port, grid_path(ask, scroll), s.token)) {
			Ok(r) => answer_of(Response.status(r), Response.body(r))
			Err(_) => Lost("stride-term no longer answers on 127.0.0.1:${U64.to_str(s.port)}")
		}
	}

	# the grid route asking past generation `gen` for the rows `scroll` names
	grid_path : U32, Scroll -> Str
	grid_path = |gen, scroll|
		match scroll {
			Bottom => "/grid?gen=${U32.to_str(gen)}"
			From(row) => "/grid?gen=${U32.to_str(gen)}&top=${U64.to_str(row)}"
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
		req = request(s.port, "/input", s.token).with_method(POST).with_body(bytes)
		match io.http().send!(req) {
			Ok(r) if Response.status(r) == 204 => Ok({})
			Ok(r) => Err(Str.trim(Str.from_utf8_lossy(Response.body(r))))
			Err(_) => Err("stride-term did not take the input")
		}
	}

	resize! : App.Io, Session, Size => Try({}, Str)
	resize! = |io, Session.(s), size| {
		req = request(s.port, "/resize?cols=${U64.to_str(size.cols)}&rows=${U64.to_str(size.rows)}", s.token).with_method(POST)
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

# the challenge's answer is protocol.zig's: HMAC-SHA256 of the nonce's
# characters keyed by the token's, as lowercase hexadecimal, which RFC
# 4231's case 2 pins
expect Term.answer_for("Jefe", "what do ya want for nothing?") == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"

# a session file names this window's protocol and one of its ports, read
# back as its token and port, or it is not reused
expect {
	t = "00112233445566778899aabbccddeeff"
	p = Term.protocol
	Term.session_token("stride-term ${p} 47821 4242 ${t}\n") == Ok({ token: t, port: 47821 })
		and Term.session_token("stride-term ${p} 47836 4242 ${t}\n") == Ok({ token: t, port: 47836 })
		and Term.session_token("stride-term 1 47821 4242 ${t}\n") == Err(Unread)
		and Term.session_token("stride-term ${p} 47837 4242 ${t}\n") == Err(Unread)
		and Term.session_token("stride-term ${p} 40000 4242 ${t}\n") == Err(Unread)
		and Term.session_token("stride-term ${p} 47821 4242 0011\n") == Err(Unread)
		and Term.session_token("stride-term ${p} 47821 4242 ${t} x\n") == Err(Unread)
		and Term.session_token("") == Err(Unread)
}
# the PATH's helper, which a package's launcher puts first, wins over a
# build under the launch directory, which runs only when the PATH has none
expect Term.helper_choice(Bool.True, Bool.True) == "stride-term" and Term.helper_choice(Bool.False, Bool.True) == "term/zig-out/bin/stride-term" and Term.helper_choice(Bool.True, Bool.False) == "stride-term" and Term.helper_choice(Bool.False, Bool.False) == "stride-term"

# the ready line names the port the helper bound, one of the window's
expect Term.ready("stride-term ${Term.protocol} 47821 4242\n") == Ok(47821) and Term.ready("stride-term ${Term.protocol} 47830 4242\n") == Ok(47830) and Term.ready("stride-term ${Term.protocol} 47837 4242\n") == Err(NotReady) and Term.ready("stride-term 1 47821 4242") == Err(NotReady) and Term.ready("") == Err(NotReady)

# the launch passes every port the grant names, sixteen from 47821, as one
# range, and each port's origin is loopback on it
expect Term.ports_arg == "47821-47836" and List.len(Term.ports) == 16 and List.first(Term.origins) == Ok("http://127.0.0.1:47821") and List.last(Term.origins) == Ok("http://127.0.0.1:47836")

# a grid request's reply: 204 is the same screen, 200 a new one, and
# anything else ends the session with the helper's own sentence
expect {
	grid = List.concat([1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0], ['x', 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0])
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
	s = Term.Session.({ token: "t", port: 47821, command: Bool.False })
	live = Term.started(Ok(s))
	g = { ..TermGrid.empty, cols: 2, rows: 1, gen: 5 }
	out = Term.asking(live)
	Term.pollable(out).is_err() and Term.pollable(live).is_ok()
		and Term.landed(out, Fresh(g)) == Live({ session: s, grid: g, asking: Bool.False, scroll: Bottom, shown: Bottom })
		and Term.landed(Term.landed(out, Fresh(g)), Same) == Live({ session: s, grid: g, asking: Bool.False, scroll: Bottom, shown: Bottom })
		and Term.landed(out, Lost("gone")) == Gone(Term.lost_text("gone"))
}

# a lost helper says what happened in words, the helper's sentence or the
# window's, and how to start the terminal again, without a doubled stop
expect {
	t = Term.lost_text("stride-term no longer answers on 127.0.0.1:47821")
	Str.starts_with(t, "The coach's terminal stopped: stride-term no longer answers on 127.0.0.1:47821. ")
		and Str.contains(t, "Hide the panel and show it again (Ctrl+` or the coach button) to start it again")
		and Str.contains(t, "picks up its last conversation unless coach_resume is off")
		and Str.starts_with(Term.lost_text("stride-term: out of memory.\n"), "The coach's terminal stopped: stride-term: out of memory. Hide")
}

# The wheel and the page keys move the rows shown from the rows the
# screen holds, stop at the history's oldest row, and follow the live
# screen again once they reach it; a screen with no history does not
# move, and a key sent to the program brings the live screen back
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 10, gen: 5, total: 50, top: 40 }
	live = Term.drawn(g, Bool.False)
	scroll = |link|
		match link {
			Live(l) => l.scroll
			_ => Bottom
		}
	scroll(Term.scrolled(live, -3)) == From(37) and scroll(Term.scrolled(live, -100)) == From(0) and scroll(Term.scrolled(live, 3)) == Bottom
		and scroll(Term.scrolled(Term.drawn({ ..g, top: 30 }, Bool.False), 5)) == From(35) and scroll(Term.scrolled(Term.drawn({ ..g, top: 30 }, Bool.False), 10)) == Bottom
		and scroll(Term.scrolled(Term.drawn({ ..g, total: 10, top: 0 }, Bool.False), -3)) == Bottom
		and scroll(Term.to_bottom(Term.scrolled(live, -3))) == Bottom and Term.scrolled(Idle, -3) == Idle
}

# A poll asks for the rows the panel shows: past the screen's generation
# while the screen it holds shows them, and from generation 0 once they
# change, until the poll that asked for them is out
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 10, gen: 5, total: 50, top: 40 }
	live = Term.drawn(g, Bool.False)
	back = Term.scrolled(live, -3)
	ask = |link| Term.pollable(link) ?? { session: Term.Session.({ token: "", port: 0, command: Bool.False }), grid: g, scroll: Bottom, gen: 99 }
	(ask(live)).gen == 5 and (ask(live)).scroll == Bottom
		and (ask(back)).gen == 0 and (ask(back)).scroll == From(37)
		and (ask(Term.landed(Term.asking(back), Fresh({ ..g, top: 37, gen: 6 })))).gen == 6
		and (ask(Term.landed(Term.asking(back), Same))).gen == 5
		and Term.grid_path(5, Bottom) == "/grid?gen=5" and Term.grid_path(0, From(37)) == "/grid?gen=0&top=37"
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
# and reads its modes and keyboard from it; a terminal not yet live has no
# modes set and no Command keyboard
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 1, modes: { ..TermGrid.modes_of(0), bracketed: Bool.True } }
	live = Term.asking(Term.landed(Term.started(Ok(Term.Session.({ token: "t", port: 47821, command: Bool.True }))), Fresh(g)))
	Term.session_of(live).is_ok() and Term.session_of(Starting).is_err() and Term.command_keys(Term.asking(live)) and !(Term.command_keys(Starting))
		and Term.modes(live) == g.modes and Term.modes(Idle) == TermGrid.modes_of(0)
}

# A 409 from the port names the other release's protocol and how to stop
# it, with the stop command of every system; any other answer is not a
# stride-term of another release
expect {
	stop = "pkill -f stride-term"
	older = Term.release_text(409, ["Content-Type: text/plain", "stride-term-protocol: 1"], stop)
	newer = Term.release_text(409, ["Stride-Term-Protocol: ${U64.to_str((U64.from_str(Term.protocol) ?? 0) + 1)}"], stop)
	match older {
		Ok(s) => Str.contains(s, "an older stride-term") and Str.contains(s, "(protocol 1; this window speaks ${Term.protocol})") and Str.contains(s, "`${stop}`")
		Err(_) => Bool.False
	}
		and (
			match newer {
				Ok(s) => Str.contains(s, "a newer stride-term") and Str.contains(s, "`${stop}`")
				Err(_) => Bool.False
			}
		)
		and List.all(Platform.systems, |sys| Str.contains((Term.release_text(409, ["Stride-Term-Protocol: 1"], Platform.stop_command(sys))) ?? "", "`${Platform.stop_command(sys)}`"))
		and Term.release_text(200, ["Stride-Term-Protocol: 1"], stop) == Err(NotOther)
		and Term.release_text(401, [], stop) == Err(NotOther)
}

# a running helper is reused only for the very program it was launched
# with, and a helper with no record of its program is not reused
expect {
	shell = ["sh", "-i"]
	claude = ["sh", "-c", "x", "sh", "/h/.stride/coach", "claude code", "claude", "hi"]
	Term.reused(Term.program_text(shell), shell) and !(Term.reused(Term.program_text(shell), claude)) and !(Term.reused("", shell)) and Term.wait_ms == 10000
		and Term.program_text(["ab", "c"]) != Term.program_text(["a", "bc"]) and Term.program_text(["a b"]) != Term.program_text(["a", "b"])
}
