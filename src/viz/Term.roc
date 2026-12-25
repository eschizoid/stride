import rr.App
import rr.Files
import rr.Tcp
import Digest
import TermGrid
import Platform

Term :: [].{
	# ── the coach terminal's transport ─────────────────────────────────────
	# The only code that talks to stride-term, the helper that holds the
	# coach's terminal (term/, ADR 0027). The window sees a Session and the
	# calls that start it, read its next screen and send it frames. How the
	# helper is reached, the port, the token and the challenge stay here, so
	# a terminal facility in the platform could replace the loopback hop
	# without touching what draws the grid.
	#
	# The values the two sides share are term/src/protocol.zig's: the
	# protocol version, the frames and their kinds, the variable the token
	# travels in, the session file, the ready word and the exit codes. The
	# ports are the window's: its network grant names each of them, and the
	# window passes them at launch. The helper listens on the first one no
	# other program holds and names it in its ready line and its session
	# file, where the window reads it, so two windows, or a test run beside
	# the athlete's own window, each reach a helper of their own.
	#
	# The window holds one connection to its helper. A task waits on it for
	# the next frame, which is a grid the helper sends once the terminal
	# has changed since the generation the window's last want named; the
	# window's keys, wants and resizes go out on it one write at a time.
	protocol : Str
	protocol = "6"

	token_env : Str
	token_env = "STRIDE_TERM_TOKEN"

	session_file : Str
	session_file = "term-session"

	ready_word : Str
	ready_word = "stride-term"

	exit_port_taken : I64
	exit_port_taken = 3

	# the kind byte of each frame (protocol.zig's Kind)
	kind_hello : U8
	kind_hello = 1

	kind_token : U8
	kind_token = 2

	kind_want : U8
	kind_want = 3

	kind_input : U8
	kind_input = 4

	kind_resize : U8
	kind_resize = 5

	kind_answer : U8
	kind_answer = 64

	kind_refused : U8
	kind_refused = 65

	kind_grid : U8
	kind_grid = 66

	# a want's scrollback row that asks for the live screen
	live_rows : U32
	live_rows = 0xffff_ffff

	# The longest payload the window reads in one frame (protocol.zig's
	# max_side and max_unproven_frame): before the token is shown, room for
	# an answer or a refusal's sentence, and from then on the grid of the
	# largest terminal. A longer frame is not one its stride-term sends.
	max_unproven_frame : U64
	max_unproven_frame = 1024

	max_side : U64
	max_side = 1000

	max_grid_frame : U64
	max_grid_frame = TermGrid.header_len + max_side * max_side * TermGrid.cell_len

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

	# the loopback address and port of the helper on a port, as the window's
	# TcpConnect grants name it
	address_of : U64 -> { host : Str, port : U16 }
	address_of = |p| { host: "127.0.0.1", port: U64.to_u16_wrap(p) }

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

	# How long the challenge's answer and the rest of a frame already begun
	# may take. A grid is a few tens of kilobytes on loopback; an answer this
	# late is a helper that has stopped.
	request_ms : U64
	request_ms = 2000

	# How long the launch may take: the helper binds, starts itself apart,
	# writes its session file and starts the program before it answers.
	launch_ms : U64
	launch_ms = 10000

	Size : { cols : U64, rows : U64 }

	# The window's terminal: not started, starting, live, or stopped, with
	# the reason in words. A live terminal holds the last screen the helper
	# sent; whether a task waits for its next frame (`reading`); whether a
	# want is out (`asking`); the rows the panel shows (`scroll`) and the
	# rows the last want asked for (`shown`), which the screen it holds
	# answers once that want's grid lands; and the size the window last
	# asked the terminal to be (`sized`).
	Link : [Idle, Starting, Live({ session : Session, grid : TermGrid.Grid, reading : Bool, asking : Bool, scroll : Scroll, shown : Scroll, sized : Size }), Gone(Str)]

	# The rows the panel shows: the live screen, or the screen's worth from
	# a row of the history on (protocol.zig's want). A row is counted from
	# the oldest the helper keeps, so new output scrolling the live screen
	# on leaves the rows the athlete reads where they are.
	Scroll : [Bottom, From(U64)]

	# a helper the window has proven holds its token, the port it listens
	# on, the connection to it, the size it was started at (0 by 0 for a
	# helper the window reuses, whose size it does not know), and whether
	# the window's keyboard is the Command one (Platform.command_keys),
	# which decides the paste chord and what Alt sends
	Session :: { token : Str, port : U64, conn : Tcp.Connection, size : Size, command : Bool }.{
		is_eq : Session, Session -> Bool
		is_eq = |Session.(a), Session.(b)| a.token == b.token and a.port == b.port

		uses_command : Session -> Bool
		uses_command = |Session.(s)| s.command
	}

	# what a read of the connection brought: a new screen, or why the
	# helper can no longer be reached
	Answer : [Fresh(TermGrid.Grid), Lost(Str)]

	live_of : Session, TermGrid.Grid -> Link
	live_of = |Session.(s), g| Live({ session: Session.(s), grid: g, reading: Bool.False, asking: Bool.False, scroll: Bottom, shown: Bottom, sized: s.size })

	# the terminal once a start has answered
	started : Try(Session, Str) -> Link
	started = |st|
		match st {
			Ok(s) => live_of(s, TermGrid.empty)
			Err(why) => Gone(why)
		}

	# the terminal once a read has answered: a new screen replaces the last
	# and answers the want that was out, and a lost helper stops the
	# terminal with what happened and how to start it again (lost_text); an
	# answer that finds the terminal no longer live changes nothing
	landed : Link, Answer -> Link
	landed = |link, ans|
		match link {
			Live(l) =>
				match ans {
					Fresh(g) => Live({ ..l, grid: g, reading: Bool.False, asking: Bool.False })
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
	drawn = |g, command| live_of(Session.({ token: "", port: 0, conn: Tcp.Connection.stub, size: { cols: g.cols, rows: g.rows }, command }), g)

	# the session a live terminal types through, whether or not a want is out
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
	# so a move made while a want is out moves from what the athlete sees.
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

	# whether the panel shows a live terminal's live screen, the cells the
	# program draws, rather than rows of its history
	on_live_screen : Link -> Bool
	on_live_screen = |link|
		match link {
			Live(l) => l.scroll == Bottom and TermGrid.back(l.grid) == 0
			_ => Bool.False
		}

	# the terminal back on its live screen, as a key sent to the program
	# brings it
	to_bottom : Link -> Link
	to_bottom = |link|
		match link {
			Live(l) => Live({ ..l, scroll: Bottom })
			other => other
		}

	# What a want from a live terminal sends: the rows to ask for, and the
	# generation to ask past, 0 when the rows asked for are not the rows the
	# screen holds, so the helper sends them at once. A want goes when none
	# is out, or when the rows the panel shows are not the ones the want out
	# asked for, which the helper then answers in its place.
	pollable : Link -> Try({ scroll : Scroll, gen : U32 }, [NotPollable])
	pollable = |link|
		match link {
			Live(l) if !(l.asking) or l.scroll != l.shown => Ok({ scroll: l.scroll, gen: if (l.scroll == l.shown) l.grid.gen else 0 })
			_ => Err(NotPollable)
		}

	# the terminal with a want out for the rows it shows
	asking : Link -> Link
	asking = |link|
		match link {
			Live(l) => Live({ ..l, asking: Bool.True, shown: l.scroll })
			other => other
		}

	# a live terminal no task reads yet, and the session to read it through
	readable : Link -> Try(Session, [NotReadable])
	readable = |link|
		match link {
			Live(l) if !(l.reading) => Ok(l.session)
			_ => Err(NotReadable)
		}

	# the terminal with a task reading its connection
	reading : Link -> Link
	reading = |link|
		match link {
			Live(l) => Live({ ..l, reading: Bool.True })
			other => other
		}

	# The size to resize a live terminal to: the size the panel asks for
	# once it has settled (settled), when that is not the size last asked
	# for and holds a cell.
	resize_due : Link, Want, U64 -> Try(Size, [NoResize])
	resize_due = |link, w, now|
		match link {
			Live(l) => {
				to = settled(w, l.sized, now)
				if (to != l.sized and to.cols > 0 and to.rows > 0) Ok(to) else Err(NoResize)
			}
			_ => Err(NoResize)
		}

	# the terminal once a resize to `size` has been sent
	resized : Link, Size -> Link
	resized = |link, size|
		match link {
			Live(l) => Live({ ..l, sized: size })
			other => other
		}

	# ── frames ─────────────────────────────────────────────────────────────
	# protocol.zig's: a little-endian u32 counting what follows it, a kind
	# byte, then the kind's payload
	le16 : U64 -> List(U8)
	le16 = |v| [U64.to_u8_wrap(v % 256), U64.to_u8_wrap(v // 256 % 256)]

	le32 : U64 -> List(U8)
	le32 = |v| List.concat(le16(v % 65536), le16(v // 65536 % 65536))

	frame : U8, List(U8) -> List(U8)
	frame = |kind, payload| List.join([le32(List.len(payload) + 1), [kind], payload])

	# the frame asking for the rows `scroll` names past generation `gen`
	want_frame : U32, Scroll -> List(U8)
	want_frame = |gen, scroll| {
		top = match scroll {
			Bottom => U32.to_u64(live_rows)
			From(row) => U64.min(row, U32.to_u64(live_rows) - 1)
		}
		frame(kind_want, List.concat(le32(U32.to_u64(gen)), le32(top)))
	}

	resize_frame : Size -> List(U8)
	resize_frame = |size| frame(kind_resize, List.concat(le16(size.cols), le16(size.rows)))

	# typed bytes as a frame, and nothing for nothing typed
	input_frame : List(U8) -> List(U8)
	input_frame = |bytes| if (List.is_empty(bytes)) [] else frame(kind_input, bytes)

	hello_frame : Str -> List(U8)
	hello_frame = |nonce| frame(kind_hello, List.concat(le16(U16.to_u64(protocol_number)), Str.to_utf8(nonce)))

	# the protocol as the hello names it
	protocol_number : U16
	protocol_number = U16.from_str(protocol) ?? 0

	# a frame's payload length and kind from its first five bytes, when it
	# is one the window reads: a length word that does not count the kind
	# byte, or that counts a payload longer than `limit`, is no frame
	head_of : List(U8), U64 -> Try({ len : U64, kind : U8 }, [NoFrame])
	head_of = |h, limit| {
		n = U32.to_u64(TermGrid.u32_at(h, 0))
		if (List.len(h) < 5 or n == 0 or n > limit + 1) Err(NoFrame) else Ok({ len: n - 1, kind: List.get(h, 4) ?? 0 })
	}

	# the version an answer or refusal names, and the rest of its payload
	versioned : List(U8) -> { version : U64, rest : List(U8) }
	versioned = |p| { version: TermGrid.u16_at(p, 0), rest: List.drop_first(p, 2) }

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

	# ── the connection ─────────────────────────────────────────────────────
	# A connection to the process on a loopback port of the window's
	connect! : App.Io, U64 => Try(Tcp.Connection, Str)
	connect! = |io, port| {
		at = address_of(port)
		match Tcp.Host.from_str(at.host) {
			Ok(host) =>
				match io.tcp().connect!({ host, port: at.port, timeout: Milliseconds(request_ms) }) {
					Ok(c) => Ok(c)
					Err(PermissionDenied) => Err("the window does not declare 127.0.0.1:${U64.to_str(port)}")
					Err(_) => Err("stride-term did not answer on 127.0.0.1:${U64.to_str(port)}")
				}
			Err(_) => Err("127.0.0.1 is not an address")
		}
	}

	# `count` bytes from the connection, read a platform read's worth at a
	# time, each within request_ms
	read_bytes! : Tcp.Connection, U64, List(U8) => Try(List(U8), [Short])
	read_bytes! = |conn, count, got|
		if count == 0 {
			Ok(got)
		} else {
			n = U64.min(count, U32.to_u64(Tcp.max_read_bytes))
			match conn.read_exact!({ count: U64.to_u32_wrap(n), timeout: Milliseconds(request_ms) }) {
				Ok(b) => read_bytes!(conn, count - n, List.concat(got, b))
				Err(_) => Err(Short)
			}
		}

	# The next frame on the connection, its head waited for as long as
	# `wait` allows and the rest within request_ms, when its payload is at
	# most `limit` bytes. Err says why there is none: the helper closed the
	# connection, stopped answering, or sent a frame no stride-term sends,
	# whose payload the window does not read.
	read_frame! : Tcp.Connection, Tcp.Timeout, U64, U64 => Try({ kind : U8, payload : List(U8) }, Str)
	read_frame! = |conn, wait, limit, port| {
		gone = "stride-term no longer answers on 127.0.0.1:${U64.to_str(port)}"
		match conn.read_exact!({ count: 5, timeout: wait }) {
			Ok(h) =>
				match head_of(h, limit) {
					Ok(head) =>
						match read_bytes!(conn, head.len, []) {
							Ok(payload) => Ok({ kind: head.kind, payload })
							Err(_) => Err(gone)
						}
					Err(_) => Err("the program on 127.0.0.1:${U64.to_str(port)} sent a frame no stride-term sends")
				}
			Err(UnexpectedEof) => Err("stride-term closed its connection on 127.0.0.1:${U64.to_str(port)}")
			Err(_) => Err(gone)
		}
	}

	# what a refusal says, or the window's words when it says nothing
	refusal_text : List(U8) -> Str
	refusal_text = |payload| {
		said = Str.trim(Str.from_utf8_lossy((versioned(payload)).rest))
		if (said == "") "stride-term refused the window" else said
	}

	# What the reply to a hello carrying `nonce` says of the program on
	# `port`: Ok when it is an answer in this window's protocol that only a
	# holder of `token` could give. A reply in another protocol, an answer or
	# a refusal, is a stride-term from another release, named in
	# release_text's words with `stop`, the system's command that ends one;
	# a refusal in this protocol says why in its own words; anything else
	# did not prove itself. The check is plain string equality, which needs
	# no constant time: the answer is never secret from the process that
	# sent it, a timing difference could tell that process only how much of
	# one nonce's answer it guessed, and the window checks one answer per
	# nonce and sends that port nothing after a wrong one.
	proof_of : { kind : U8, payload : List(U8) }, { token : Str, nonce : Str, port : U64, stop : Str } -> Try({}, Str)
	proof_of = |f, c| {
		unproven = "the program on 127.0.0.1:${U64.to_str(c.port)} did not prove it is the window's stride-term, so the window sent it nothing"
		v = versioned(f.payload)
		if (f.kind != kind_answer and f.kind != kind_refused) or List.len(f.payload) < 2 {
			Err(unproven)
		} else if v.version != U16.to_u64(protocol_number) {
			match release_text(c.port, v.version, c.stop) {
				Ok(why) => Err(why)
				Err(_) => Err(unproven)
			}
		} else if f.kind == kind_refused {
			Err(refusal_text(f.payload))
		} else if Str.from_utf8_lossy(v.rest) == answer_for(c.token, c.nonce) {
			Ok({})
		} else {
			Err(unproven)
		}
	}

	# Whether the process on the port holds the token: a connection to it
	# is sent a hello with a fresh nonce and no token, and its reply is
	# judged by proof_of; Ok carries the connection, which has shown
	# nothing yet. Every other outcome closes it.
	challenged! : App.Io, Platform.System, U64, Str => Try(Tcp.Connection, Str)
	challenged! = |io, system, port, token| {
		nonce = random_hex!(io, system)?
		conn = connect!(io, port)?
		judged =
			match conn.write!(hello_frame(nonce)) {
				Ok(_) =>
					match read_frame!(conn, Milliseconds(request_ms), max_unproven_frame, port) {
						Ok(f) => proof_of(f, { token, nonce, port, stop: Platform.stop_command(system) })
						Err(_) => proof_of({ kind: 0, payload: [] }, { token, nonce, port, stop: Platform.stop_command(system) })
					}
				Err(_) => Err("stride-term did not answer on 127.0.0.1:${U64.to_str(port)}")
			}
		match judged {
			Ok(_) => Ok(conn)
			Err(why) => {
				_ = conn.close!()
				Err(why)
			}
		}
	}

	# Shows the token on a connection whose helper has answered the
	# challenge, and with it the session the window types through.
	authed! : Tcp.Connection, { token : Str, port : U64, size : Size, command : Bool } => Try(Session, Str)
	authed! = |conn, s|
		match conn.write!(frame(kind_token, Str.to_utf8(s.token))) {
			Ok(_) => Ok(Session.({ token: s.token, port: s.port, conn, size: s.size, command: s.command }))
			Err(_) => Err("stride-term closed its connection on 127.0.0.1:${U64.to_str(s.port)}")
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
			Ok(t) =>
				match challenged!(io, system, t.port, t.token) {
					Ok(conn) =>
						if reused(stored_program!(io, dir), program) {
							authed!(conn, { token: t.token, port: t.port, size: { cols: 0, rows: 0 }, command: Platform.command_keys(system) })
						} else {
							# a connection that never showed the token keeps no
							# helper alive, and it is closed before the wait
							_ = conn.close!()
							outlived!(io, system, dir)?
							launch!(io, system, dir, size, program)
						}
					Err(_) => launch!(io, system, dir, size, program)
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
	# that started it still runs, or another window is still connected to it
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
						conn = challenged!(io, system, port, token)?
						kept!(io, dir, program)
						authed!(conn, { token, port, size, command: Platform.command_keys(system) })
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

	# the size a resize asks for: the one wanted once it has settled, and
	# until then the size the terminal has
	settled : Want, Size, U64 -> Size
	settled = |w, have, now| if (now >= w.at + settle_ms) w.size else have

	# When every port is held, the first may hold a stride-term from another
	# release, which answers a hello in this window's protocol with a
	# refusal naming its own version, a shape every version keeps. Asked
	# with a fresh nonce and no token, it says which.
	other_release! : App.Io, Platform.System => Try(Str, [NotOther])
	other_release! = |io, system|
		match (random_hex!(io, system), connect!(io, port_first)) {
			(Ok(nonce), Ok(conn)) => {
				said =
					match conn.write!(hello_frame(nonce)) {
						Ok(_) =>
							match read_frame!(conn, Milliseconds(request_ms), max_unproven_frame, port_first) {
								Ok(f) if (f.kind == kind_refused or f.kind == kind_answer) and List.len(f.payload) >= 2 => release_text(port_first, (versioned(f.payload)).version, Platform.stop_command(system))
								_ => Err(NotOther)
							}
						Err(_) => Err(NotOther)
					}
				_ = conn.close!()
				said
			}
			_ => Err(NotOther)
		}

	# the sentence for a stride-term on `port` that names protocol
	# `theirs`, one this window does not speak, older or newer, and how to
	# stop it, by `stop`, the system's command that ends every stride-term
	# (Platform.stop_command)
	release_text : U64, U64, Str -> Try(Str, [NotOther])
	release_text = |port, theirs, stop| {
		ours = U16.to_u64(protocol_number)
		if theirs == ours {
			Err(NotOther)
		} else {
			age = if (theirs < ours) "an older" else "a newer"
			Ok("127.0.0.1:${U64.to_str(port)} is held by ${age} stride-term from another stride release (protocol ${U64.to_str(theirs)}; this window speaks ${protocol}). It exits shortly after the window that started it quits: quit that Stride window, or end it with `${stop}`, then open the panel again.")
		}
	}

	# The next frame the helper sends, waited for as long as it takes: a
	# grid once the terminal has changed since the want out, or a refusal,
	# or the connection's end, each of which loses the helper.
	read! : Session => Answer
	read! = |Session.(s)|
		match read_frame!(s.conn, WaitForever, max_grid_frame, s.port) {
			Ok(f) if f.kind == kind_grid =>
				match TermGrid.decode(f.payload) {
					Ok(g) => Fresh(g)
					Err(_) => Lost("stride-term sent a screen the window cannot read")
				}
			Ok(f) if f.kind == kind_refused => Lost(refusal_text(f.payload))
			Ok(_) => Lost("stride-term sent a frame the window does not read")
			Err(why) => Lost(why)
		}

	# Writes frames to the helper: typed bytes, a want, a resize. A write
	# that fails may have sent part of a frame, after which the helper would
	# read whatever came next as the rest of it, so the connection is closed
	# and the helper lost (UpdateCoach.typed_link); its reading task wakes
	# with the close. Nothing is sent twice: bytes that reached the helper
	# before a failure would type twice.
	send! : Session, List(U8) => Try({}, Str)
	send! = |Session.(s), bytes|
		match s.conn.write!(bytes) {
			Ok(_) => Ok({})
			Err(_) => {
				_ = s.conn.close!()
				Err("stride-term did not take what the window sent")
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
# range, and each port is loopback's
expect Term.ports_arg == "47821-47836" and List.len(Term.ports) == 16 and Term.address_of(47821) == { host: "127.0.0.1", port: 47821 } and Term.address_of(47836) == { host: "127.0.0.1", port: 47836 }

# the frames the window writes are protocol.zig's: a little-endian length
# that counts the kind byte, the kind, then the payload, whose numbers are
# little-endian too
expect {
	Term.want_frame(5, Bottom) == [9, 0, 0, 0, 3, 5, 0, 0, 0, 255, 255, 255, 255]
		and Term.want_frame(0, From(37)) == [9, 0, 0, 0, 3, 0, 0, 0, 0, 37, 0, 0, 0]
		and Term.resize_frame({ cols: 300, rows: 24 }) == [5, 0, 0, 0, 5, 44, 1, 24, 0]
		and Term.input_frame([]) == [] and Term.input_frame(['l', 's']) == [3, 0, 0, 0, 4, 'l', 's']
		and Term.hello_frame("00112233445566778899aabbccddeeff") == List.concat([35, 0, 0, 0, 1, 6, 0], Str.to_utf8("00112233445566778899aabbccddeeff"))
		and Term.protocol_number == 6
}

# the frames the window reads: a head names the payload's length and kind,
# a length that does not count the kind byte is no frame, and an answer or
# a refusal starts with the protocol its sender speaks
expect Term.head_of([9, 0, 0, 0, 66], 8) == Ok({ len: 8, kind: 66 }) and Term.head_of([0, 0, 0, 0, 66], 8) == Err(NoFrame) and Term.versioned([4, 0, 'h', 'i']) == { version: 4, rest: ['h', 'i'] }

# a terminal drawn at a size asks for no resize to that same size
expect Term.resize_due(Term.drawn({ ..TermGrid.empty, cols: 80, rows: 24 }, Bool.False), { size: { cols: 80, rows: 24 }, at: 0 }, Term.settle_ms) == Err(NoResize)

# a refusal's words are the helper's sentence, or the window's when it
# says nothing
expect Term.refusal_text([5, 0, 's', 'a', 'i', 'd', '\n']) == "said" and Term.refusal_text([5, 0]) == "stride-term refused the window"

# A start that answered with a session is live with no screen yet, one that
# failed is stopped with its reason. A read's new screen lands, a lost
# helper stops the terminal, and an answer to a terminal no longer live
# changes nothing.
expect {
	gone = Term.started(Err("no helper"))
	g = { ..TermGrid.empty, cols: 2, rows: 1, gen: 5 }
	gone == Gone("no helper")
		and Term.landed(gone, Fresh(g)) == Gone("no helper")
		and Term.landed(Idle, Lost("x")) == Idle
		and Term.pollable(gone).is_err()
		and Term.readable(gone).is_err()
}
expect {
	s = Term.Session.({ token: "t", port: 47821, conn: Tcp.Connection.stub, size: { cols: 2, rows: 1 }, command: Bool.False })
	live = Term.started(Ok(s))
	g = { ..TermGrid.empty, cols: 2, rows: 1, gen: 5 }
	out = Term.reading(Term.asking(live))
	Term.pollable(out).is_err() and Term.pollable(live).is_ok() and Term.readable(out).is_err() and Term.readable(live).is_ok()
		and Term.landed(out, Fresh(g)) == Live({ session: s, grid: g, reading: Bool.False, asking: Bool.False, scroll: Bottom, shown: Bottom, sized: { cols: 2, rows: 1 } })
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

# The panel shows the live screen while it follows the bottom and the
# screen it holds is the live one: not once it scrolls back, not while the
# screen it still holds is history on the way back to the bottom, and not
# before the terminal is live
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 10, gen: 5, total: 50, top: 40 }
	live = Term.drawn(g, Bool.False)
	Term.on_live_screen(live) and !(Term.on_live_screen(Term.scrolled(live, -3)))
		and !(Term.on_live_screen(Term.drawn({ ..g, top: 30 }, Bool.False)))
		and Term.on_live_screen(Term.drawn({ ..g, total: 10, top: 0 }, Bool.False))
		and !(Term.on_live_screen(Idle)) and !(Term.on_live_screen(Starting))
}

# A want asks for the rows the panel shows: past the screen's generation
# while the screen it holds shows them, and from generation 0 once they
# change. One want is out at a time, until the rows the panel shows are
# not the rows it asked for, when a new one replaces it.
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 10, gen: 5, total: 50, top: 40 }
	live = Term.drawn(g, Bool.False)
	back = Term.scrolled(live, -3)
	ask = |link| Term.pollable(link) ?? { scroll: Bottom, gen: 99 }
	(ask(live)).gen == 5 and (ask(live)).scroll == Bottom
		and (ask(back)).gen == 0 and (ask(back)).scroll == From(37)
		and Term.pollable(Term.asking(live)).is_err()
		and (ask(Term.scrolled(Term.asking(live), -3))).gen == 0
		and (ask(Term.landed(Term.asking(back), Fresh({ ..g, top: 37, gen: 6 })))).gen == 6
}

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

# A live terminal is resized to the size the panel asks for once it has
# settled, once; a reused helper, whose size the window does not know, is
# resized as soon as a size settles, and never to a size with no cell
expect {
	live = Term.drawn({ ..TermGrid.empty, cols: 80, rows: 24 }, Bool.False)
	w = { size: { cols: 100, rows: 30 }, at: 0 }
	unknown = Term.started(Ok(Term.Session.({ token: "t", port: 47821, conn: Tcp.Connection.stub, size: { cols: 0, rows: 0 }, command: Bool.False })))
	Term.resize_due(live, w, 100) == Err(NoResize) and Term.resize_due(live, w, Term.settle_ms) == Ok({ cols: 100, rows: 30 })
		and Term.resize_due(Term.resized(live, { cols: 100, rows: 30 }), w, Term.settle_ms) == Err(NoResize)
		and Term.resize_due(unknown, w, Term.settle_ms) == Ok({ cols: 100, rows: 30 })
		and Term.resize_due(unknown, { size: { cols: 0, rows: 0 }, at: 0 }, Term.settle_ms) == Err(NoResize)
		and Term.resize_due(Idle, w, Term.settle_ms) == Err(NoResize)
}

# the window types through a live terminal whether or not a want is out,
# and reads its modes and keyboard from it; a terminal not yet live has no
# modes set and no Command keyboard
expect {
	g = { ..TermGrid.empty, cols: 2, rows: 1, modes: { ..TermGrid.modes_of(0), bracketed: Bool.True } }
	live = Term.asking(Term.landed(Term.started(Ok(Term.Session.({ token: "t", port: 47821, conn: Tcp.Connection.stub, size: { cols: 2, rows: 1 }, command: Bool.True }))), Fresh(g)))
	Term.session_of(live).is_ok() and Term.session_of(Starting).is_err() and Term.command_keys(Term.asking(live)) and !(Term.command_keys(Starting))
		and Term.modes(live) == g.modes and Term.modes(Idle) == TermGrid.modes_of(0)
}

# A helper that names another protocol is from another release, older or
# newer, and the sentence says how to stop it, with the stop command of
# every system; one that names this window's protocol is not
expect {
	stop = "pkill -f stride-term"
	ours = U16.to_u64(Term.protocol_number)
	older = Term.release_text(47821, 1, stop)
	newer = Term.release_text(47830, ours + 1, stop)
	match older {
		Ok(s) => Str.contains(s, "an older stride-term") and Str.contains(s, "(protocol 1; this window speaks ${Term.protocol})") and Str.contains(s, "`${stop}`")
		Err(_) => Bool.False
	}
		and (
			match newer {
				Ok(s) => Str.starts_with(s, "127.0.0.1:47830 is held by a newer stride-term") and Str.contains(s, "`${stop}`")
				Err(_) => Bool.False
			}
		)
		and List.all(Platform.systems, |sys| Str.contains((Term.release_text(47821, 1, Platform.stop_command(sys))) ?? "", "`${Platform.stop_command(sys)}`"))
		and Term.release_text(47821, ours, stop) == Err(NotOther)
}

# a running helper is reused only for the very program it was launched
# with, and a helper with no record of its program is not reused
expect {
	shell = ["sh", "-i"]
	claude = ["sh", "-c", "x", "sh", "/h/.stride/coach", "claude code", "claude", "hi"]
	Term.reused(Term.program_text(shell), shell) and !(Term.reused(Term.program_text(shell), claude)) and !(Term.reused("", shell)) and Term.wait_ms == 10000
		and Term.program_text(["ab", "c"]) != Term.program_text(["a", "bc"]) and Term.program_text(["a b"]) != Term.program_text(["a", "b"])
}

# A frame longer than the window reads is no frame: before the token, room
# for an answer or a refusal's sentence and no more, and after it the grid
# of the largest terminal, protocol.zig's max_side on each side
expect {
	at = |n| [U64.to_u8_wrap(n % 256), U64.to_u8_wrap(n // 256 % 256), U64.to_u8_wrap(n // 65536 % 256), U64.to_u8_wrap(n // 16777216 % 256), 64]
	Term.head_of(at(Term.max_unproven_frame + 1), Term.max_unproven_frame) == Ok({ len: Term.max_unproven_frame, kind: 64 })
		and Term.head_of(at(Term.max_unproven_frame + 2), Term.max_unproven_frame) == Err(NoFrame)
		and Term.head_of([255, 255, 255, 255, 64], Term.max_unproven_frame) == Err(NoFrame)
		and Term.max_grid_frame == 75 + 1000 * 1000 * 13
		and Term.head_of(at(Term.max_grid_frame + 1), Term.max_grid_frame).is_ok() and Term.head_of(at(Term.max_grid_frame + 2), Term.max_grid_frame) == Err(NoFrame)
}

# The reply to a hello: an answer in this window's protocol holding the
# HMAC proves the helper; the right HMAC in another protocol is a helper
# from another release, named with the port, and so is a refusal in one; a
# refusal in this protocol says why in its own words; a wrong HMAC, a frame
# of another kind and no reply at all prove nothing
expect {
	token = "00112233445566778899aabbccddeeff"
	nonce = "ffeeddccbbaa99887766554433221100"
	c = { token, nonce, port: 47822, stop: "pkill -f stride-term" }
	ours = Term.protocol_number
	reply = |kind, version, text| { kind, payload: List.concat([U16.to_u8_wrap(version), U16.to_u8_wrap(version // 256)], Str.to_utf8(text)) }
	answer = Term.answer_for(token, nonce)
	unproven = Err("the program on 127.0.0.1:47822 did not prove it is the window's stride-term, so the window sent it nothing")
	other = |r|
		match r {
			Err(why) => Str.starts_with(why, "127.0.0.1:47822 is held by an older stride-term from another stride release (protocol 5;")
			Ok(_) => Bool.False
		}
	Term.proof_of(reply(Term.kind_answer, ours, answer), c) == Ok({})
		and other(Term.proof_of(reply(Term.kind_answer, ours - 1, answer), c))
		and other(Term.proof_of(reply(Term.kind_refused, ours - 1, "stride-term speaks protocol 5"), c))
		and Term.proof_of(reply(Term.kind_refused, ours, "stride-term: the nonce must be 32 lowercase hexadecimal characters\n"), c) == Err("stride-term: the nonce must be 32 lowercase hexadecimal characters")
		and Term.proof_of(reply(Term.kind_answer, ours, Term.answer_for("fedcba9876543210fedcba9876543210", nonce)), c) == unproven
		and Term.proof_of(reply(Term.kind_grid, ours, answer), c) == unproven
		and Term.proof_of({ kind: 0, payload: [] }, c) == unproven
}
