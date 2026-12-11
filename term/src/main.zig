//! stride-term: holds the coach panel's terminal for the window. It owns
//! one program on a pseudo-terminal and that program's screen state
//! (libghostty-vt), and serves both on 127.0.0.1 so a roc-ray window can
//! draw and type through its ordinary HTTP effect. `protocol.zig` is the
//! contract with the window.
//!
//! The launching process binds the port before anything else, so a port
//! another program holds is reported before a child starts. It then forks:
//! the helper starts its own session, points its standard streams at
//! /dev/null, writes the session file and starts the program, and only
//! then does the launching process print the ready line and exit. The
//! window's run-to-completion command call therefore returns once the
//! helper can answer, and never waits on the helper itself.
const std = @import("std");
const builtin = @import("builtin");
const vt = @import("ghostty-vt");
const sys = @import("sys.zig");
const protocol = @import("protocol.zig");
const http = @import("http.zig");
const grid = @import("grid.zig");

const gpa = std.heap.c_allocator;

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
/// A connection's thread holds its request buffer and, for a resize, the
/// terminal's reflow, the deepest call a connection makes; a stack is
/// reserved, not committed, so a generous one costs only address space.
const connection_stack = 8 * 1024 * 1024;
/// Connections the kernel completes before the helper accepts them. Past
/// this many, a new connection waits for the kernel to retry its
/// handshake, which a burst of connections without the token must not cause.
const listen_backlog = 128;

var mutex: std.c.pthread_mutex_t = .{};
var terminal: vt.Terminal = undefined;
var stream: vt.TerminalStream = undefined;
var render: vt.RenderState = .empty;
var generation: u32 = 1;
var child_state: grid.ChildState = .{};

var master: sys.fd_t = -1;
var child: Child = .{};
var token: [protocol.token_len]u8 = undefined;
var idle_ns: u64 = protocol.idle_ms_default * std.time.ns_per_ms;
var last_seen: std.atomic.Value(u64) = .init(0);
var session_path: [:0]u8 = undefined;

fn lock() void {
    _ = std.c.pthread_mutex_lock(&mutex);
}

fn unlock() void {
    _ = std.c.pthread_mutex_unlock(&mutex);
}

fn quit(code: protocol.Exit, comptime fmt: []const u8, args: anytype) noreturn {
    sys.say(2, fmt, args);
    sys._exit(@backingInt(code));
}

pub fn main(init: std.process.Init.Minimal) void {
    const args = init.args.toSlice(gpa) catch quit(.failed, "stride-term: cannot read its arguments\n", .{});
    const usage = "usage: STRIDE_TERM_TOKEN=<token> stride-term <protocol> <port> <session-dir> <cols> <rows> <program> [args...]\n";

    // The protocol comes first: a window from another release may pass
    // arguments of another shape, and it should hear why, not a usage line.
    if (args.len < 2) quit(.usage, usage, .{});
    var buf: [512]u8 = undefined;
    const window_protocol = std.fmt.parseInt(u16, args[1], 10) catch null;
    if (window_protocol != protocol.version) quit(.protocol_mismatch, "{s}", .{protocol.launchMismatchMessage(&buf, args[1])});
    if (args.len < 7) quit(.usage, usage, .{});

    readEnvironment();
    const port = std.fmt.parseInt(u16, args[2], 10) catch quit(.usage, "stride-term: port '{s}' is not a port number\n", .{args[2]});
    if (port == 0) quit(.usage, "stride-term: port 0 is not a port the window can name\n", .{});
    const cols = parseSide(args[4], "cols");
    const rows = parseSide(args[5], "rows");
    session_path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ args[3], protocol.session_file }, 0) catch quit(.failed, "stride-term: out of memory\n", .{});

    const listener = listenLoopback(port);

    var ready: [2]sys.fd_t = undefined;
    if (sys.pipe(&ready) != 0) quit(.failed, "stride-term: cannot create a pipe (errno {d})\n", .{sys.errno()});
    sys.setCloexec(ready[0]);
    sys.setCloexec(ready[1]);
    const pid = sys.fork();
    if (pid < 0) quit(.failed, "stride-term: cannot fork (errno {d})\n", .{sys.errno()});
    if (pid > 0) {
        _ = sys.close(ready[1]);
        _ = sys.close(listener);
        awaitReady(ready[0], port, pid);
    }
    _ = sys.close(ready[0]);
    daemon(ready[1], listener, port, cols, rows, args[6..]);
}

fn readEnvironment() void {
    const raw = sys.getenv(protocol.token_env) orelse quit(.bad_token, "stride-term: {s} is not set; the window passes its token there\n", .{protocol.token_env});
    const given = std.mem.span(raw);
    if (!protocol.isLowerHex(given, protocol.token_len)) quit(.bad_token, "stride-term: {s} must be the window's 128-bit token as {d} lowercase hexadecimal characters\n", .{ protocol.token_env, protocol.token_len });
    @memcpy(&token, given);
    // `ps eww` reads a process's environment from the memory it started
    // with, which unsetenv only unlinks, so the value is overwritten in
    // place first. The program on the terminal inherits neither the token
    // nor the test seam. It can still read the session file, as can any
    // process of this user: ADR 0027 states that boundary.
    @memset(@constCast(raw)[0..given.len], 'x');
    _ = sys.unsetenv(protocol.token_env);

    if (sys.getenv(protocol.idle_env)) |idle_raw| {
        const text = std.mem.span(idle_raw);
        const ms = std.fmt.parseInt(u64, text, 10) catch 0;
        if (ms == 0 or ms > protocol.idle_ms_default) quit(.usage, "stride-term: {s} may only shorten the idle exit, to 1 to {d} milliseconds; it is '{s}'\n", .{ protocol.idle_env, protocol.idle_ms_default, text });
        idle_ns = ms * std.time.ns_per_ms;
        _ = sys.unsetenv(protocol.idle_env);
    }
}

fn parseSide(text: []const u8, name: []const u8) u16 {
    const n = std.fmt.parseInt(u16, text, 10) catch 0;
    if (n == 0 or n > max_cells_side) quit(.usage, "stride-term: {s} must be 1 to {d}; it is '{s}'\n", .{ name, max_cells_side, text });
    return n;
}

fn listenLoopback(port: u16) sys.fd_t {
    const fd = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    if (fd < 0) quit(.failed, "stride-term: cannot open a socket (errno {d})\n", .{sys.errno()});
    sys.setCloexec(fd);
    // Lets a new helper bind while the last one's connections linger in
    // TIME_WAIT; it does not let two listeners share the port.
    const one: c_int = 1;
    _ = sys.setsockopt(fd, sys.SOL_SOCKET, sys.SO_REUSEADDR, &one, @sizeOf(c_int));
    var buf: [512]u8 = undefined;
    if (wildcardHeld(port)) quit(.port_taken, "{s}", .{protocol.portTakenMessage(&buf, port)});
    const addr = sys.loopbackAddr(port);
    if (sys.bind(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0) {
        const e = sys.errno();
        if (e == sys.EADDRINUSE) quit(.port_taken, "{s}", .{protocol.portTakenMessage(&buf, port)});
        quit(.failed, "stride-term: cannot bind 127.0.0.1:{d} (errno {d})\n", .{ port, e });
    }
    if (sys.listen(fd, listen_backlog) != 0) quit(.failed, "stride-term: cannot listen on 127.0.0.1:{d} (errno {d})\n", .{ port, sys.errno() });
    return fd;
}

/// Whether another socket holds the port on 0.0.0.0. macOS lets a socket
/// bind 127.0.0.1 beside such a listener, so the loopback bind alone does
/// not show it; Linux refuses that bind as well. The probe binds the
/// wildcard with SO_REUSEADDR, which a connection of an earlier helper
/// lingering in TIME_WAIT does not refuse and a wildcard listener does.
fn wildcardHeld(port: u16) bool {
    const fd = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    if (fd < 0) return false;
    defer _ = sys.close(fd);
    const one: c_int = 1;
    _ = sys.setsockopt(fd, sys.SOL_SOCKET, sys.SO_REUSEADDR, &one, @sizeOf(c_int));
    const addr = sys.anyAddr(port);
    return sys.bind(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0 and sys.errno() == sys.EADDRINUSE;
}

/// The launching process: relays the helper's verdict and exits. The
/// helper writes one status byte, then any message, then closes the pipe.
fn awaitReady(fd: sys.fd_t, port: u16, pid: sys.pid_t) noreturn {
    var buf: [1024]u8 = undefined;
    var len: usize = 0;
    while (len < buf.len) {
        const n = sys.read(fd, buf[len..].ptr, buf.len - len);
        if (n < 0 and sys.errno() == sys.EINTR) continue;
        if (n <= 0) break;
        len += @intCast(n);
    }
    if (len == 0) quit(.failed, "stride-term: the helper ended before it was ready\n", .{});
    if (buf[0] != @backingInt(protocol.Exit.ready)) {
        sys.writeAll(2, buf[1..len]);
        sys._exit(buf[0]);
    }
    var line: [96]u8 = undefined;
    sys.writeAll(1, protocol.readyLine(&line, port, pid) catch unreachable);
    sys._exit(0);
}

/// Reports a failure through the ready pipe, where the launching process
/// relays it, and ends the helper.
fn refuse(ready: sys.fd_t, comptime fmt: []const u8, args: anytype) noreturn {
    var buf: [512]u8 = undefined;
    buf[0] = @backingInt(protocol.Exit.failed);
    const text = std.fmt.bufPrint(buf[1..], fmt, args) catch buf[1..];
    sys.writeAll(ready, buf[0 .. 1 + text.len]);
    sys._exit(@backingInt(protocol.Exit.failed));
}

fn daemon(ready: sys.fd_t, listener: sys.fd_t, port: u16, cols: u16, rows: u16, program: []const [:0]const u8) noreturn {
    _ = sys.setsid();
    // A window that closes a connection early must not end the helper.
    _ = sys.signal(sys.SIGPIPE, sys.SIG_IGN);
    const devnull = sys.open("/dev/null", sys.O_RDWR);
    if (devnull < 0) refuse(ready, "stride-term: cannot open /dev/null (errno {d})\n", .{sys.errno()});
    _ = sys.dup2(devnull, 0);
    _ = sys.dup2(devnull, 1);
    _ = sys.dup2(devnull, 2);
    if (devnull > 2) _ = sys.close(devnull);

    terminal = vt.Terminal.init(vt.TinyIo.init.io(), gpa, .{ .cols = cols, .rows = rows }) catch refuse(ready, "stride-term: cannot create the terminal\n", .{});
    var handler = terminal.vtHandler();
    // Programs ask the terminal questions (the cursor position, device
    // attributes, colours) and wait for the answers on their input.
    handler.effects.write_pty = &writePty;
    handler.effects.device_attributes = &deviceAttributes;
    stream = .init(.{ .allocator = gpa, .handler = handler });

    writeSession(ready, port);
    spawn(ready, cols, rows, program);
    last_seen.store(sys.monotonicNs(), .release);
    _ = std.Thread.spawn(.{}, readLoop, .{}) catch refuse(ready, "stride-term: cannot start the reader\n", .{});
    _ = std.Thread.spawn(.{}, watchdog, .{}) catch refuse(ready, "stride-term: cannot start the watchdog\n", .{});

    const ok = [_]u8{@backingInt(protocol.Exit.ready)};
    sys.writeAll(ready, &ok);
    _ = sys.close(ready);

    while (true) {
        const conn = sys.accept(listener, null, null);
        if (conn < 0) {
            // Out of descriptors or interrupted: wait rather than spin.
            if (sys.errno() != sys.EINTR) sys.sleepMs(10);
            continue;
        }
        sys.setCloexec(conn);
        const slot = unauthenticated.admit(conn);
        const thread = std.Thread.spawn(.{ .stack_size = connection_stack }, connection, .{ conn, slot }) catch {
            unauthenticated.release(slot, conn);
            _ = sys.close(conn);
            continue;
        };
        thread.detach();
    }
}

/// One accepted connection, on its own thread, so a connection that sends
/// slowly or not at all never holds up another.
fn connection(conn: sys.fd_t, slot: usize) void {
    serve(conn, slot, sys.monotonicNs() + request_deadline_ms * std.time.ns_per_ms);
    unauthenticated.release(slot, conn);
    _ = sys.close(conn);
}

/// The connections that have not yet shown the token. Admitting one past
/// the cap shuts the oldest down, which wakes its thread to finish; a slot
/// is released before its descriptor is closed, so the descriptor shut
/// down is always the one admitted.
const Unauthenticated = struct {
    mutex: std.c.pthread_mutex_t = .{},
    fds: [max_unauthenticated]sys.fd_t = @splat(-1),
    since: [max_unauthenticated]u64 = @splat(0),

    fn admit(self: *Unauthenticated, fd: sys.fd_t) usize {
        _ = std.c.pthread_mutex_lock(&self.mutex);
        defer _ = std.c.pthread_mutex_unlock(&self.mutex);
        var pick: usize = 0;
        for (self.fds, 0..) |held, i| {
            if (held < 0) {
                pick = i;
                break;
            }
            if (self.since[i] < self.since[pick]) pick = i;
        } else {
            _ = sys.shutdown(self.fds[pick], sys.SHUT_RDWR);
        }
        self.fds[pick] = fd;
        self.since[pick] = sys.monotonicNs();
        return pick;
    }

    fn release(self: *Unauthenticated, slot: usize, fd: sys.fd_t) void {
        _ = std.c.pthread_mutex_lock(&self.mutex);
        defer _ = std.c.pthread_mutex_unlock(&self.mutex);
        if (self.fds[slot] == fd) self.fds[slot] = -1;
    }
};

var unauthenticated: Unauthenticated = .{};

/// Written to a temporary name and renamed, so a reader sees the whole
/// line or none; created 0600, so only the user can read the token.
fn writeSession(ready: sys.fd_t, port: u16) void {
    const pid = sys.getpid();
    const tmp = std.fmt.allocPrintSentinel(gpa, "{s}.{d}", .{ session_path, pid }, 0) catch refuse(ready, "stride-term: out of memory\n", .{});
    defer gpa.free(tmp);
    _ = sys.unlink(tmp);
    const fd = sys.open(tmp, sys.O_WRONLY | sys.O_CREAT | sys.O_EXCL | sys.O_CLOEXEC, @as(c_uint, 0o600));
    if (fd < 0) refuse(ready, "stride-term: cannot write the session file {s} (errno {d})\n", .{ session_path, sys.errno() });
    _ = sys.fchmod(fd, 0o600);
    var line: [128]u8 = undefined;
    sys.writeAll(fd, protocol.sessionLine(&line, port, pid, &token) catch unreachable);
    _ = sys.close(fd);
    if (sys.rename(tmp, session_path) != 0) refuse(ready, "stride-term: cannot write the session file {s} (errno {d})\n", .{ session_path, sys.errno() });
}

fn spawn(ready: sys.fd_t, cols: u16, rows: u16, program: []const [:0]const u8) void {
    const argv = gpa.alloc(?[*:0]const u8, program.len + 1) catch refuse(ready, "stride-term: out of memory\n", .{});
    for (program, 0..) |arg, i| argv[i] = arg.ptr;
    argv[program.len] = null;
    const argvz: [*:null]const ?[*:0]const u8 = @ptrCast(argv.ptr);
    const ws: sys.Winsize = .{ .row = rows, .col = cols };
    const pid = sys.forkpty(&master, null, null, &ws);
    if (pid < 0) refuse(ready, "stride-term: cannot open a pseudo-terminal (errno {d})\n", .{sys.errno()});
    if (pid == 0) {
        // The helper ignores SIGPIPE, and its own launcher may have
        // ignored or blocked others; the program gets every default.
        sys.defaultSignals();
        _ = sys.setenv("TERM", "xterm-256color", 1);
        _ = sys.setenv("COLORTERM", "truecolor", 1);
        _ = sys.execvp(argvz[0].?, argvz);
        // Standard output is the terminal now, so the window shows why.
        sys.say(1, "stride-term: cannot run {s} (errno {d})\r\n", .{ program[0], sys.errno() });
        sys._exit(127);
    }
    sys.setCloexec(master);
    child.pid = pid;
}

/// The program on the terminal. Reaping it and signalling it take one
/// lock, and a reaped pid is never signalled: the system may already have
/// given that number to another process.
const Child = struct {
    mutex: std.c.pthread_mutex_t = .{},
    pid: sys.pid_t = -1,
    reaped: bool = false,

    /// The child's wait status once it has ended, reaping it; null while
    /// it runs.
    fn tryReap(self: *Child) ?c_int {
        _ = std.c.pthread_mutex_lock(&self.mutex);
        defer _ = std.c.pthread_mutex_unlock(&self.mutex);
        if (self.reaped or self.pid <= 0) return null;
        var status: c_int = 0;
        const r = sys.waitpid(self.pid, &status, sys.WNOHANG);
        if (r == 0 or (r < 0 and sys.errno() == sys.EINTR)) return null;
        self.reaped = true;
        // A failed wait leaves no status to report; -1 reads as no exit code.
        return if (r == self.pid) status else -1;
    }

    /// Sends SIGHUP unless the child has been reaped; true when sent.
    fn hangUp(self: *Child) bool {
        _ = std.c.pthread_mutex_lock(&self.mutex);
        defer _ = std.c.pthread_mutex_unlock(&self.mutex);
        if (self.reaped or self.pid <= 0) return false;
        _ = sys.kill(self.pid, sys.SIGHUP);
        return true;
    }
};

fn writePty(_: *vt.TerminalStream.Handler, data: []const u8) void {
    sys.writeAll(master, data);
}

fn deviceAttributes(_: *vt.TerminalStream.Handler) vt.device_attributes.Attributes {
    return .{};
}

fn readLoop() void {
    var buf: [16384]u8 = undefined;
    while (true) {
        const n = sys.read(master, &buf, buf.len);
        if (n < 0 and sys.errno() == sys.EINTR) continue;
        if (n <= 0) break;
        lock();
        stream.nextSlice(buf[0..@intCast(n)]);
        generation +%= 1;
        unlock();
    }
    // The terminal can close a moment before the child ends.
    const status = while (true) {
        if (child.tryReap()) |s| break s;
        sys.sleepMs(20);
    };
    lock();
    child_state = if (status == -1)
        .{ .state = .exited, .code = -1 }
    else if (status & 0x7f == 0)
        .{ .state = .exited, .code = (status >> 8) & 0xff }
    else
        .{ .state = .signaled, .code = status & 0x7f };
    generation +%= 1;
    unlock();
}

/// Ends the helper once no authenticated request has arrived for the idle
/// time. The session file goes first, so a helper that binds the port
/// after this one never has its file removed.
fn watchdog() void {
    while (true) {
        sys.sleepMs(100);
        if (sys.monotonicNs() -% last_seen.load(.acquire) > idle_ns) {
            removeOwnSession();
            _ = child.hangUp();
            sys._exit(0);
        }
    }
}

/// Removes the session file only while it names this helper: another
/// helper given the same directory replaces the file with its own, and
/// that one stays.
fn removeOwnSession() void {
    const fd = sys.open(session_path, sys.O_RDONLY | sys.O_CLOEXEC);
    if (fd < 0) return;
    var buf: [128]u8 = undefined;
    const n = sys.read(fd, &buf, buf.len);
    _ = sys.close(fd);
    if (n <= 0) return;
    const s = protocol.parseSession(buf[0..@intCast(n)]) orelse return;
    if (s.pid != sys.getpid() or !std.mem.eql(u8, &s.token, &token)) return;
    _ = sys.unlink(session_path);
}

fn reply(conn: sys.fd_t, status: []const u8, content_type: []const u8, body: []const u8) void {
    var head: [256]u8 = undefined;
    sys.writeAll(conn, http.replyHead(&head, status, content_type, body.len) catch return);
    sys.writeAll(conn, body);
}

fn say(conn: sys.fd_t, status: []const u8, text: []const u8) void {
    reply(conn, status, "text/plain; charset=utf-8", text);
}

/// Reads what has arrived into `buf` from `start`; returns `start` when the
/// peer has closed or the request's deadline has passed.
fn readMore(conn: sys.fd_t, buf: []u8, start: usize, deadline: u64) usize {
    const now = sys.monotonicNs();
    if (now >= deadline) return start;
    const wait_ms: c_int = @intCast((deadline - now + std.time.ns_per_ms - 1) / std.time.ns_per_ms);
    var fds = [_]sys.PollFd{.{ .fd = conn, .events = sys.POLLIN }};
    const ready = sys.poll(&fds, 1, wait_ms);
    if (ready <= 0) return start;
    const n = sys.read(conn, buf[start..].ptr, buf.len - start);
    if (n <= 0) return start;
    return start + @as(usize, @intCast(n));
}

fn serve(conn: sys.fd_t, slot: usize, deadline: u64) void {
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
    last_seen.store(sys.monotonicNs(), .release);

    if (std.mem.eql(u8, req.method, "GET") and std.mem.eql(u8, req.path, "/grid")) {
        const seen = std.fmt.parseInt(u32, http.queryValue(req.query, "gen") orelse "0", 10) catch 0;
        lock();
        if (seen == generation) {
            unlock();
            return say(conn, "204 No Content", "");
        }
        const g = grid.encode(gpa, &render, &terminal, child_state, generation) catch {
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
        sys.writeAll(master, buf[head_end .. head_end + want]);
        return say(conn, "204 No Content", "");
    }
    if (std.mem.eql(u8, req.method, "POST") and std.mem.eql(u8, req.path, "/resize")) {
        const c = std.fmt.parseInt(u16, http.queryValue(req.query, "cols") orelse "", 10) catch 0;
        const r = std.fmt.parseInt(u16, http.queryValue(req.query, "rows") orelse "", 10) catch 0;
        if (c == 0 or r == 0 or c > max_cells_side or r > max_cells_side) return say(conn, "400 Bad Request", std.fmt.bufPrint(&text, "stride-term: cols and rows must be 1 to {d}\n", .{max_cells_side}) catch "");
        lock();
        stream.handler.resize(.{ .cols = c, .rows = r }) catch {};
        generation +%= 1;
        unlock();
        const ws: sys.Winsize = .{ .row = r, .col = c };
        _ = sys.ioctl(master, sys.TIOCSWINSZ, &ws);
        return say(conn, "204 No Content", "");
    }
    return say(conn, "404 Not Found", "");
}

test {
    _ = protocol;
    _ = http;
    _ = grid;
}

fn forkSleeper() !sys.pid_t {
    const pid = sys.fork();
    if (pid < 0) return error.Fork;
    if (pid == 0) {
        sys.sleepMs(5000);
        sys._exit(0);
    }
    return pid;
}

fn reaped(c: *Child) c_int {
    while (true) {
        if (c.tryReap()) |s| return s;
        sys.sleepMs(5);
    }
}

test "a running child is hung up and its status read once it ends" {
    var c: Child = .{ .pid = try forkSleeper() };
    try std.testing.expect(c.tryReap() == null);
    try std.testing.expect(c.hangUp());
    const status = reaped(&c);
    try std.testing.expectEqual(@as(c_int, sys.SIGHUP), status & 0x7f);
}

test "a reaped child is never signalled, since its pid may belong to another process now" {
    const pid = sys.fork();
    if (pid < 0) return error.Fork;
    if (pid == 0) sys._exit(3);
    var c: Child = .{ .pid = pid };
    const status = reaped(&c);
    try std.testing.expectEqual(@as(c_int, 3), (status >> 8) & 0xff);
    try std.testing.expect(!c.hangUp());
    try std.testing.expect(c.tryReap() == null);
}

test "a program starts with every signal at its default and none blocked, whatever the helper inherited" {
    const pid = sys.fork();
    if (pid < 0) return error.Fork;
    if (pid == 0) {
        _ = sys.signal(sys.SIGINT, sys.SIG_IGN);
        var int_only: sys.SigSet = std.mem.zeroes(sys.SigSet);
        if (builtin.os.tag == .macos) int_only = 1 << (sys.SIGINT - 1) else int_only[0] = 1 << (sys.SIGINT - 1);
        _ = sys.sigprocmask(sys.SIG_BLOCK, &int_only, null);
        sys.defaultSignals();
        const was = sys.signal(sys.SIGINT, sys.SIG_DFL);
        // The set starts with every bit on, so a signal the call does not
        // report reads as blocked rather than clear; each signal is then
        // asked about by number.
        var mask: sys.SigSet = undefined;
        @memset(std.mem.asBytes(&mask), 0xff);
        _ = sys.sigprocmask(sys.SIG_BLOCK, null, &mask);
        var clear = true;
        var s: c_int = 1;
        while (s < sys.NSIG_ALL) : (s += 1) {
            if (sys.sigismember(&mask, s) != 0) clear = false;
        }
        sys._exit(if (was == sys.SIG_DFL and clear) 0 else 1);
    }
    var c: Child = .{ .pid = pid };
    const status = reaped(&c);
    try std.testing.expectEqual(@as(c_int, 0), status);
}
