//! stride-term on Windows: the pseudo-terminal is a ConPTY
//! (`CreatePseudoConsole`), and the helper is a second, detached process
//! the launching process starts from its own executable and command line,
//! since Windows has no fork. `posix.zig` is the same interface on macOS
//! and Linux; `main.zig` calls only what both define.
//!
//! The launching process binds the port, then starts the helper with no
//! console and no standard streams, inheriting exactly two pipe ends: one
//! it hands the listening socket, the port it bound, the token, the idle
//! time and the window's pid through, and one the helper reports back on.
//! Neither the token nor the idle time is in the helper's environment, so
//! the program on the terminal, which inherits that environment, never
//! sees them. The window's command call reads the launching process's
//! streams to their end, and the helper holds neither, so the call returns
//! once the launching process exits.
const std = @import("std");
const builtin = @import("builtin");
const w = @import("win32.zig");
const grid = @import("grid.zig");
const cmdline = @import("cmdline.zig");
const protocol = @import("protocol.zig");
const layout = @import("layout.zig");
const layout_windows = @import("layout_windows.zig");

pub const Socket = w.SOCKET;
pub const Ready = w.HANDLE;
pub const PipeRead = w.HANDLE;

/// A connection's thread holds its request buffer and, for a resize, the
/// terminal's reflow, the deepest call a connection makes. Windows commits
/// the stack size a thread is created with, where macOS and Linux only
/// reserve it, so this one is smaller than theirs.
pub const connection_stack = 4 * 1024 * 1024;

/// Whether the terminal is handed a run of printable characters in pieces
/// with no two wide characters side by side (feed.zig). libghostty-vt at
/// the pinned commit, in a debug build for x86_64-windows-gnu, loses the
/// second of two wide characters it prints from one run: the cursor moves
/// past both while the second's two cells stay empty. The windows-2025
/// runner reproduces it in feed.zig's test of the library, and the same
/// text printed one codepoint at a time is right. A ReleaseFast build, the
/// one the packages carry, prints both, so only a debug build, the one
/// `zig build` leaves in a checkout, splits.
pub const split_wide_runs = builtin.mode == .debug;

pub const Mutex = struct {
    l: w.SRWLOCK = null,

    pub fn lock(self: *Mutex) void {
        w.AcquireSRWLockExclusive(&self.l);
    }

    pub fn unlock(self: *Mutex) void {
        w.ReleaseSRWLockExclusive(&self.l);
    }
};

/// Wakes the threads that wait on it while they hold a Mutex.
pub const Cond = struct {
    c: w.CONDITION_VARIABLE = null,

    pub fn wait(self: *Cond, m: *Mutex) void {
        _ = w.SleepConditionVariableSRW(&self.c, &m.l, w.INFINITE, 0);
    }

    pub fn broadcast(self: *Cond) void {
        w.WakeAllConditionVariable(&self.c);
    }
};

const alloc = std.heap.c_allocator;

pub fn monotonicNs() u64 {
    return w.monotonicNs();
}

pub fn sleepMs(ms: u64) void {
    w.Sleep(@intCast(@min(ms, w.INFINITE - 1)));
}

pub fn exit(code: u8) noreturn {
    w.ExitProcess(code);
}

pub fn pid() i32 {
    return @bitCast(w.GetCurrentProcessId());
}

fn writeStd(which: w.DWORD, bytes: []const u8) void {
    const h = w.GetStdHandle(which) orelse return;
    if (h == w.invalid_handle) return;
    w.writeAll(h, bytes);
}

pub fn writeErr(bytes: []const u8) void {
    writeStd(w.STD_ERROR_HANDLE, bytes);
}

pub fn writeOut(bytes: []const u8) void {
    writeStd(w.STD_OUTPUT_HANDLE, bytes);
}

/// An ASCII name as UTF-16, in `buf`.
fn wideName(buf: []u16, name: []const u8) [:0]const u16 {
    for (name, 0..) |c, i| buf[i] = c;
    buf[name.len] = 0;
    return buf[0..name.len :0];
}

fn readEnv(name: []const u8, out: []u8) ?[]const u8 {
    var nbuf: [64]u16 = undefined;
    const wname = wideName(&nbuf, name);
    var value: [1024]u16 = undefined;
    const n = w.GetEnvironmentVariableW(wname, &value, value.len);
    if (n == 0 and w.GetLastError() == w.ERROR_ENVVAR_NOT_FOUND) return null;
    // A value too long for the buffer, or with a character outside ASCII,
    // is no value the helper reads, and reads back as one it refuses.
    const len = @min(if (n >= value.len) out.len else n, out.len);
    for (0..len) |i| out[i] = if (n < value.len and value[i] < 0x80) @intCast(value[i]) else '?';
    return out[0..len];
}

fn setEnv(name: []const u8, value: ?[]const u8) void {
    var nbuf: [64]u16 = undefined;
    const wname = wideName(&nbuf, name);
    if (value) |v| {
        const wv = w.wide(alloc, v) catch return;
        defer alloc.free(wv);
        _ = w.SetEnvironmentVariableW(wname, wv);
    } else {
        _ = w.SetEnvironmentVariableW(wname, null);
    }
}

/// The variable's value copied into `buf`, then removed from this
/// process's environment, which a new process copies.
pub fn takeEnv(name: [:0]const u8, buf: []u8) ?[]const u8 {
    const value = readEnv(name, buf) orelse return null;
    setEnv(name, null);
    return value;
}

/// Every socket the helper opens. Overlapped: on a socket opened without
/// it Windows runs one blocking call at a time, so a shutdown from the
/// accepting thread waits until the call another thread is blocked in
/// returns. Not inherited: the program on the terminal holds none of them.
const socket_flags = w.WSA_FLAG_OVERLAPPED | w.WSA_FLAG_NO_HANDLE_INHERIT;

pub const Listen = union(enum) { ok: Socket, taken, reserved, failed: struct { what: []const u8, code: c_int } };

/// Binds 127.0.0.1 without SO_REUSEADDR, which on Windows would let the
/// socket share a port another socket already holds. A connection of an
/// earlier helper lingering in TIME_WAIT does not refuse a bind without
/// it, and a listener does. The wildcard is tried first: it is refused
/// while anything holds the port on 0.0.0.0 or 127.0.0.1. A port in a
/// range Windows reserves (`netsh interface ipv4 show excludedportrange
/// protocol=tcp`) is refused with an access error rather than as in use.
pub fn listenLoopback(port: u16, backlog: c_int) Listen {
    if (!w.startWinsock()) return .{ .failed = .{ .what = "start Winsock for", .code = w.WSAGetLastError() } };
    if (bindRefused(w.anyAddr(port))) |e| {
        if (e == w.WSAEADDRINUSE) return .taken;
        if (e == w.WSAEACCES) return .reserved;
    }
    const s = w.WSASocketW(w.AF_INET, w.SOCK_STREAM, 0, null, 0, socket_flags);
    if (s == w.invalid_socket) return .{ .failed = .{ .what = "open a socket for", .code = w.WSAGetLastError() } };
    const addr = w.loopbackAddr(port);
    if (w.bind(s, &addr, @sizeOf(w.SockAddrIn)) != 0) {
        const e = w.WSAGetLastError();
        _ = w.closesocket(s);
        if (e == w.WSAEADDRINUSE) return .taken;
        if (e == w.WSAEACCES) return .reserved;
        return .{ .failed = .{ .what = "bind", .code = e } };
    }
    if (w.listen(s, backlog) != 0) return .{ .failed = .{ .what = "listen on", .code = w.WSAGetLastError() } };
    return .{ .ok = s };
}

/// The error a probe socket's bind to `addr` met, or null when it bound.
fn bindRefused(addr: w.SockAddrIn) ?c_int {
    const s = w.WSASocketW(w.AF_INET, w.SOCK_STREAM, 0, null, 0, socket_flags);
    if (s == w.invalid_socket) return null;
    defer _ = w.closesocket(s);
    if (w.bind(s, &addr, @sizeOf(w.SockAddrIn)) == 0) return null;
    return w.WSAGetLastError();
}

pub fn accept(listener: Socket) ?Socket {
    const s = w.accept(listener, null, null);
    if (s == w.invalid_socket) {
        if (w.WSAGetLastError() != w.WSAEINTR) w.Sleep(10);
        return null;
    }
    return s;
}

pub fn recvWithin(conn: Socket, buf: []u8, wait_ms: c_int) usize {
    var fds = [_]w.PollFd{.{ .fd = conn, .events = w.POLLRDNORM }};
    if (w.WSAPoll(&fds, 1, wait_ms) <= 0) return 0;
    const n = w.recv(conn, buf.ptr, @intCast(@min(buf.len, std.math.maxInt(c_int))), 0);
    return if (n <= 0) 0 else @intCast(n);
}

pub fn sendAll(conn: Socket, bytes: []const u8) void {
    w.sendAll(conn, bytes);
}

pub fn closeSocket(s: Socket) void {
    _ = w.closesocket(s);
}

pub fn shutdownSocket(s: Socket) void {
    _ = w.shutdown(s, w.SD_BOTH);
}

/// Names the two pipe ends the helper inherits, as `<handoff>,<ready>` in
/// hexadecimal. Its presence is what tells the helper it is the helper;
/// it removes the variable before anything else.
const handoff_env = "STRIDE_TERM_HANDOFF";

/// What crosses the handoff pipe: the listening socket as
/// WSADuplicateSocketW describes it for the helper's process, the port
/// it is bound to, the token, the idle time, and the window's pid, since
/// the helper's own parent is the launching process.
const Payload = extern struct {
    socket: w.WSAPROTOCOL_INFOW,
    /// WSADuplicateSocketW's error when it could not describe the socket,
    /// else 0.
    socket_error: c_int,
    port: u16,
    token: [protocol.token_len]u8,
    window: i32,
    idle_ns: u64 align(4),
};

pub const Handoff = struct { listener: Socket, port: u16, ready: Ready, token: [protocol.token_len]u8, idle_ns: u64, window: i32 };

/// The process that started the launching process: the window, whose
/// command call runs this executable directly and waits for it. Read in
/// the launching process; 0 when Windows does not say.
pub fn launcherParent() i32 {
    var info: w.ProcessBasicInformation = undefined;
    if (w.NtQueryInformationProcess(w.GetCurrentProcess(), 0, &info, @sizeOf(w.ProcessBasicInformation), null) != 0) return 0;
    return std.math.cast(i32, info.parent_pid) orelse 0;
}

/// A handle on the window that is signalled once it has ended, or null
/// when the window was gone, or never named, when the watch began.
pub const WindowWatch = ?w.HANDLE;

/// Begins watching the window. Called in the helper while the launching
/// process still waits for it to report, so the window, which waits on
/// the launching process, is still running unless it crashed; a handle
/// keeps naming that process after it ends, whatever process later takes
/// its pid.
pub fn watchWindow(window: i32) WindowWatch {
    if (window <= 0) return null;
    return w.OpenProcess(w.SYNCHRONIZE, 0, @bitCast(window));
}

/// Whether the window has ended, without waiting.
pub fn windowEnded(watch: WindowWatch) bool {
    const h = watch orelse return true;
    return w.WaitForSingleObject(h, 0) == w.WAIT_OBJECT_0;
}

/// In the helper: what the launching process handed over, after which
/// the handoff pipe is closed. Null in a launching process. A handoff the
/// helper cannot use is reported through the ready pipe, and the helper
/// ends.
pub fn handedOver() ?Handoff {
    var buf: [64]u8 = undefined;
    const value = readEnv(handoff_env, &buf) orelse return null;
    setEnv(handoff_env, null);
    const comma = std.mem.indexOfScalar(u8, value, ',') orelse exit(@backingInt(protocol.Exit.failed));
    const hand: w.HANDLE = @ptrFromInt(std.fmt.parseInt(usize, value[0..comma], 16) catch exit(@backingInt(protocol.Exit.failed)));
    const ready: w.HANDLE = @ptrFromInt(std.fmt.parseInt(usize, value[comma + 1 ..], 16) catch exit(@backingInt(protocol.Exit.failed)));

    var p: Payload = undefined;
    const got = w.readFull(hand, std.mem.asBytes(&p));
    _ = w.CloseHandle(hand);
    if (got != @sizeOf(Payload)) refuse(ready, "stride-term: the launching process handed the helper nothing\n", .{});
    if (p.socket_error != 0) refuse(ready, "stride-term: the launching process handed the helper no socket (WSA error {d})\n", .{p.socket_error});
    if (!w.startWinsock()) refuse(ready, "stride-term: the helper cannot start Winsock (WSA error {d})\n", .{w.WSAGetLastError()});
    const s = w.WSASocketW(w.FROM_PROTOCOL_INFO, w.FROM_PROTOCOL_INFO, w.FROM_PROTOCOL_INFO, &p.socket, 0, socket_flags);
    if (s == w.invalid_socket) refuse(ready, "stride-term: the helper cannot open the socket it was handed (WSA error {d})\n", .{w.WSAGetLastError()});
    return .{ .listener = s, .port = p.port, .ready = ready, .token = p.token, .idle_ns = p.idle_ns, .window = p.window };
}

fn refuse(ready: Ready, comptime fmt: []const u8, args: anytype) noreturn {
    const status = [_]u8{@backingInt(protocol.Exit.failed)};
    w.writeAll(ready, &status);
    var buf: [256]u8 = undefined;
    w.writeAll(ready, std.fmt.bufPrint(&buf, fmt, args) catch buf[0..]);
    exit(@backingInt(protocol.Exit.failed));
}

pub const Detached = union(enum) {
    helper: Ready,
    launcher: struct { read: PipeRead, pid: i32 },
    failed: struct { what: []const u8, code: c_int },
};

/// Starts the helper as a second process from this executable and this
/// command line, detached from any console, in its own process group, so
/// a Ctrl+C aimed at the window's console does not reach it. Returns in
/// the launching process only: the helper starts over at main and finds
/// its handoff there.
pub fn detach(listener: Socket, port: u16, token: *const [protocol.token_len]u8, idle_ns: u64, window: i32) Detached {
    const inheritable: w.SECURITY_ATTRIBUTES = .{ .bInheritHandle = 1 };
    var ready_r: w.HANDLE = undefined;
    var ready_w: w.HANDLE = undefined;
    var hand_r: w.HANDLE = undefined;
    var hand_w: w.HANDLE = undefined;
    if (w.CreatePipe(&ready_r, &ready_w, &inheritable, 0) == 0) return .{ .failed = .{ .what = "create a pipe", .code = @bitCast(w.GetLastError()) } };
    if (w.CreatePipe(&hand_r, &hand_w, &inheritable, 0) == 0) return .{ .failed = .{ .what = "create a pipe", .code = @bitCast(w.GetLastError()) } };
    _ = w.SetHandleInformation(ready_r, w.HANDLE_FLAG_INHERIT, 0);
    _ = w.SetHandleInformation(hand_w, w.HANDLE_FLAG_INHERIT, 0);

    var marker: [40]u8 = undefined;
    setEnv(handoff_env, std.fmt.bufPrint(&marker, "{x},{x}", .{ @intFromPtr(hand_r), @intFromPtr(ready_w) }) catch unreachable);
    defer setEnv(handoff_env, null);

    const inherited = [_]w.HANDLE{ hand_r, ready_w };
    const attrs = w.AttributeList.init(alloc, w.PROC_THREAD_ATTRIBUTE_HANDLE_LIST, &inherited, @sizeOf(@TypeOf(inherited))) catch
        return .{ .failed = .{ .what = "build the helper's handle list", .code = @bitCast(w.GetLastError()) } };
    defer attrs.deinit(alloc);
    // Standard handles named and null: the helper holds none of the
    // launching process's streams, which the window reads to their end.
    var si: w.STARTUPINFOEXW = .{
        .StartupInfo = .{ .cb = @sizeOf(w.STARTUPINFOEXW), .dwFlags = w.STARTF_USESTDHANDLES },
        .lpAttributeList = attrs.mem.ptr,
    };
    var module: [32768]u16 = undefined;
    const mlen = w.GetModuleFileNameW(null, &module, module.len);
    if (mlen == 0 or mlen >= module.len) return .{ .failed = .{ .what = "find its own executable", .code = @bitCast(w.GetLastError()) } };
    module[mlen] = 0;
    const line = std.mem.span(w.GetCommandLineW());
    const line_copy = alloc.dupeSentinel(u16, line, 0) catch return .{ .failed = .{ .what = "copy its command line", .code = 8 } };
    defer alloc.free(line_copy);

    var pi: w.PROCESS_INFORMATION = undefined;
    const flags = w.DETACHED_PROCESS | w.CREATE_NEW_PROCESS_GROUP | w.EXTENDED_STARTUPINFO_PRESENT;
    if (w.CreateProcessW(module[0..mlen :0], line_copy, null, null, 1, flags, null, null, &si.StartupInfo, &pi) == 0) {
        return .{ .failed = .{ .what = "start the helper", .code = @bitCast(w.GetLastError()) } };
    }
    _ = w.CloseHandle(hand_r);
    _ = w.CloseHandle(ready_w);
    _ = w.CloseHandle(pi.hThread);
    _ = w.CloseHandle(pi.hProcess);

    // A socket that cannot be described for the helper goes over with the
    // error instead, which the helper reports through the ready pipe.
    var p: Payload = .{ .socket = .{}, .socket_error = 0, .port = port, .token = token.*, .window = window, .idle_ns = idle_ns };
    if (w.WSADuplicateSocketW(listener, pi.dwProcessId, &p.socket) != 0) p.socket_error = w.WSAGetLastError();
    w.writeAll(hand_w, std.mem.asBytes(&p));
    _ = w.CloseHandle(hand_w);
    // The listener stays open in this process until it exits, after the
    // helper has reported, so the helper's copy is open by then.
    return .{ .launcher = .{ .read = ready_r, .pid = @bitCast(pi.dwProcessId) } };
}

/// The helper was started with no standard streams, so none need quieting.
pub fn quietStreams() ?c_int {
    return null;
}

pub fn readyWrite(r: Ready, bytes: []const u8) void {
    w.writeAll(r, bytes);
}

pub fn readyClose(r: Ready) void {
    _ = w.CloseHandle(r);
}

pub fn readFull(r: PipeRead, buf: []u8) usize {
    return w.readFull(r, buf);
}

const session_access_w = std.unicode.utf8ToUtf16LeStringLiteral(w.session_access);

/// Written to `tmp` and renamed to `path`, so a reader sees the whole line
/// or none. Its access list is `win32.session_access` and nothing it would take
/// from its folder: only its owner, the user, may open it, the boundary
/// mode 0600 draws on macOS and Linux. The Windows error of the step that
/// failed, or null.
pub fn writeSessionFile(tmp: [:0]const u8, path: [:0]const u8, line: []const u8) ?c_int {
    const wtmp = w.wide(alloc, tmp) catch return 8;
    defer alloc.free(wtmp);
    const wpath = w.wide(alloc, path) catch return 8;
    defer alloc.free(wpath);
    var sd: ?*anyopaque = null;
    if (w.ConvertStringSecurityDescriptorToSecurityDescriptorW(session_access_w, 1, &sd, null) == 0) return @bitCast(w.GetLastError());
    defer _ = w.LocalFree(sd);
    const attrs: w.SECURITY_ATTRIBUTES = .{ .lpSecurityDescriptor = sd, .bInheritHandle = 0 };
    _ = w.DeleteFileW(wtmp);
    const h = w.CreateFileW(wtmp, w.GENERIC_WRITE, 0, &attrs, w.CREATE_NEW, w.FILE_ATTRIBUTE_NORMAL, null);
    if (h == w.invalid_handle) return @bitCast(w.GetLastError());
    w.writeAll(h, line);
    _ = w.CloseHandle(h);
    if (w.MoveFileExW(wtmp, wpath, w.MOVEFILE_REPLACE_EXISTING) == 0) return @bitCast(w.GetLastError());
    return null;
}

pub fn readFile(path: [:0]const u8, buf: []u8) ?[]u8 {
    const wpath = w.wide(alloc, path) catch return null;
    defer alloc.free(wpath);
    const h = w.CreateFileW(wpath, w.GENERIC_READ, w.FILE_SHARE_READ | w.FILE_SHARE_WRITE | w.FILE_SHARE_DELETE, null, w.OPEN_EXISTING, w.FILE_ATTRIBUTE_NORMAL, null);
    if (h == w.invalid_handle) return null;
    defer _ = w.CloseHandle(h);
    const n = w.readFull(h, buf);
    if (n == 0) return null;
    return buf[0..n];
}

pub fn deleteFile(path: [:0]const u8) void {
    const wpath = w.wide(alloc, path) catch return;
    defer alloc.free(wpath);
    _ = w.DeleteFileW(wpath);
}

var console: w.HPCON = undefined;
var input: w.HANDLE = undefined;
var output: w.HANDLE = undefined;
var process: w.HANDLE = undefined;
var job: w.HANDLE = undefined;
var live = false;
var console_lock: Mutex = .{};
var console_closed = false;

pub const Spawned = union(enum) {
    started,
    /// The program could not be started, with the Windows error.
    not_started: u32,
    /// No pseudoconsole could be created, with its HRESULT.
    no_terminal: c_int,
    out_of_memory,
};

/// Starts the program on a new pseudoconsole. CreateProcessW searches for
/// the program as Windows does, appending `.exe` to a name without an
/// extension; a `.cmd` or `.ps1` an installer leaves is not found by its
/// bare name, so the window starts the coach's agents through PowerShell.
/// The program inherits no handle and this process's environment, with
/// the terminal's TERM and COLORTERM.
pub fn spawn(a: std.mem.Allocator, cols: u16, rows: u16, program: []const [:0]const u8) Spawned {
    setEnv("TERM", "xterm-256color");
    setEnv("COLORTERM", "truecolor");
    const args = a.alloc([]const u8, program.len) catch return .out_of_memory;
    defer a.free(args);
    for (program, args) |p, *slot| slot.* = p;
    const line = cmdline.join(a, args) catch |e| return switch (e) {
        error.OutOfMemory => .out_of_memory,
        // ERROR_INVALID_PARAMETER: no command line splits back to these arguments.
        else => .{ .not_started = 87 },
    };
    defer a.free(line);
    const wline = w.wide(a, line) catch return .out_of_memory;
    defer a.free(wline);

    var in_read: w.HANDLE = undefined;
    var out_write: w.HANDLE = undefined;
    if (w.CreatePipe(&in_read, &input, null, 0) == 0) return .{ .no_terminal = @bitCast(w.GetLastError()) };
    if (w.CreatePipe(&output, &out_write, null, 0) == 0) return .{ .no_terminal = @bitCast(w.GetLastError()) };
    const hr = w.CreatePseudoConsole(.{ .X = @intCast(cols), .Y = @intCast(rows) }, in_read, out_write, 0, &console);
    // The pseudoconsole holds its own copies of these two ends; this
    // process's copies would keep the output open after it closes.
    _ = w.CloseHandle(in_read);
    _ = w.CloseHandle(out_write);
    if (hr < 0) return .{ .no_terminal = hr };

    const attrs = w.AttributeList.init(a, w.PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, console, @sizeOf(w.HPCON)) catch {
        w.ClosePseudoConsole(console);
        return .{ .no_terminal = @bitCast(w.GetLastError()) };
    };
    defer attrs.deinit(a);
    var si: w.STARTUPINFOEXW = .{
        .StartupInfo = .{ .cb = @sizeOf(w.STARTUPINFOEXW) },
        .lpAttributeList = attrs.mem.ptr,
    };
    // The program and everything it starts run in a job that ends with this
    // process: an agent leaves children (node, its tools) that closing the
    // pseudoconsole does not reach, and a helper that crashes closes the
    // job's last handle, which ends them all. The program starts suspended,
    // so it starts nothing before it is in the job.
    var pi: w.PROCESS_INFORMATION = undefined;
    const started = w.CreateProcessW(null, wline, null, null, 0, w.EXTENDED_STARTUPINFO_PRESENT | w.CREATE_SUSPENDED, null, null, &si.StartupInfo, &pi) != 0;
    const e: u32 = if (!started) w.GetLastError() else if (!inJob(pi.hProcess)) w.GetLastError() else 0;
    if (e != 0) {
        if (started) {
            _ = w.TerminateProcess(pi.hProcess, 1);
            _ = w.CloseHandle(pi.hThread);
            _ = w.CloseHandle(pi.hProcess);
        }
        w.ClosePseudoConsole(console);
        _ = w.CloseHandle(input);
        _ = w.CloseHandle(output);
        return .{ .not_started = e };
    }
    _ = w.ResumeThread(pi.hThread);
    _ = w.CloseHandle(pi.hThread);
    process = pi.hProcess;
    live = true;
    const waiter = std.Thread.spawn(.{}, closeWhenEnded, .{}) catch {
        _ = w.TerminateProcess(process, 1);
        closeConsole();
        return .out_of_memory;
    };
    waiter.detach();
    return .started;
}

/// Puts the suspended program in a new job that kills every process in it
/// when its last handle closes; false, with the Windows error set, when it
/// cannot.
fn inJob(p: w.HANDLE) bool {
    job = w.CreateJobObjectW(null, null) orelse return false;
    const limits: w.JobLimits = .{ .limit_flags = w.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE };
    if (w.SetInformationJobObject(job, w.JobObjectExtendedLimitInformation, &limits, @sizeOf(w.JobLimits)) == 0) return false;
    return w.AssignProcessToJobObject(job, p) != 0;
}

/// A pseudoconsole's output stays open after its program ends, until the
/// pseudoconsole is closed; closing it once the program has ended ends
/// the output after its last bytes, as a pseudo-terminal's does.
fn closeWhenEnded() void {
    _ = w.WaitForSingleObject(process, w.INFINITE);
    closeConsole();
}

fn closeConsole() void {
    console_lock.lock();
    defer console_lock.unlock();
    if (console_closed) return;
    console_closed = true;
    w.ClosePseudoConsole(console);
}

pub fn ptyWrite(bytes: []const u8) void {
    if (live) w.writeAll(input, bytes);
}

pub fn ptyRead(buf: []u8) usize {
    if (!live) return 0;
    var got: w.DWORD = 0;
    if (w.ReadFile(output, buf.ptr, @intCast(@min(buf.len, 1 << 20)), &got, null) == 0) return 0;
    return got;
}

/// The HRESULT when the pseudoconsole refused the size, else null. A
/// pseudoconsole already closed, its program ended, has nothing to resize.
pub fn ptyResize(cols: u16, rows: u16) ?c_int {
    console_lock.lock();
    defer console_lock.unlock();
    if (!live or console_closed) return null;
    const hr = w.ResizePseudoConsole(console, .{ .X = @intCast(cols), .Y = @intCast(rows) });
    return if (hr < 0) hr else null;
}

/// How the program ended. Windows reports an exit code, never a signal.
pub fn childEnded() grid.ChildState {
    _ = w.WaitForSingleObject(process, w.INFINITE);
    var code: w.DWORD = 0;
    if (w.GetExitCodeProcess(process, &code) == 0) return .{ .state = .exited, .code = -1 };
    return .{ .state = .exited, .code = @bitCast(code) };
}

/// Closes the pseudoconsole, which sends its programs CTRL_CLOSE_EVENT, as
/// closing a console window does, gives the program two seconds to end,
/// then ends every process left in its job, its children included.
pub fn hangUp() void {
    if (!live) return;
    closeConsole();
    _ = w.WaitForSingleObject(process, 2000);
    _ = w.TerminateJobObject(job, 1);
}

/// What the athlete's active keyboard layout types on each of
/// `protocol.layout_keys` (layout_windows.zig); false where the system
/// gives no answer.
pub fn keyboardLayout(out: *layout.Chars) bool {
    return layout_windows.current(out);
}

test {
    _ = layout_windows;
}
