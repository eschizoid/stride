//! stride-term on macOS and Linux: the pseudo-terminal is `forkpty`'s, and
//! the helper is the launching process's fork, in its own session with
//! its standard streams on /dev/null. `windows.zig` is the same interface
//! on Windows; `main.zig` calls only what both define.
const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys.zig");
const grid = @import("grid.zig");

pub const Socket = sys.fd_t;
/// The write end of the pipe the helper reports through; the launching
/// process holds the read end.
pub const Ready = sys.fd_t;
pub const PipeRead = sys.fd_t;

/// A connection's thread holds its request buffer and, for a resize, the
/// terminal's reflow, the deepest call a connection makes; a stack is
/// reserved, not committed, so a generous one costs only address space.
pub const connection_stack = 8 * 1024 * 1024;

pub const Mutex = struct {
    m: std.c.pthread_mutex_t = .{},

    pub fn lock(self: *Mutex) void {
        _ = std.c.pthread_mutex_lock(&self.m);
    }

    pub fn unlock(self: *Mutex) void {
        _ = std.c.pthread_mutex_unlock(&self.m);
    }
};

pub const monotonicNs = sys.monotonicNs;
pub const sleepMs = sys.sleepMs;

pub fn exit(code: u8) noreturn {
    sys._exit(code);
}

pub fn pid() i32 {
    return sys.getpid();
}

pub fn writeErr(bytes: []const u8) void {
    sys.writeAll(2, bytes);
}

pub fn writeOut(bytes: []const u8) void {
    sys.writeAll(1, bytes);
}

/// The variable's value copied into `buf`, cut to its length, then
/// overwritten where it was and removed. `ps eww` reads a process's
/// environment from the memory it started with, which unsetenv only
/// unlinks, so the value is overwritten in place first.
pub fn takeEnv(name: [:0]const u8, buf: []u8) ?[]const u8 {
    const raw = sys.getenv(name) orelse return null;
    const value = std.mem.span(raw);
    const n = @min(value.len, buf.len);
    @memcpy(buf[0..n], value[0..n]);
    @memset(@constCast(raw)[0..value.len], 'x');
    _ = sys.unsetenv(name);
    return buf[0..n];
}

pub const Listen = union(enum) { ok: Socket, taken, reserved, failed: struct { what: []const u8, code: c_int } };

pub fn listenLoopback(port: u16, backlog: c_int) Listen {
    const fd = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    if (fd < 0) return .{ .failed = .{ .what = "open a socket", .code = sys.errno() } };
    sys.setCloexec(fd);
    // Lets a new helper bind while the last one's connections linger in
    // TIME_WAIT; it does not let two listeners share the port.
    const one: c_int = 1;
    _ = sys.setsockopt(fd, sys.SOL_SOCKET, sys.SO_REUSEADDR, &one, @sizeOf(c_int));
    if (wildcardHeld(port)) return .taken;
    const addr = sys.loopbackAddr(port);
    if (sys.bind(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0) {
        const e = sys.errno();
        if (e == sys.EADDRINUSE) return .taken;
        return .{ .failed = .{ .what = "bind", .code = e } };
    }
    if (sys.listen(fd, backlog) != 0) return .{ .failed = .{ .what = "listen on", .code = sys.errno() } };
    return .{ .ok = fd };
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

/// The next connection, or null when accept failed: out of descriptors or
/// interrupted, which the caller waits out rather than spinning.
pub fn accept(listener: Socket) ?Socket {
    const conn = sys.accept(listener, null, null);
    if (conn < 0) {
        if (sys.errno() != sys.EINTR) sys.sleepMs(10);
        return null;
    }
    sys.setCloexec(conn);
    return conn;
}

/// Reads what arrives within `wait_ms` into `buf`; 0 when the peer has
/// closed or nothing came.
pub fn recvWithin(conn: Socket, buf: []u8, wait_ms: c_int) usize {
    var fds = [_]sys.PollFd{.{ .fd = conn, .events = sys.POLLIN }};
    if (sys.poll(&fds, 1, wait_ms) <= 0) return 0;
    const n = sys.read(conn, buf.ptr, buf.len);
    return if (n <= 0) 0 else @intCast(n);
}

pub fn sendAll(conn: Socket, bytes: []const u8) void {
    sys.writeAll(conn, bytes);
}

pub fn closeSocket(s: Socket) void {
    _ = sys.close(s);
}

pub fn shutdownSocket(s: Socket) void {
    _ = sys.shutdown(s, sys.SHUT_RDWR);
}

/// What the launching process passed the helper, on systems where the
/// helper is a new process rather than a fork. Never on these.
pub const Handoff = struct { listener: Socket, port: u16, ready: Ready, token: [32]u8, idle_ns: u64 };

pub fn handedOver() ?Handoff {
    return null;
}

pub const Detached = union(enum) {
    /// In the helper: report through this, then close it.
    helper: Ready,
    /// In the launching process: the helper's pid, and the end it reports to.
    launcher: struct { read: PipeRead, pid: i32 },
    failed: struct { what: []const u8, code: c_int },
};

/// Forks the helper off the launching process. The helper starts its own
/// session, so the window's process group and terminal are not its own.
/// The port, the token and the idle time are already in this process's
/// memory, which the fork keeps.
pub fn detach(listener: Socket, port: u16, token: *const [32]u8, idle_ns: u64) Detached {
    _ = port;
    _ = token;
    _ = idle_ns;
    var ready: [2]sys.fd_t = undefined;
    if (sys.pipe(&ready) != 0) return .{ .failed = .{ .what = "create a pipe", .code = sys.errno() } };
    sys.setCloexec(ready[0]);
    sys.setCloexec(ready[1]);
    const forked = sys.fork();
    if (forked < 0) return .{ .failed = .{ .what = "fork", .code = sys.errno() } };
    if (forked > 0) {
        _ = sys.close(ready[1]);
        _ = sys.close(listener);
        return .{ .launcher = .{ .read = ready[0], .pid = forked } };
    }
    _ = sys.close(ready[0]);
    _ = sys.setsid();
    // A window that closes a connection early must not end the helper.
    _ = sys.signal(sys.SIGPIPE, sys.SIG_IGN);
    return .{ .helper = ready[1] };
}

/// Points the helper's standard streams at /dev/null; the errno when
/// /dev/null cannot be opened.
pub fn quietStreams() ?c_int {
    const devnull = sys.open("/dev/null", sys.O_RDWR);
    if (devnull < 0) return sys.errno();
    _ = sys.dup2(devnull, 0);
    _ = sys.dup2(devnull, 1);
    _ = sys.dup2(devnull, 2);
    if (devnull > 2) _ = sys.close(devnull);
    return null;
}

pub fn readyWrite(r: Ready, bytes: []const u8) void {
    sys.writeAll(r, bytes);
}

pub fn readyClose(r: Ready) void {
    _ = sys.close(r);
}

/// Reads until the buffer is full or every writer has closed its end.
pub fn readFull(r: PipeRead, buf: []u8) usize {
    var len: usize = 0;
    while (len < buf.len) {
        const n = sys.read(r, buf[len..].ptr, buf.len - len);
        if (n < 0 and sys.errno() == sys.EINTR) continue;
        if (n <= 0) break;
        len += @intCast(n);
    }
    return len;
}

/// Written to `tmp` and renamed to `path`, so a reader sees the whole line
/// or none; created 0600, so only the user can read the token. The errno
/// of the step that failed, or null.
pub fn writeSessionFile(tmp: [:0]const u8, path: [:0]const u8, line: []const u8) ?c_int {
    _ = sys.unlink(tmp);
    const fd = sys.open(tmp, sys.O_WRONLY | sys.O_CREAT | sys.O_EXCL | sys.O_CLOEXEC, @as(c_uint, 0o600));
    if (fd < 0) return sys.errno();
    _ = sys.fchmod(fd, 0o600);
    sys.writeAll(fd, line);
    _ = sys.close(fd);
    if (sys.rename(tmp, path) != 0) return sys.errno();
    return null;
}

pub fn readFile(path: [:0]const u8, buf: []u8) ?[]u8 {
    const fd = sys.open(path, sys.O_RDONLY | sys.O_CLOEXEC);
    if (fd < 0) return null;
    defer _ = sys.close(fd);
    const n = sys.read(fd, buf.ptr, buf.len);
    if (n <= 0) return null;
    return buf[0..@intCast(n)];
}

pub fn deleteFile(path: [:0]const u8) void {
    _ = sys.unlink(path);
}

var master: sys.fd_t = -1;
var child: Child = .{};

pub const Spawned = union(enum) {
    started,
    /// The program could not be started, with the system's error number.
    /// Here the forked child says so itself, on the terminal, so this is
    /// Windows' alone.
    not_started: u32,
    /// No pseudo-terminal could be opened, with the system's error number.
    no_terminal: c_int,
    out_of_memory,
};

pub fn spawn(alloc: std.mem.Allocator, cols: u16, rows: u16, program: []const [:0]const u8) Spawned {
    const argv = alloc.alloc(?[*:0]const u8, program.len + 1) catch return .out_of_memory;
    for (program, 0..) |arg, i| argv[i] = arg.ptr;
    argv[program.len] = null;
    const argvz: [*:null]const ?[*:0]const u8 = @ptrCast(argv.ptr);
    const ws: sys.Winsize = .{ .row = rows, .col = cols };
    const p = sys.forkpty(&master, null, null, &ws);
    if (p < 0) return .{ .no_terminal = sys.errno() };
    if (p == 0) {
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
    child.pid = p;
    return .started;
}

pub fn ptyWrite(bytes: []const u8) void {
    sys.writeAll(master, bytes);
}

/// What the program wrote; 0 once the terminal has closed.
pub fn ptyRead(buf: []u8) usize {
    while (true) {
        const n = sys.read(master, buf.ptr, buf.len);
        if (n < 0 and sys.errno() == sys.EINTR) continue;
        return if (n <= 0) 0 else @intCast(n);
    }
}

/// The errno when the pseudo-terminal refused the size, else null.
pub fn ptyResize(cols: u16, rows: u16) ?c_int {
    const ws: sys.Winsize = .{ .row = rows, .col = cols };
    return if (sys.ioctl(master, sys.TIOCSWINSZ, &ws) != 0) sys.errno() else null;
}

/// How the program ended, once the terminal has closed; the terminal can
/// close a moment before the child ends.
pub fn childEnded() grid.ChildState {
    const status = while (true) {
        if (child.tryReap()) |s| break s;
        sys.sleepMs(20);
    };
    return stateOf(status);
}

fn stateOf(status: c_int) grid.ChildState {
    if (status == -1) return .{ .state = .exited, .code = -1 };
    if (status & 0x7f == 0) return .{ .state = .exited, .code = (status >> 8) & 0xff };
    return .{ .state = .signaled, .code = status & 0x7f };
}

/// Sends the program's process group SIGHUP, as a terminal that closes
/// does, gives it two seconds to end, then sends SIGKILL to whatever of
/// it is left, the processes it started included. forkpty makes the
/// program a session leader, so its pid is its group's id, and a group's
/// id is given to no new process while the group has a member, so the
/// signals reach only the program and what it started. The two seconds
/// are read from the clock, not counted in sleeps: macOS coalesces the
/// timers of a background process, and a 50 ms sleep there can last
/// twice that or more.
pub fn hangUp() void {
    if (!child.hangUp()) return;
    const group = -child.pid;
    const deadline = sys.monotonicNs() + 2 * std.time.ns_per_s;
    while (sys.monotonicNs() < deadline and sys.kill(group, 0) == 0) sys.sleepMs(50);
    if (sys.kill(group, 0) == 0) _ = sys.kill(group, sys.SIGKILL);
}

/// The program on the terminal. Reaping it and signalling it take one
/// lock, and a reaped pid is never signalled: the system may already have
/// given that number to another process.
const Child = struct {
    mutex: Mutex = .{},
    pid: sys.pid_t = -1,
    reaped: bool = false,

    /// The child's wait status once it has ended, reaping it; null while
    /// it runs.
    fn tryReap(self: *Child) ?c_int {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.reaped or self.pid <= 0) return null;
        var status: c_int = 0;
        const r = sys.waitpid(self.pid, &status, sys.WNOHANG);
        if (r == 0 or (r < 0 and sys.errno() == sys.EINTR)) return null;
        self.reaped = true;
        // A failed wait leaves no status to report; -1 reads as no exit code.
        return if (r == self.pid) status else -1;
    }

    /// Sends the child's process group SIGHUP unless the child has been
    /// reaped; true when sent.
    fn hangUp(self: *Child) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.reaped or self.pid <= 0) return false;
        _ = sys.kill(-self.pid, sys.SIGHUP);
        return true;
    }
};

fn forkSleeper() !sys.pid_t {
    const p = sys.fork();
    if (p < 0) return error.Fork;
    if (p == 0) {
        // A group of its own, as forkpty gives the program.
        _ = sys.setsid();
        sys.sleepMs(5000);
        sys._exit(0);
    }
    // Its group exists once it has called setsid.
    var waited: u32 = 0;
    while (waited < 2000 and sys.kill(-p, 0) != 0) : (waited += 5) sys.sleepMs(5);
    return p;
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
    try std.testing.expectEqual(grid.ChildState{ .state = .signaled, .code = sys.SIGHUP }, stateOf(status));
}

test "a reaped child is never signalled, since its pid may belong to another process now" {
    const p = sys.fork();
    if (p < 0) return error.Fork;
    if (p == 0) sys._exit(3);
    var c: Child = .{ .pid = p };
    const status = reaped(&c);
    try std.testing.expectEqual(@as(c_int, 3), (status >> 8) & 0xff);
    try std.testing.expectEqual(grid.ChildState{ .state = .exited, .code = 3 }, stateOf(status));
    try std.testing.expect(!c.hangUp());
    try std.testing.expect(c.tryReap() == null);
}

test "a program starts with every signal at its default and none blocked, whatever the helper inherited" {
    const p = sys.fork();
    if (p < 0) return error.Fork;
    if (p == 0) {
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
    var c: Child = .{ .pid = p };
    const status = reaped(&c);
    try std.testing.expectEqual(@as(c_int, 0), status);
}
