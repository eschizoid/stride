//! stride-term: holds the coach panel's terminal for the window. It owns
//! one program on a pseudo-terminal and that program's screen state
//! (libghostty-vt), and serves both on 127.0.0.1 so a roc-ray window can
//! draw and type through its ordinary HTTP effect. `protocol.zig` is the
//! contract with the window.
//!
//! The launching process binds a port before anything else, the first of
//! the ports the window passed that no other program holds, so ports all
//! held are reported before a child starts. It then starts the helper
//! apart from itself (`plat.detach`: a fork on macOS and Linux, a second
//! process on Windows), and the helper writes the session file, which
//! names the port, and starts the program; only then does the launching
//! process print the ready line and exit. The window's run-to-completion
//! command call therefore returns once the helper can answer, and never
//! waits on the helper itself.
//!
//! Everything that differs between systems is in `plat`, which `plat.zig`
//! picks: `posix.zig` (forkpty) or `windows.zig` (ConPTY), which define the
//! same names.
const std = @import("std");
const vt = @import("ghostty-vt");
const protocol = @import("protocol.zig");
const http = @import("http.zig");
const grid = @import("grid.zig");
const cmdline = @import("cmdline.zig");
const plat = @import("plat.zig").system;

const gpa = std.heap.c_allocator;

/// Log messages go nowhere. The helper has no standard error to write them
/// to, and Zig's default log locks standard error through the process
/// environment, which the helper has changed since it started, and panics
/// there: ghostty logs as it reads some sequences, Kitty graphics among
/// them.
pub const std_options: std.Options = .{ .logFn = discardLog };

fn discardLog(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

/// The widest and tallest terminal a window may ask for.
const max_cells_side = 1000;
/// The largest request, head and body together.
const max_request = 64 * 1024;
/// How long a connection has, from its accept to its last byte, to send its
/// whole request; one deadline, so a sender that trickles bytes gains nothing.
const request_deadline_ms = 2000;
/// Connections still sending a request that has not shown the token. Each
/// is served on its own thread; past this many, the oldest is dropped.
const max_unauthenticated = 32;
/// Connections the kernel completes before the helper accepts them. Past
/// this many, a new connection waits for the kernel to retry its
/// handshake, which a burst of connections without the token must not cause.
const listen_backlog = 128;

var mutex: plat.Mutex = .{};
var terminal: vt.Terminal = undefined;
var stream: vt.TerminalStream = undefined;
var render: vt.RenderState = .empty;
var generation: u32 = 1;
var child_state: grid.ChildState = .{};

var token: [protocol.token_len]u8 = undefined;
var idle_ns: u64 = protocol.idle_ms_default * std.time.ns_per_ms;
var last_seen: std.atomic.Value(u64) = .init(0);
var session_path: [:0]u8 = undefined;
var listening: plat.Socket = undefined;
/// The window: the process that ran the launch, and the watch on it.
var window_pid: i32 = 0;
var window: plat.WindowWatch = undefined;

fn lock() void {
    mutex.lock();
}

fn unlock() void {
    mutex.unlock();
}

/// Formats into a stack buffer; text past the buffer is cut.
fn format(buf: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, fmt, args) catch buf;
}

fn quit(code: protocol.Exit, comptime fmt: []const u8, args: anytype) noreturn {
    var buf: [1024]u8 = undefined;
    plat.writeErr(format(&buf, fmt, args));
    plat.exit(@backingInt(code));
}

pub fn main(init: std.process.Init.Minimal) void {
    const args = init.args.toSlice(gpa) catch quit(.failed, "stride-term: cannot read its arguments\n", .{});
    const usage = "usage: STRIDE_TERM_TOKEN=<token> stride-term <protocol> <ports> <session-dir> <cols> <rows> <program> [args...]\n";

    // The protocol comes first: a window from another release may pass
    // arguments of another shape, and it should hear why, not a usage line.
    if (args.len < 2) quit(.usage, usage, .{});
    var buf: [512]u8 = undefined;
    const window_protocol = std.fmt.parseInt(u16, args[1], 10) catch null;
    if (window_protocol != protocol.version) quit(.protocol_mismatch, "{s}", .{protocol.launchMismatchMessage(&buf, args[1])});
    if (args.len < 7) quit(.usage, usage, .{});

    // On Windows the helper is a process of its own, started with these
    // same arguments, which the launching process has already checked; it
    // finds what it was handed here, the port it bound among them, and
    // goes straight to its work.
    if (plat.handedOver()) |h| {
        token = h.token;
        idle_ns = h.idle_ns;
        window_pid = h.window;
        session_path = sessionPath(args[3], h.ready);
        daemon(h.ready, h.listener, h.port, parseSide(args[4], "cols"), parseSide(args[5], "rows"), args[6..]);
    }

    const given = protocol.parsePorts(args[2]) orelse quit(.usage, "stride-term: '{s}' is not a port, nor a range of ports first-last\n", .{args[2]});
    const ports = readEnvironment(given);
    const cols = parseSide(args[4], "cols");
    const rows = parseSide(args[5], "rows");
    session_path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ args[3], protocol.session_file }, 0) catch quit(.failed, "stride-term: out of memory\n", .{});

    const bound = listenLoopback(ports);
    window_pid = plat.launcherParent();
    switch (plat.detach(bound.socket, bound.port, &token, idle_ns, window_pid)) {
        .launcher => |l| awaitReady(l.read, bound.port, l.pid),
        .failed => |f| quit(.failed, "stride-term: cannot {s} (error {d})\n", .{ f.what, f.code }),
        .helper => |ready| {
            if (plat.quietStreams()) |e| refuse(ready, "stride-term: cannot open /dev/null (errno {d})\n", .{e});
            daemon(ready, bound.socket, bound.port, cols, rows, args[6..]);
        },
    }
}

fn sessionPath(dir: []const u8, ready: plat.Ready) [:0]u8 {
    return std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, protocol.session_file }, 0) catch refuse(ready, "stride-term: out of memory\n", .{});
}

/// Reads the token and the two test and debugging seams from the
/// environment, and returns the ports to listen on: those the window
/// passed, or the one of them `port_env` names.
fn readEnvironment(given: protocol.Ports) protocol.Ports {
    var buf: [256]u8 = undefined;
    // takeEnv removes each value from the environment after reading it, so
    // the program on the terminal inherits neither the token nor the
    // seams. It can still read the session file, as can any process of
    // this user: ADR 0027 states that boundary.
    const tok = plat.takeEnv(protocol.token_env, &buf) orelse quit(.bad_token, "stride-term: {s} is not set; the window passes its token there\n", .{protocol.token_env});
    if (!protocol.isLowerHex(tok, protocol.token_len)) quit(.bad_token, "stride-term: {s} must be the window's 128-bit token as {d} lowercase hexadecimal characters\n", .{ protocol.token_env, protocol.token_len });
    @memcpy(&token, tok);

    if (plat.takeEnv(protocol.idle_env, &buf)) |text| {
        const ms = std.fmt.parseInt(u64, text, 10) catch 0;
        if (ms == 0 or ms > protocol.idle_ms_default) quit(.usage, "stride-term: {s} may only shorten the idle exit, to 1 to {d} milliseconds; it is '{s}'\n", .{ protocol.idle_env, protocol.idle_ms_default, text });
        idle_ns = ms * std.time.ns_per_ms;
    }

    if (plat.takeEnv(protocol.port_env, &buf)) |text| {
        const port = std.fmt.parseInt(u16, text, 10) catch 0;
        if (!given.has(port)) quit(.usage, "stride-term: {s} may only pick one of the ports the window passed, {d} to {d}; it is '{s}'\n", .{ protocol.port_env, given.first, given.last, text });
        return .{ .first = port, .last = port };
    }
    return given;
}

fn parseSide(text: []const u8, name: []const u8) u16 {
    const n = std.fmt.parseInt(u16, text, 10) catch 0;
    if (n == 0 or n > max_cells_side) quit(.usage, "stride-term: {s} must be 1 to {d}; it is '{s}'\n", .{ name, max_cells_side, text });
    return n;
}

/// Listens on the first of the ports no other program holds. A port
/// Windows reserves for another use is passed over as one in use is; when
/// every port is held, or the one port asked for is reserved, the launch
/// says so and stops before any program starts.
fn listenLoopback(ports: protocol.Ports) struct { socket: plat.Socket, port: u16 } {
    var buf: [512]u8 = undefined;
    var port = ports.first;
    while (true) : (port += 1) {
        switch (plat.listenLoopback(port, listen_backlog)) {
            .ok => |s| return .{ .socket = s, .port = port },
            .taken => {},
            .reserved => if (ports.first == ports.last) quit(.failed, "stride-term: Windows reserves 127.0.0.1:{d} for another use, so the coach panel cannot start there; `netsh interface ipv4 show excludedportrange protocol=tcp` lists the reserved ranges.\n", .{port}),
            .failed => |f| quit(.failed, "stride-term: cannot {s} 127.0.0.1:{d} (error {d})\n", .{ f.what, port, f.code }),
        }
        if (port == ports.last) quit(.port_taken, "{s}", .{protocol.portTakenMessage(&buf, ports)});
    }
}

/// The launching process: relays the helper's verdict and exits. The
/// helper writes one status byte, then any message, then closes its end.
fn awaitReady(read_end: plat.PipeRead, port: u16, pid: i32) noreturn {
    var buf: [1024]u8 = undefined;
    const len = plat.readFull(read_end, &buf);
    if (len == 0) quit(.failed, "stride-term: the helper ended before it was ready\n", .{});
    if (buf[0] != @backingInt(protocol.Exit.ready)) {
        plat.writeErr(buf[1..len]);
        plat.exit(buf[0]);
    }
    var line: [96]u8 = undefined;
    plat.writeOut(protocol.readyLine(&line, port, pid) catch unreachable);
    plat.exit(0);
}

/// Reports a failure through the ready pipe, where the launching process
/// relays it, and ends the helper.
fn refuse(ready: plat.Ready, comptime fmt: []const u8, args: anytype) noreturn {
    var buf: [512]u8 = undefined;
    buf[0] = @backingInt(protocol.Exit.failed);
    const text = std.fmt.bufPrint(buf[1..], fmt, args) catch buf[1..];
    plat.readyWrite(ready, buf[0 .. 1 + text.len]);
    plat.exit(@backingInt(protocol.Exit.failed));
}

fn daemon(ready: plat.Ready, listener: plat.Socket, port: u16, cols: u16, rows: u16, program: []const [:0]const u8) noreturn {
    listening = listener;
    terminal = vt.Terminal.init(vt.TinyIo.init.io(), gpa, grid.options(cols, rows)) catch refuse(ready, "stride-term: cannot create the terminal\n", .{});
    var handler = terminal.vtHandler();
    // Programs ask the terminal questions (the cursor position, device
    // attributes, colours) and wait for the answers on their input.
    handler.effects.write_pty = &writePty;
    handler.effects.device_attributes = &deviceAttributes;
    stream = .init(.{ .allocator = gpa, .handler = handler });

    writeSession(ready, port);
    switch (plat.spawn(gpa, cols, rows, program)) {
        .started => _ = std.Thread.spawn(.{}, readLoop, .{}) catch refuse(ready, "stride-term: cannot start the reader\n", .{}),
        // Said on the terminal, where a forked child that cannot exec says
        // it itself, so the window shows why on every system.
        .not_started => |e| {
            var buf: [512]u8 = undefined;
            stream.nextSlice(format(&buf, "stride-term: cannot run {s} (error {d})\r\n", .{ program[0], e }));
            child_state = .{ .state = .exited, .code = 127 };
            generation +%= 1;
        },
        .no_terminal => |e| refuse(ready, "stride-term: cannot open a pseudo-terminal (error {d})\n", .{e}),
        .out_of_memory => refuse(ready, "stride-term: out of memory\n", .{}),
    }
    window = plat.watchWindow(window_pid);
    last_seen.store(plat.monotonicNs(), .release);
    _ = std.Thread.spawn(.{}, watchdog, .{}) catch refuse(ready, "stride-term: cannot start the watchdog\n", .{});

    const ok = [_]u8{@backingInt(protocol.Exit.ready)};
    plat.readyWrite(ready, &ok);
    plat.readyClose(ready);

    while (true) {
        const conn = plat.accept(listener) orelse continue;
        const slot = unauthenticated.admit(conn);
        const thread = std.Thread.spawn(.{ .stack_size = plat.connection_stack }, connection, .{ conn, slot }) catch {
            unauthenticated.release(slot, conn);
            plat.closeSocket(conn);
            continue;
        };
        thread.detach();
    }
}

/// One accepted connection, on its own thread, so a connection that sends
/// slowly or not at all never holds up another.
fn connection(conn: plat.Socket, slot: usize) void {
    serve(conn, slot, plat.monotonicNs() + request_deadline_ms * std.time.ns_per_ms);
    unauthenticated.release(slot, conn);
    plat.closeSocket(conn);
}

/// The connections that have not yet shown the token. Admitting one past
/// the cap shuts the oldest down, which wakes its thread to finish; a slot
/// is released before its socket is closed, so the socket shut down is
/// always the one admitted.
const Unauthenticated = struct {
    mutex: plat.Mutex = .{},
    socks: [max_unauthenticated]?plat.Socket = @splat(null),
    since: [max_unauthenticated]u64 = @splat(0),

    fn admit(self: *Unauthenticated, s: plat.Socket) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        var pick: usize = 0;
        for (self.socks, 0..) |held, i| {
            if (held == null) {
                pick = i;
                break;
            }
            if (self.since[i] < self.since[pick]) pick = i;
        } else {
            plat.shutdownSocket(self.socks[pick].?);
        }
        self.socks[pick] = s;
        self.since[pick] = plat.monotonicNs();
        return pick;
    }

    fn release(self: *Unauthenticated, slot: usize, s: plat.Socket) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.socks[slot] == s) self.socks[slot] = null;
    }
};

var unauthenticated: Unauthenticated = .{};

fn writeSession(ready: plat.Ready, port: u16) void {
    const pid = plat.pid();
    const tmp = std.fmt.allocPrintSentinel(gpa, "{s}.{d}", .{ session_path, pid }, 0) catch refuse(ready, "stride-term: out of memory\n", .{});
    defer gpa.free(tmp);
    var line: [128]u8 = undefined;
    const text = protocol.sessionLine(&line, port, pid, &token) catch unreachable;
    if (plat.writeSessionFile(tmp, session_path, text)) |e| refuse(ready, "stride-term: cannot write the session file {s} (error {d})\n", .{ session_path, e });
}

fn writePty(_: *vt.TerminalStream.Handler, data: []const u8) void {
    plat.ptyWrite(data);
}

fn deviceAttributes(_: *vt.TerminalStream.Handler) vt.device_attributes.Attributes {
    return .{};
}

fn readLoop() void {
    var buf: [16384]u8 = undefined;
    while (true) {
        const n = plat.ptyRead(&buf);
        if (n == 0) break;
        lock();
        stream.nextSlice(buf[0..n]);
        generation +%= 1;
        unlock();
    }
    const ended = plat.childEnded();
    lock();
    child_state = ended;
    generation +%= 1;
    unlock();
}

/// Ends the helper once its window has ended and no authenticated request
/// has arrived for the idle time (protocol.zig). The session file goes
/// first, so a helper that binds the port after this one never has its
/// file removed, and the port next, so a window that sees the file gone
/// can start a helper on it while this one waits out its program's
/// hang-up.
fn watchdog() void {
    var window_ended = false;
    while (true) {
        plat.sleepMs(100);
        if (!window_ended) window_ended = plat.windowEnded(window);
        if (window_ended and plat.monotonicNs() -% last_seen.load(.acquire) > idle_ns) {
            removeOwnSession();
            // shut down first: on Linux a listening socket closed while a
            // thread waits in accept on it keeps listening until that
            // accept returns, and shutdown is what wakes it
            plat.shutdownSocket(listening);
            plat.closeSocket(listening);
            plat.hangUp();
            plat.exit(0);
        }
    }
}

/// Removes the session file only while it names this helper: another
/// helper given the same directory replaces the file with its own, and
/// that one stays.
fn removeOwnSession() void {
    var buf: [128]u8 = undefined;
    const text = plat.readFile(session_path, &buf) orelse return;
    const s = protocol.parseSession(text) orelse return;
    if (s.pid != plat.pid() or !std.mem.eql(u8, &s.token, &token)) return;
    plat.deleteFile(session_path);
}

fn reply(conn: plat.Socket, status: []const u8, content_type: []const u8, body: []const u8) void {
    var head: [256]u8 = undefined;
    plat.sendAll(conn, http.replyHead(&head, status, content_type, body.len) catch return);
    plat.sendAll(conn, body);
}

fn say(conn: plat.Socket, status: []const u8, text: []const u8) void {
    reply(conn, status, "text/plain; charset=utf-8", text);
}

/// Reads what has arrived into `buf` from `start`; returns `start` when the
/// peer has closed or the request's deadline has passed.
fn readMore(conn: plat.Socket, buf: []u8, start: usize, deadline: u64) usize {
    const now = plat.monotonicNs();
    if (now >= deadline) return start;
    const wait_ms: c_int = @intCast((deadline - now + std.time.ns_per_ms - 1) / std.time.ns_per_ms);
    return start + plat.recvWithin(conn, buf[start..], wait_ms);
}

fn serve(conn: plat.Socket, slot: usize, deadline: u64) void {
    var buf: [max_request]u8 = undefined;
    var len: usize = 0;
    const head_end = while (true) {
        if (http.headEnd(buf[0..len])) |end| break end;
        if (len == buf.len) return say(conn, "431 Request Header Fields Too Large", "");
        const more = readMore(conn, &buf, len, deadline);
        if (more == len) return;
        len = more;
    };
    const head = buf[0..head_end];
    const req = http.parse(head) orelse return say(conn, "400 Bad Request", "stride-term: the request line is not HTTP/1.x\n");

    var text: [512]u8 = undefined;
    const theirs = http.header(head, protocol.version_header);
    const ours = std.fmt.bufPrint(text[0..8], "{d}", .{protocol.version}) catch unreachable;
    if (theirs == null or !std.mem.eql(u8, theirs.?, ours)) {
        return say(conn, "409 Conflict", protocol.requestMismatchMessage(&text, theirs));
    }

    if (std.mem.eql(u8, req.path, "/challenge")) {
        // Answered without the token and without counting as a heartbeat.
        if (!std.mem.eql(u8, req.method, "GET")) return say(conn, "405 Method Not Allowed", "");
        const nonce = http.queryValue(req.query, "nonce") orelse "";
        if (!protocol.isLowerHex(nonce, protocol.nonce_len)) return say(conn, "400 Bad Request", "stride-term: the nonce must be 32 lowercase hexadecimal characters\n");
        const answer = protocol.challengeAnswer(&token, nonce);
        return say(conn, "200 OK", &answer);
    }

    const given = http.bearer(head) orelse "";
    if (!protocol.tokenMatches(&token, given)) return say(conn, "401 Unauthorized", "stride-term: this request does not carry the window's token\n");
    unauthenticated.release(slot, conn);
    last_seen.store(plat.monotonicNs(), .release);

    if (std.mem.eql(u8, req.method, "GET") and std.mem.eql(u8, req.path, "/grid")) {
        const seen = std.fmt.parseInt(u32, http.queryValue(req.query, "gen") orelse "0", 10) catch 0;
        const top: ?u32 = if (http.queryValue(req.query, "top")) |t|
            std.fmt.parseInt(u32, t, 10) catch return say(conn, "400 Bad Request", "stride-term: top must be a scrollback row, a whole number\n")
        else
            null;
        lock();
        if (seen == generation) {
            unlock();
            return say(conn, "204 No Content", "");
        }
        const g = grid.encode(gpa, &render, &terminal, child_state, generation, top) catch {
            unlock();
            return say(conn, "500 Internal Server Error", "stride-term: out of memory\n");
        };
        unlock();
        defer gpa.free(g);
        return reply(conn, "200 OK", "application/octet-stream", g);
    }
    if (std.mem.eql(u8, req.method, "POST") and std.mem.eql(u8, req.path, "/input")) {
        const want = http.contentLength(head) orelse return say(conn, "400 Bad Request", "stride-term: unreadable Content-Length\n");
        if (want > buf.len - head_end) return say(conn, "413 Content Too Large", std.fmt.bufPrint(&text, "stride-term: input arrives in pieces of at most {d} bytes\n", .{buf.len - head_end}) catch "");
        while (len < head_end + want) {
            const more = readMore(conn, &buf, len, deadline);
            if (more == len) return;
            len = more;
        }
        plat.ptyWrite(buf[head_end .. head_end + want]);
        return say(conn, "204 No Content", "");
    }
    if (std.mem.eql(u8, req.method, "POST") and std.mem.eql(u8, req.path, "/resize")) {
        const c = std.fmt.parseInt(u16, http.queryValue(req.query, "cols") orelse "", 10) catch 0;
        const r = std.fmt.parseInt(u16, http.queryValue(req.query, "rows") orelse "", 10) catch 0;
        if (c == 0 or r == 0 or c > max_cells_side or r > max_cells_side) return say(conn, "400 Bad Request", std.fmt.bufPrint(&text, "stride-term: cols and rows must be 1 to {d}\n", .{max_cells_side}) catch "");
        // The terminal first: a size it refuses leaves the screen as it was,
        // and the window hears why.
        if (plat.ptyResize(c, r)) |e| return say(conn, "500 Internal Server Error", std.fmt.bufPrint(&text, "stride-term: the terminal refused {d}x{d} (error {d})\n", .{ c, r, e }) catch "");
        lock();
        stream.handler.resize(.{ .cols = c, .rows = r }) catch {};
        generation +%= 1;
        unlock();
        return say(conn, "204 No Content", "");
    }
    return say(conn, "404 Not Found", "");
}

test {
    _ = protocol;
    _ = http;
    _ = grid;
    _ = cmdline;
    _ = plat;
}
