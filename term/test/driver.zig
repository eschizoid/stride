//! Drives the built stride-term as a window would: launches it with a
//! token in its environment, talks to it over loopback, and reads what it
//! leaves on disk. Each test starts its own helper on its own port and
//! session directory, and stops it when the test ends.
//!
//! The tests are the same on every system. What differs is below them in
//! `os`, and in the programs the helper runs: /bin/sh scripts on macOS and
//! Linux, and on Windows, which has no shell to run them, the modes of
//! `probe.zig`, each doing what one script does.
const std = @import("std");
const builtin = @import("builtin");
const protocol = @import("protocol");
const build_options = @import("build_options");

const windows = builtin.os.tag == .windows;
const alloc = std.testing.allocator;
const token = "0123456789abcdef0123456789abcdef";
const other_token = "fedcba9876543210fedcba9876543210";
const version_text = std.fmt.comptimePrint("{d}", .{protocol.version});

/// The programs the tests run on the helper's terminal.
const programs = if (windows) struct {
    const probe = build_options.probe;
    /// Reads its terminal and does nothing else; typing echoes.
    const sleeper = [_][]const u8{ probe, "sleep" };
    const talk = [_][]const u8{ probe, "talk" };
    const query = [_][]const u8{ probe, "query" };
    const env = [_][]const u8{ probe, "env" };
    const kitty = [_][]const u8{ probe, "kitty" };
    const lines = [_][]const u8{ probe, "lines" };
    const missing = "C:\\nonexistent\\stride-term-program.exe";
    fn pidThenSleep(path: []const u8) ![]const []const u8 {
        return alloc.dupe([]const u8, &.{ probe, "pid", path });
    }
    /// Starts a process that holds no console and ignores the hang-up, and
    /// writes its pid to `path`.
    fn tree(path: []const u8) ![]const []const u8 {
        return alloc.dupe([]const u8, &.{ probe, "tree", path });
    }
    fn freeTree(argv: []const []const u8) void {
        alloc.free(argv);
    }
    fn freePidThenSleep(argv: []const []const u8) void {
        alloc.free(argv);
    }
} else struct {
    const sleeper = [_][]const u8{ "/bin/sh", "-c", "sleep 30" };
    const talk = [_][]const u8{ "/bin/sh", "-c", "printf 'hello \\033[31mred\\033[0m\\r\\n'; IFS= read -r line; printf 'got:%s\\r\\n' \"$line\"; IFS= read -r _; stty size; sleep 30" };
    // ESC [ 6 n asks for the cursor position; the reply is six bytes,
    // shown with its ESC as E.
    const query = [_][]const u8{ "/bin/sh", "-c", "stty raw -echo; printf '\\033[6n'; r=$(dd bs=1 count=6 2>/dev/null | tr '\\033' E); stty sane; printf 'reply:%s\\r\\n' \"$r\"; sleep 30" };
    const env = [_][]const u8{ "/bin/sh", "-c", "printf 'env:[%s][%s][%s][%s]\\r\\n' \"$TERM\" \"$COLORTERM\" \"$STRIDE_TERM_TOKEN\" \"$STRIDE_TERM_IDLE_MS\"; sleep 30" };
    // a one-pixel RGB image in the Kitty graphics protocol, between brackets
    const kitty = [_][]const u8{ "/bin/sh", "-c", "printf 'img:[\\033_Ga=T,f=24,s=1,v=1,q=2;AAAA\\033\\\\]\\r\\n'; sleep 30" };
    // thirty numbered lines, more than the terminal's rows
    const lines = [_][]const u8{ "/bin/sh", "-c", "i=1; while [ $i -le 30 ]; do printf 'line %d\\r\\n' $i; i=$((i + 1)); done; sleep 30" };
    const missing = "/nonexistent/stride-term-program";
    fn pidThenSleep(path: []const u8) ![]const []const u8 {
        const script = try std.fmt.allocPrint(alloc, "echo $$ > {s}; exec sleep 30", .{path});
        errdefer alloc.free(script);
        return alloc.dupe([]const u8, &.{ "/bin/sh", "-c", script });
    }
    fn freePidThenSleep(argv: []const []const u8) void {
        alloc.free(argv[2]);
        alloc.free(argv);
    }
    /// Starts a process in the background that ignores the hang-up, and
    /// writes its pid to `path`.
    fn tree(path: []const u8) ![]const []const u8 {
        const script = try std.fmt.allocPrint(alloc, "nohup sleep 30 >/dev/null 2>&1 & echo $! > {s}; sleep 30", .{path});
        errdefer alloc.free(script);
        return alloc.dupe([]const u8, &.{ "/bin/sh", "-c", script });
    }
    fn freeTree(argv: []const []const u8) void {
        alloc.free(argv[2]);
        alloc.free(argv);
    }
};

/// How long a program has to put its first text on the grid, on every
/// system; a Windows console program starts behind a console host of its
/// own, the slowest start of the three.
const first_text_ms: u64 = 15000;

const Launch = struct {
    status: u8,
    out: []u8,
    err: []u8,
    /// The stand-in the launch ran under, which the helper takes for its
    /// window; null when the driver ran it.
    window: ?i32 = null,

    fn deinit(self: Launch) void {
        alloc.free(self.out);
        alloc.free(self.err);
    }
};

/// The process a launch runs under, which the helper takes for its window
/// (protocol.zig): the helper stays while that process lives.
const Window = enum {
    /// The driver itself, which outlives every test: the window lives.
    driver,
    /// A stand-in that runs the launch, then waits until the test ends it.
    stand_in,
    /// A stand-in that ends as soon as the launch has answered: a window
    /// that quit.
    quits,
};

const Options = struct {
    protocol: []const u8 = version_text,
    token: ?[]const u8 = token,
    idle_ms: ?[]const u8 = null,
    /// The ports argument as written, in place of the one port a launch is given.
    ports: ?[]const u8 = null,
    /// The value of protocol.port_env, when set.
    port_env: ?[]const u8 = null,
    cols: []const u8 = "40",
    rows: []const u8 = "8",
    window: Window = .driver,
};

/// Everything the tests do that the systems do differently.
const os = if (windows) Win else Posix;

const Posix = struct {
    const sys = @import("sys");
    const Socket = sys.fd_t;

    fn monotonicNs() u64 {
        return sys.monotonicNs();
    }
    fn sleepMs(ms: u64) void {
        sys.sleepMs(ms);
    }

    fn readAll(fd: sys.fd_t) ![]u8 {
        var list: std.ArrayList(u8) = .empty;
        errdefer list.deinit(alloc);
        var buf: [4096]u8 = undefined;
        while (true) {
            const n = sys.read(fd, &buf, buf.len);
            if (n < 0 and sys.errno() == sys.EINTR) continue;
            if (n <= 0) break;
            try list.appendSlice(alloc, buf[0..@intCast(n)]);
        }
        return list.toOwnedSlice(alloc);
    }

    /// Runs a program to completion, as the window's command call does,
    /// with only PATH and `extra` in its environment.
    fn run(argv_in: []const []const u8, extra: []const []const u8) !Launch {
        var owned: std.ArrayList([:0]u8) = .empty;
        defer {
            for (owned.items) |s| alloc.free(s);
            owned.deinit(alloc);
        }
        var argv: std.ArrayList(?[*:0]const u8) = .empty;
        defer argv.deinit(alloc);
        for (argv_in) |arg| {
            const z = try alloc.dupeSentinel(u8, arg, 0);
            try owned.append(alloc, z);
            try argv.append(alloc, z.ptr);
        }
        try argv.append(alloc, null);
        var envp: std.ArrayList(?[*:0]const u8) = .empty;
        defer envp.deinit(alloc);
        try envp.append(alloc, "PATH=/usr/bin:/bin");
        for (extra) |e| {
            const z = try alloc.dupeSentinel(u8, e, 0);
            try owned.append(alloc, z);
            try envp.append(alloc, z.ptr);
        }
        try envp.append(alloc, null);

        var out: [2]sys.fd_t = undefined;
        var err: [2]sys.fd_t = undefined;
        if (sys.pipe(&out) != 0) return error.Pipe;
        if (sys.pipe(&err) != 0) return error.Pipe;
        const pid = sys.fork();
        if (pid < 0) return error.Fork;
        if (pid == 0) {
            _ = sys.dup2(out[1], 1);
            _ = sys.dup2(err[1], 2);
            for ([_]sys.fd_t{ out[0], out[1], err[0], err[1] }) |fd| _ = sys.close(fd);
            _ = sys.execve(argv.items[0].?, @ptrCast(argv.items.ptr), @ptrCast(envp.items.ptr));
            sys._exit(126);
        }
        _ = sys.close(out[1]);
        _ = sys.close(err[1]);
        defer _ = sys.close(out[0]);
        defer _ = sys.close(err[0]);
        // Both streams reach end of file only once the helper has let go of
        // them, which is what lets the window's command call return.
        const stdout = try readAll(out[0]);
        errdefer alloc.free(stdout);
        const stderr = try readAll(err[0]);
        var status: c_int = 0;
        _ = sys.waitpid(pid, &status, 0);
        return .{ .status = @intCast((status >> 8) & 0xff), .out = stdout, .err = stderr };
    }

    fn readExact(fd: sys.fd_t, buf: []u8) bool {
        var len: usize = 0;
        while (len < buf.len) {
            const n = sys.read(fd, buf[len..].ptr, buf.len - len);
            if (n < 0 and sys.errno() == sys.EINTR) continue;
            if (n <= 0) return false;
            len += @intCast(n);
        }
        return true;
    }

    /// Runs a program to completion as `run` does, from a stand-in: a
    /// forked process that runs it, reports what it answered, and then
    /// waits, for at most a minute, until `endWindow` ends it. The program
    /// is the stand-in's child, so a helper takes the stand-in for its
    /// window.
    fn runAsWindow(argv: []const []const u8, extra: []const []const u8) !Launch {
        var report: [2]sys.fd_t = undefined;
        if (sys.pipe(&report) != 0) return error.Pipe;
        const stand_in = sys.fork();
        if (stand_in < 0) return error.Fork;
        if (stand_in == 0) {
            _ = sys.close(report[0]);
            sys.setCloexec(report[1]);
            const l = run(argv, extra) catch sys._exit(126);
            var head: [9]u8 = undefined;
            head[0] = l.status;
            std.mem.writeInt(u32, head[1..5], @intCast(l.out.len), .little);
            std.mem.writeInt(u32, head[5..9], @intCast(l.err.len), .little);
            sys.writeAll(report[1], &head);
            sys.writeAll(report[1], l.out);
            sys.writeAll(report[1], l.err);
            sys.sleepMs(60_000);
            sys._exit(0);
        }
        _ = sys.close(report[1]);
        defer _ = sys.close(report[0]);
        errdefer endWindow(stand_in);
        var head: [9]u8 = undefined;
        if (!readExact(report[0], &head)) return error.StandIn;
        const out = try alloc.alloc(u8, std.mem.readInt(u32, head[1..5], .little));
        errdefer alloc.free(out);
        const err = try alloc.alloc(u8, std.mem.readInt(u32, head[5..9], .little));
        errdefer alloc.free(err);
        if (!readExact(report[0], out) or !readExact(report[0], err)) return error.StandIn;
        return .{ .status = head[0], .out = out, .err = err, .window = stand_in };
    }

    /// Ends a stand-in at once, as a window that crashes ends.
    fn endWindow(pid: i32) void {
        _ = sys.kill(pid, sys.SIGKILL);
        var status: c_int = 0;
        _ = sys.waitpid(pid, &status, 0);
    }

    /// A process that has ended but is not yet reaped still answers signal 0;
    /// on Linux its state in /proc is Z, and it counts as gone.
    fn processAlive(pid: i32) bool {
        if (sys.kill(pid, 0) != 0) return false;
        if (builtin.os.tag != .linux) return true;
        var path: [64]u8 = undefined;
        const fd = sys.open(std.fmt.bufPrintSentinel(&path, "/proc/{d}/stat", .{pid}, 0) catch unreachable, sys.O_RDONLY);
        if (fd < 0) return false;
        defer _ = sys.close(fd);
        var buf: [512]u8 = undefined;
        const n = sys.read(fd, &buf, buf.len);
        if (n <= 0) return false;
        const stat = buf[0..@intCast(n)];
        // pid (comm) state ...: the name may hold spaces, so read past its last ')'
        const close_paren = std.mem.lastIndexOfScalar(u8, stat, ')') orelse return true;
        return close_paren + 2 >= stat.len or stat[close_paren + 2] != 'Z';
    }

    fn stop(pid: i32) void {
        _ = sys.kill(pid, sys.SIGTERM);
    }

    fn tempDir() ![:0]u8 {
        const base = if (sys.getenv("TMPDIR")) |t| std.mem.span(t) else "/tmp";
        const template = try std.fmt.allocPrintSentinel(alloc, "{s}/stride-term-test.XXXXXX", .{std.mem.trimEnd(u8, base, "/")}, 0);
        if (sys.mkdtemp(template.ptr) == null) return error.Mkdtemp;
        return template;
    }

    fn exists(path: [:0]const u8) bool {
        return sys.access(path, 0) == 0;
    }

    fn readFile(path: [:0]const u8) ![]u8 {
        const fd = sys.open(path, sys.O_RDONLY);
        if (fd < 0) return error.Open;
        defer _ = sys.close(fd);
        return readAll(fd);
    }

    fn removeFile(path: [:0]const u8) void {
        _ = sys.unlink(path);
    }

    fn removeDir(path: [:0]const u8) void {
        _ = sys.rmdir(path);
    }

    fn socket() Socket {
        return sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    }
    fn close(s: Socket) void {
        _ = sys.close(s);
    }
    fn connect(s: Socket, port: u16) bool {
        const addr = sys.loopbackAddr(port);
        return sys.connect(s, &addr, @sizeOf(sys.SockAddrIn)) == 0;
    }
    fn bindListen(s: Socket, port: u16, wildcard: bool) bool {
        const addr = if (wildcard) sys.anyAddr(port) else sys.loopbackAddr(port);
        return sys.bind(s, &addr, @sizeOf(sys.SockAddrIn)) == 0 and sys.listen(s, 1) == 0;
    }
    /// A port nothing listens on now: the kernel's pick for a socket bound to 0.
    fn freePort() !u16 {
        const fd = socket();
        defer close(fd);
        const addr = sys.loopbackAddr(0);
        if (sys.bind(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0) return error.Bind;
        var got: sys.SockAddrIn = undefined;
        var len: u32 = @sizeOf(sys.SockAddrIn);
        if (sys.getsockname(fd, &got, &len) != 0) return error.Sockname;
        return std.mem.bigToNative(u16, got.port);
    }
    fn sendAll(s: Socket, bytes: []const u8) void {
        sys.writeAll(s, bytes);
    }
    fn sendSome(s: Socket, bytes: []const u8) void {
        _ = sys.write(s, bytes.ptr, bytes.len);
    }
    fn recvAll(s: Socket) ![]u8 {
        return readAll(s);
    }
    /// Whether the helper has closed its end: readable, with nothing to read.
    fn closedByPeer(s: Socket) bool {
        var fds = [_]sys.PollFd{.{ .fd = s, .events = sys.POLLIN }};
        if (sys.poll(&fds, 1, 0) <= 0) return false;
        var buf: [256]u8 = undefined;
        return sys.read(s, &buf, buf.len) <= 0;
    }
    /// A write to a connection the helper closed must fail, not end the test.
    fn survivePeerClose() void {
        _ = sys.signal(sys.SIGPIPE, sys.SIG_IGN);
    }
    /// SO_REUSEADDR, which the helper sets so a port its last connections
    /// hold in TIME_WAIT can be bound again.
    fn asHelperBinds(s: Socket) void {
        const one: c_int = 1;
        _ = sys.setsockopt(s, sys.SOL_SOCKET, sys.SO_REUSEADDR, &one, @sizeOf(c_int));
    }
};

const Win = struct {
    const w = @import("win32");
    const cmdline = @import("cmdline");
    const Socket = w.SOCKET;

    fn monotonicNs() u64 {
        return w.monotonicNs();
    }
    fn sleepMs(ms: u64) void {
        w.Sleep(@intCast(ms));
    }

    fn readAll(h: w.HANDLE) ![]u8 {
        var list: std.ArrayList(u8) = .empty;
        errdefer list.deinit(alloc);
        var buf: [4096]u8 = undefined;
        while (true) {
            var got: w.DWORD = 0;
            if (w.ReadFile(h, &buf, buf.len, &got, null) == 0 or got == 0) break;
            try list.appendSlice(alloc, buf[0..got]);
        }
        return list.toOwnedSlice(alloc);
    }

    /// Sets `NAME=VALUE` in this process's environment, or removes NAME.
    fn setEnv(entry: []const u8, remove: bool) !void {
        const eq = std.mem.indexOfScalar(u8, entry, '=') orelse return error.BadEntry;
        const name = try w.wide(alloc, entry[0..eq]);
        defer alloc.free(name);
        if (remove) {
            _ = w.SetEnvironmentVariableW(name, null);
            return;
        }
        const value = try w.wide(alloc, entry[eq + 1 ..]);
        defer alloc.free(value);
        _ = w.SetEnvironmentVariableW(name, value);
    }

    /// Runs a program to completion, as the window's command call does:
    /// both its streams are read to their end, which comes only once every
    /// process holding them has let go. It inherits this process's
    /// environment, which Winsock needs, with the helper's variables only
    /// as `extra` sets them.
    fn run(argv: []const []const u8, extra: []const []const u8) !Launch {
        for ([_][]const u8{ protocol.token_env ++ "=", protocol.idle_env ++ "=" }) |e| try setEnv(e, true);
        for (extra) |e| try setEnv(e, false);
        defer for (extra) |e| setEnv(e, true) catch {};

        const inheritable: w.SECURITY_ATTRIBUTES = .{ .bInheritHandle = 1 };
        var out_r: w.HANDLE = undefined;
        var out_w: w.HANDLE = undefined;
        var err_r: w.HANDLE = undefined;
        var err_w: w.HANDLE = undefined;
        if (w.CreatePipe(&out_r, &out_w, &inheritable, 0) == 0) return error.Pipe;
        if (w.CreatePipe(&err_r, &err_w, &inheritable, 0) == 0) return error.Pipe;
        _ = w.SetHandleInformation(out_r, w.HANDLE_FLAG_INHERIT, 0);
        _ = w.SetHandleInformation(err_r, w.HANDLE_FLAG_INHERIT, 0);
        defer _ = w.CloseHandle(out_r);
        defer _ = w.CloseHandle(err_r);

        const line = try cmdline.join(alloc, argv);
        defer alloc.free(line);
        const wline = try w.wide(alloc, line);
        defer alloc.free(wline);
        var si: w.STARTUPINFOW = .{ .cb = @sizeOf(w.STARTUPINFOW), .dwFlags = w.STARTF_USESTDHANDLES, .hStdOutput = out_w, .hStdError = err_w };
        var pi: w.PROCESS_INFORMATION = undefined;
        const started = w.CreateProcessW(null, wline, null, null, 1, 0, null, null, &si, &pi);
        _ = w.CloseHandle(out_w);
        _ = w.CloseHandle(err_w);
        if (started == 0) return error.Spawn;
        defer _ = w.CloseHandle(pi.hProcess);
        _ = w.CloseHandle(pi.hThread);
        const stdout = try readAll(out_r);
        errdefer alloc.free(stdout);
        const stderr = try readAll(err_r);
        _ = w.WaitForSingleObject(pi.hProcess, w.INFINITE);
        var code: w.DWORD = 0;
        _ = w.GetExitCodeProcess(pi.hProcess, &code);
        return .{ .status = @truncate(code), .out = stdout, .err = stderr };
    }

    /// Runs a program to completion as `run` does, from a stand-in: the
    /// probe's `window` mode, which runs it, writes what it answered to
    /// files beside a path it is given, and then waits, for at most a
    /// minute, until `endWindow` ends it. The program is the stand-in's
    /// child, so a helper takes the stand-in for its window.
    fn runAsWindow(argv: []const []const u8, extra: []const []const u8) !Launch {
        for ([_][]const u8{ protocol.token_env ++ "=", protocol.idle_env ++ "=" }) |e| try setEnv(e, true);
        for (extra) |e| try setEnv(e, false);
        defer for (extra) |e| setEnv(e, true) catch {};

        const dir = try tempDir();
        defer alloc.free(dir);
        defer removeDir(dir);
        const base = try std.fmt.allocPrintSentinel(alloc, "{s}\\launch", .{dir}, 0);
        defer alloc.free(base);
        var names: [3][:0]u8 = undefined;
        for (&names, [_][]const u8{ "status", "out", "err" }) |*n, ext| n.* = try std.fmt.allocPrintSentinel(alloc, "{s}.{s}", .{ base, ext }, 0);
        defer for (names) |n| {
            removeFile(n);
            alloc.free(n);
        };

        var args: std.ArrayList([]const u8) = .empty;
        defer args.deinit(alloc);
        try args.appendSlice(alloc, &.{ build_options.probe, "window", base });
        try args.appendSlice(alloc, argv);
        const line = try cmdline.join(alloc, args.items);
        defer alloc.free(line);
        const wline = try w.wide(alloc, line);
        defer alloc.free(wline);
        var si: w.STARTUPINFOW = .{ .cb = @sizeOf(w.STARTUPINFOW) };
        var pi: w.PROCESS_INFORMATION = undefined;
        if (w.CreateProcessW(null, wline, null, null, 0, w.DETACHED_PROCESS, null, null, &si, &pi) == 0) return error.Spawn;
        _ = w.CloseHandle(pi.hThread);
        _ = w.CloseHandle(pi.hProcess);
        const stand_in: i32 = @bitCast(pi.dwProcessId);
        errdefer endWindow(stand_in);

        // The status is written last, once the other two are whole.
        const deadline = monotonicNs() + 30 * std.time.ns_per_s;
        while (!exists(names[0])) {
            if (monotonicNs() > deadline or !Win.processAlive(stand_in)) return error.StandIn;
            sleepMs(20);
        }
        const status_text = try readFile(names[0]);
        defer alloc.free(status_text);
        const status = std.fmt.parseInt(u8, std.mem.trim(u8, status_text, " \r\n"), 10) catch return error.StandIn;
        const out = try readFile(names[1]);
        errdefer alloc.free(out);
        const err = try readFile(names[2]);
        return .{ .status = status, .out = out, .err = err, .window = stand_in };
    }

    /// Ends a stand-in at once, as a window that crashes ends.
    fn endWindow(pid: i32) void {
        const h = w.OpenProcess(w.PROCESS_TERMINATE | w.SYNCHRONIZE, 0, @bitCast(pid)) orelse return;
        defer _ = w.CloseHandle(h);
        _ = w.TerminateProcess(h, 1);
        _ = w.WaitForSingleObject(h, 5000);
    }

    fn processAlive(pid: i32) bool {
        const h = w.OpenProcess(w.SYNCHRONIZE | w.PROCESS_QUERY_LIMITED_INFORMATION, 0, @bitCast(pid)) orelse return false;
        defer _ = w.CloseHandle(h);
        return w.WaitForSingleObject(h, 0) != w.WAIT_OBJECT_0;
    }

    fn stop(pid: i32) void {
        const h = w.OpenProcess(w.PROCESS_TERMINATE, 0, @bitCast(pid)) orelse return;
        defer _ = w.CloseHandle(h);
        _ = w.TerminateProcess(h, 1);
    }

    fn tempDir() ![:0]u8 {
        var base: [512]u16 = undefined;
        const n = w.GetTempPathW(base.len, &base);
        if (n == 0 or n >= base.len) return error.TempPath;
        const base8 = try std.unicode.wtf16LeToWtf8Alloc(alloc, base[0..n]);
        defer alloc.free(base8);
        var attempt: u32 = 0;
        while (attempt < 100) : (attempt += 1) {
            const path = try std.fmt.allocPrintSentinel(alloc, "{s}stride-term-test.{d}.{d}", .{ base8, w.GetCurrentProcessId(), monotonicNs() % 1_000_000_007 }, 0);
            const wpath = try w.wide(alloc, path);
            defer alloc.free(wpath);
            if (w.CreateDirectoryW(wpath, null) != 0) return path;
            alloc.free(path);
        }
        return error.TempDir;
    }

    fn exists(path: [:0]const u8) bool {
        const wpath = w.wide(alloc, path) catch return false;
        defer alloc.free(wpath);
        return w.GetFileAttributesW(wpath) != w.INVALID_FILE_ATTRIBUTES;
    }

    fn readFile(path: [:0]const u8) ![]u8 {
        const wpath = try w.wide(alloc, path);
        defer alloc.free(wpath);
        const h = w.CreateFileW(wpath, w.GENERIC_READ, w.FILE_SHARE_READ | w.FILE_SHARE_WRITE | w.FILE_SHARE_DELETE, null, w.OPEN_EXISTING, w.FILE_ATTRIBUTE_NORMAL, null);
        if (h == w.invalid_handle) return error.Open;
        defer _ = w.CloseHandle(h);
        return readAll(h);
    }

    fn removeFile(path: [:0]const u8) void {
        const wpath = w.wide(alloc, path) catch return;
        defer alloc.free(wpath);
        _ = w.DeleteFileW(wpath);
    }

    fn removeDir(path: [:0]const u8) void {
        const wpath = w.wide(alloc, path) catch return;
        defer alloc.free(wpath);
        _ = w.RemoveDirectoryW(wpath);
    }

    fn socket() Socket {
        _ = w.startWinsock();
        return w.socket(w.AF_INET, w.SOCK_STREAM, 0);
    }
    fn close(s: Socket) void {
        _ = w.closesocket(s);
    }
    fn connect(s: Socket, port: u16) bool {
        const addr = w.loopbackAddr(port);
        return w.connect(s, &addr, @sizeOf(w.SockAddrIn)) == 0;
    }
    fn bindListen(s: Socket, port: u16, wildcard: bool) bool {
        const addr = if (wildcard) w.anyAddr(port) else w.loopbackAddr(port);
        return w.bind(s, &addr, @sizeOf(w.SockAddrIn)) == 0 and w.listen(s, 1) == 0;
    }
    /// A port nothing listens on now: the system's pick for a socket bound to 0.
    fn freePort() !u16 {
        const s = socket();
        defer close(s);
        const addr = w.loopbackAddr(0);
        if (w.bind(s, &addr, @sizeOf(w.SockAddrIn)) != 0) return error.Bind;
        var got: w.SockAddrIn = undefined;
        var len: c_int = @sizeOf(w.SockAddrIn);
        if (w.getsockname(s, &got, &len) != 0) return error.Sockname;
        return std.mem.bigToNative(u16, got.port);
    }
    fn sendAll(s: Socket, bytes: []const u8) void {
        w.sendAll(s, bytes);
    }
    fn sendSome(s: Socket, bytes: []const u8) void {
        _ = w.send(s, bytes.ptr, @intCast(bytes.len), 0);
    }
    fn recvAll(s: Socket) ![]u8 {
        var list: std.ArrayList(u8) = .empty;
        errdefer list.deinit(alloc);
        var buf: [4096]u8 = undefined;
        while (true) {
            const n = w.recv(s, &buf, buf.len, 0);
            if (n <= 0) break;
            try list.appendSlice(alloc, buf[0..@intCast(n)]);
        }
        return list.toOwnedSlice(alloc);
    }
    /// Whether the helper has closed its end: a read that does not wait
    /// finds the end of the stream, or a reset, rather than nothing yet.
    fn closedByPeer(s: Socket) bool {
        var on: u32 = 1;
        _ = w.ioctlsocket(s, w.FIONBIO, &on);
        defer {
            var off: u32 = 0;
            _ = w.ioctlsocket(s, w.FIONBIO, &off);
        }
        var buf: [256]u8 = undefined;
        const n = w.recv(s, &buf, buf.len, 0);
        if (n == 0) return true;
        return n < 0 and w.WSAGetLastError() != w.WSAEWOULDBLOCK;
    }
    /// Windows reports a write to a closed connection as an error, never a signal.
    fn survivePeerClose() void {}
    /// Nothing: on Windows a connection in TIME_WAIT does not refuse a bind.
    fn asHelperBinds(_: Socket) void {}

    /// The environment block a process started with, as Windows keeps it
    /// in the process's own memory, where another process of the same user
    /// reads it, as `ps eww` does on macOS and Linux. The offsets are
    /// 64-bit Windows': the process parameters at 0x20 in the PEB, and in
    /// them the block at 0x80 and its size in bytes at 0x3f0.
    fn environmentOf(pid: i32) ![]u8 {
        comptime std.debug.assert(@sizeOf(usize) == 8);
        const h = w.OpenProcess(w.PROCESS_QUERY_INFORMATION | w.PROCESS_VM_READ, 0, @bitCast(pid)) orelse return error.OpenProcess;
        defer _ = w.CloseHandle(h);
        var info: w.ProcessBasicInformation = undefined;
        if (w.NtQueryInformationProcess(h, 0, &info, @sizeOf(w.ProcessBasicInformation), null) != 0) return error.Query;
        const params = try readWord(h, info.peb + 0x20);
        const block = try readWord(h, params + 0x80);
        const size = try readWord(h, params + 0x3f0);
        const bytes = try alloc.alloc(u8, size);
        errdefer alloc.free(bytes);
        if (w.ReadProcessMemory(h, block, bytes.ptr, size, null) == 0) return error.Read;
        return bytes;
    }

    /// A file's access list (DACL) in SDDL.
    fn accessOf(path: [:0]const u8) ![]u8 {
        const wpath = try w.wide(alloc, path);
        defer alloc.free(wpath);
        var sd: [4096]u8 align(8) = undefined;
        var needed: w.DWORD = 0;
        if (w.GetFileSecurityW(wpath, w.DACL_SECURITY_INFORMATION, &sd, sd.len, &needed) == 0) return error.Security;
        var text: ?[*:0]u16 = null;
        if (w.ConvertSecurityDescriptorToStringSecurityDescriptorW(&sd, 1, w.DACL_SECURITY_INFORMATION, &text, null) == 0) return error.Sddl;
        defer _ = w.LocalFree(text);
        return std.unicode.wtf16LeToWtf8Alloc(alloc, std.mem.span(text.?));
    }

    fn readWord(h: w.HANDLE, at: usize) !usize {
        var v: usize = 0;
        if (w.ReadProcessMemory(h, at, std.mem.asBytes(&v).ptr, @sizeOf(usize), null) == 0) return error.Read;
        return v;
    }
};

/// Runs the helper's launching process to completion, as the window's
/// command call does, and returns its exit code and both streams. The
/// launch runs under the process `opts.window` names.
fn launch(opts: Options, port: u16, dir: []const u8, program: []const []const u8) !Launch {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(alloc);
    var port_text: [8]u8 = undefined;
    try argv.appendSlice(alloc, &.{ build_options.helper, opts.protocol, opts.ports orelse (std.fmt.bufPrint(&port_text, "{d}", .{port}) catch unreachable), dir, opts.cols, opts.rows });
    try argv.appendSlice(alloc, program);

    var env: std.ArrayList([]const u8) = .empty;
    defer {
        for (env.items) |e| alloc.free(e);
        env.deinit(alloc);
    }
    if (opts.token) |t| try env.append(alloc, try std.fmt.allocPrint(alloc, "{s}={s}", .{ protocol.token_env, t }));
    if (opts.idle_ms) |ms| try env.append(alloc, try std.fmt.allocPrint(alloc, "{s}={s}", .{ protocol.idle_env, ms }));
    if (opts.port_env) |p| try env.append(alloc, try std.fmt.allocPrint(alloc, "{s}={s}", .{ protocol.port_env, p }));
    switch (opts.window) {
        .driver => return os.run(argv.items, env.items),
        .stand_in => return os.runAsWindow(argv.items, env.items),
        .quits => {
            var l = try os.runAsWindow(argv.items, env.items);
            os.endWindow(l.window.?);
            l.window = null;
            return l;
        },
    }
}

/// Tries at drawing a free port before a test gives up.
const port_draws = 20;

/// A launch on a port the system reported free, and that port. A port is
/// free only when it is drawn, so another program on the machine can bind
/// it before the helper does; the helper then exits with port_taken, and
/// another port is drawn.
const FreeLaunch = struct { launch: Launch, port: u16 };

fn launchFree(opts: Options, dir: []const u8, program: []const []const u8) !FreeLaunch {
    var draws: usize = 1;
    while (true) : (draws += 1) {
        const port = try os.freePort();
        const l = try launch(opts, port, dir, program);
        if (l.status != @backingInt(protocol.Exit.port_taken) or draws == port_draws) return .{ .launch = l, .port = port };
        if (l.window) |w| os.endWindow(w);
        l.deinit();
    }
}

/// A socket listening on a port the system reported free, on 127.0.0.1 or
/// 0.0.0.0, and that port; another port is drawn when another program binds
/// the first one in between.
const Squatter = struct { socket: os.Socket, port: u16 };

fn squat(wildcard: bool) !Squatter {
    for (0..port_draws) |_| {
        const port = try os.freePort();
        const s = os.socket();
        if (os.bindListen(s, port, wildcard)) return .{ .socket = s, .port = port };
        os.close(s);
    }
    return error.NoFreePort;
}

fn processAlive(pid: i32) bool {
    return os.processAlive(pid);
}

const Dir = struct {
    path: [:0]u8,

    fn make() !Dir {
        return .{ .path = try os.tempDir() };
    }

    fn file(self: Dir, buf: []u8, name: []const u8) [:0]const u8 {
        return std.fmt.bufPrintSentinel(buf, "{s}/{s}", .{ self.path, name }, 0) catch unreachable;
    }

    fn exists(self: Dir, name: []const u8) bool {
        var buf: [512]u8 = undefined;
        return os.exists(self.file(&buf, name));
    }

    fn read(self: Dir, name: []const u8) ![]u8 {
        var buf: [512]u8 = undefined;
        return os.readFile(self.file(&buf, name));
    }

    /// The permission column `ls -l` prints, which reads the same on
    /// macOS and Linux where `struct stat` does not.
    fn mode(self: Dir, buf: *[10]u8, name: []const u8) ![]const u8 {
        var path: [512]u8 = undefined;
        const l = try os.run(&.{ "/bin/ls", "-ld", self.file(&path, name) }, &.{});
        defer l.deinit();
        if (l.status != 0 or l.out.len < buf.len) return error.Ls;
        buf.* = l.out[0..10].*;
        return buf;
    }

    fn remove(self: Dir) void {
        var buf: [512]u8 = undefined;
        for ([_][]const u8{ protocol.session_file, "child.pid" }) |name| os.removeFile(self.file(&buf, name));
        os.removeDir(self.path);
        alloc.free(self.path);
    }
};

const Response = struct {
    status: u16,
    head: []const u8,
    body: []const u8,
    raw: []u8,

    fn deinit(self: Response) void {
        alloc.free(self.raw);
    }

    fn header(self: Response, name: []const u8) ?[]const u8 {
        var lines = std.mem.splitSequence(u8, self.head, "\r\n");
        _ = lines.next();
        while (lines.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            if (std.ascii.eqlIgnoreCase(line[0..colon], name)) return std.mem.trim(u8, line[colon + 1 ..], " ");
        }
        return null;
    }
};

const Request = struct {
    method: []const u8 = "GET",
    target: []const u8,
    token: ?[]const u8 = token,
    protocol: ?[]const u8 = version_text,
    body: []const u8 = "",
};

fn send(port: u16, req: Request) !Response {
    const s = os.socket();
    defer os.close(s);
    if (!os.connect(s, port)) return error.ConnectionRefused;
    var head: std.ArrayList(u8) = .empty;
    defer head.deinit(alloc);
    try head.print(alloc, "{s} {s} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nContent-Length: {d}\r\n", .{ req.method, req.target, port, req.body.len });
    if (req.token) |t| try head.print(alloc, "Authorization: Bearer {s}\r\n", .{t});
    if (req.protocol) |p| try head.print(alloc, "{s}: {s}\r\n", .{ protocol.version_header, p });
    try head.appendSlice(alloc, "\r\n");
    os.sendAll(s, head.items);
    os.sendAll(s, req.body);
    const raw = try os.recvAll(s);
    errdefer alloc.free(raw);
    const end = (std.mem.indexOf(u8, raw, "\r\n\r\n") orelse return error.NoHead) + 4;
    const status = try std.fmt.parseInt(u16, raw[9..12], 10);
    return .{ .status = status, .head = raw[0..end], .body = raw[end..], .raw = raw };
}

fn sendStatus(port: u16, req: Request) !u16 {
    const r = try send(port, req);
    defer r.deinit();
    return r.status;
}

const Helper = struct {
    pid: i32,
    port: u16,
    dir: Dir,
    /// The stand-in for its window, while one runs.
    window: ?i32 = null,

    fn start(opts: Options, program: []const []const u8) !Helper {
        return startIn(try Dir.make(), opts, program);
    }

    /// Takes ownership of `dir`: `stop` removes it.
    fn startIn(dir: Dir, opts: Options, program: []const []const u8) !Helper {
        errdefer dir.remove();
        const free = try launchFree(opts, dir.path, program);
        const l = free.launch;
        const port = free.port;
        defer l.deinit();
        errdefer if (l.window) |w| os.endWindow(w);
        if (l.status != 0) {
            std.debug.print("launch failed ({d}): {s}\n", .{ l.status, l.err });
            return error.LaunchFailed;
        }
        var it = std.mem.tokenizeAny(u8, l.out, " \n");
        try std.testing.expectEqualStrings(protocol.ready_word, it.next() orelse "");
        try std.testing.expectEqualStrings(version_text, it.next() orelse "");
        try std.testing.expectEqual(port, try std.fmt.parseInt(u16, it.next() orelse "", 10));
        const pid = try std.fmt.parseInt(i32, it.next() orelse "", 10);
        return .{ .pid = pid, .port = port, .dir = dir, .window = l.window };
    }

    fn alive(self: Helper) bool {
        return processAlive(self.pid);
    }

    /// Ends the stand-in for the helper's window, as a window that crashes.
    fn endWindow(self: *Helper) void {
        if (self.window) |w| os.endWindow(w);
        self.window = null;
    }

    fn stop(self: Helper) void {
        if (self.window) |w| os.endWindow(w);
        os.stop(self.pid);
        _ = waitUntil(3000, self, gone);
        self.dir.remove();
    }

    fn grid(self: Helper) !Response {
        return send(self.port, .{ .target = "/grid" });
    }

    /// Polls the grid until some row contains `text`, as a window polls.
    fn waitForTextWithin(self: Helper, text: []const u8, ms: u64) !Response {
        const deadline = os.monotonicNs() + ms * std.time.ns_per_ms;
        while (os.monotonicNs() < deadline) {
            const r = try self.grid();
            if (r.status == 200 and gridHas(r.body, text)) return r;
            r.deinit();
            os.sleepMs(50);
        }
        const r = try self.grid();
        defer r.deinit();
        std.debug.print("never saw '{s}' on the grid:\n", .{text});
        dumpGrid(r.body);
        return error.TextNeverAppeared;
    }

    fn waitForText(self: Helper, text: []const u8) !Response {
        return self.waitForTextWithin(text, 5000);
    }

    /// The generation of a screen that has stopped changing: the same over
    /// 300 ms. A Windows console host draws its first screen while its
    /// program starts; on macOS and Linux the first read is already still.
    fn settled(self: Helper) !u32 {
        var last: u32 = 0;
        var since = os.monotonicNs();
        const deadline = since + first_text_ms * std.time.ns_per_ms;
        while (os.monotonicNs() < deadline) : (os.sleepMs(50)) {
            const r = try self.grid();
            defer r.deinit();
            const gen = generation(r.body);
            if (gen != last) {
                last = gen;
                since = os.monotonicNs();
            } else if (os.monotonicNs() - since >= 300 * std.time.ns_per_ms) {
                return gen;
            }
        }
        return error.ScreenNeverSettled;
    }
};

fn gone(h: Helper) bool {
    return !h.alive();
}

fn waitUntil(ms: u64, ctx: anytype, comptime cond: fn (@TypeOf(ctx)) bool) bool {
    const deadline = os.monotonicNs() + ms * std.time.ns_per_ms;
    while (os.monotonicNs() < deadline) {
        if (cond(ctx)) return true;
        os.sleepMs(20);
    }
    return cond(ctx);
}

fn cols(g: []const u8) usize {
    return std.mem.readInt(u16, g[0..2], .little);
}

fn rows(g: []const u8) usize {
    return std.mem.readInt(u16, g[2..4], .little);
}

fn generation(g: []const u8) u32 {
    return std.mem.readInt(u32, g[12..16], .little);
}

/// Row `y` as protocol.rowText reads it, with an empty cell read as a
/// space: a Windows console host moves the cursor over a run of spaces
/// rather than writing them, which leaves those cells empty, and a window
/// draws an empty cell as it draws a space.
fn rowSpaced(buf: []u8, g: []const u8, y: usize) []const u8 {
    const text = protocol.rowText(buf, g, y);
    for (0..text.len) |x| {
        if (protocol.Cell.at(g, x, y).cp == 0) buf[x] = ' ';
    }
    return text;
}

fn findText(g: []const u8, text: []const u8) ?struct { x: usize, y: usize } {
    if (g.len < protocol.header_len) return null;
    var buf: [1000]u8 = undefined;
    for (0..rows(g)) |y| {
        if (std.mem.indexOf(u8, rowSpaced(&buf, g, y), text)) |x| return .{ .x = x, .y = y };
    }
    return null;
}

fn gridHas(g: []const u8, text: []const u8) bool {
    return findText(g, text) != null;
}

fn dumpGrid(g: []const u8) void {
    if (g.len < protocol.header_len) return;
    var buf: [1000]u8 = undefined;
    for (0..rows(g)) |y| std.debug.print("|{s}|\n", .{protocol.rowText(&buf, g, y)});
}

test "a request without the token, or with a wrong one, is refused" {
    const h = try Helper.start(.{}, &programs.sleeper);
    defer h.stop();

    for ([_]?[]const u8{ null, other_token, token[0..31], "" }) |t| {
        const r = try send(h.port, .{ .target = "/grid", .token = t });
        defer r.deinit();
        try std.testing.expectEqual(@as(u16, 401), r.status);
        try std.testing.expectEqualStrings(version_text, r.header(protocol.version_header).?);
    }
    try std.testing.expectEqual(@as(u16, 401), try sendStatus(h.port, .{ .method = "POST", .target = "/input", .token = other_token, .body = "pwned" }));
    try std.testing.expectEqual(@as(u16, 401), try sendStatus(h.port, .{ .method = "POST", .target = "/resize?cols=10&rows=3", .token = null }));

    // The terminal echoes what reaches it, so accepted input shows on the
    // grid and the refused input would have too.
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/input", .body = "typed" }));
    const g = try h.waitForTextWithin("typed", first_text_ms);
    defer g.deinit();
    try std.testing.expect(!gridHas(g.body, "pwned"));
    try std.testing.expectEqual(@as(usize, 40), cols(g.body));
    try std.testing.expectEqual(@as(usize, 8), rows(g.body));
    try std.testing.expectEqual(@as(usize, protocol.header_len + 40 * 8 * protocol.cell_len), g.body.len);
    try std.testing.expectEqualStrings(version_text, g.header(protocol.version_header).?);
}

test "the challenge is answered only with the token" {
    const h = try Helper.start(.{}, &programs.sleeper);
    defer h.stop();
    const nonce = "00112233445566778899aabbccddeeff";

    // Asked without the token: the answer proves the helper holds it, and
    // the asker has revealed nothing.
    const r = try send(h.port, .{ .target = "/challenge?nonce=" ++ nonce, .token = null });
    defer r.deinit();
    try std.testing.expectEqual(@as(u16, 200), r.status);
    try std.testing.expectEqualStrings(&protocol.challengeAnswer(token, nonce), r.body);
    try std.testing.expect(!std.mem.eql(u8, &protocol.challengeAnswer(other_token, nonce), r.body));

    const again = try send(h.port, .{ .target = "/challenge?nonce=ffeeddccbbaa99887766554433221100", .token = null });
    defer again.deinit();
    try std.testing.expectEqual(@as(u16, 200), again.status);
    try std.testing.expect(!std.mem.eql(u8, r.body, again.body));

    for ([_][]const u8{ "/challenge", "/challenge?nonce=0011", "/challenge?nonce=" ++ token[0..31] ++ "G" }) |target| {
        try std.testing.expectEqual(@as(u16, 400), try sendStatus(h.port, .{ .target = target, .token = null }));
    }
}

fn childGone(pid: i32) bool {
    return !processAlive(pid);
}

fn refuses(port: u16) bool {
    const r = send(port, .{ .target = "/grid" }) catch return true;
    r.deinit();
    return false;
}

test "once its window has quit, the helper exits when authenticated requests stop, and not before" {
    const dir = try Dir.make();
    var buf: [512]u8 = undefined;
    const program = try programs.pidThenSleep(dir.file(&buf, "child.pid"));
    defer programs.freePidThenSleep(program);
    const h = try Helper.startIn(dir, .{ .idle_ms = "800", .window = .quits }, program);
    defer h.stop();

    // Polled while the program starts, so the helper does not go idle first.
    const pid_text = blk: {
        const deadline = os.monotonicNs() + first_text_ms * std.time.ns_per_ms;
        while (os.monotonicNs() < deadline) : (os.sleepMs(20)) {
            _ = sendStatus(h.port, .{ .target = "/grid" }) catch {};
            const t = h.dir.read("child.pid") catch continue;
            if (std.mem.indexOfScalar(u8, t, '\n') != null) break :blk t;
            alloc.free(t);
        }
        return error.ChildNeverStarted;
    };
    defer alloc.free(pid_text);
    const child = try std.fmt.parseInt(i32, std.mem.trim(u8, pid_text, " \r\n"), 10);

    // Polled for twice the idle time, it stays.
    for (0..8) |_| {
        try std.testing.expectEqual(@as(u16, 200), try sendStatus(h.port, .{ .target = "/grid" }));
        os.sleepMs(200);
    }
    try std.testing.expect(h.alive());

    // A challenge needs no token, so it keeps nobody alive.
    const deadline = os.monotonicNs() + 3 * std.time.ns_per_s;
    while (h.alive() and os.monotonicNs() < deadline) {
        _ = sendStatus(h.port, .{ .target = "/challenge?nonce=00112233445566778899aabbccddeeff", .token = null }) catch {};
        os.sleepMs(100);
    }
    try std.testing.expect(!h.alive());
    try std.testing.expect(!h.dir.exists(protocol.session_file));
    try std.testing.expect(refuses(h.port));
    try std.testing.expect(waitUntil(3000, child, childGone));
}

// A window's requests ride its frames, which stop while the system naps
// it, minimizes it or sleeps; the window lives on, and so does its helper.
test "a helper outlasts any pause in its window's requests while the window lives" {
    var h = try Helper.start(.{ .idle_ms = "300", .window = .stand_in }, &programs.sleeper);
    defer h.stop();
    _ = try sendStatus(h.port, .{ .target = "/grid" });
    // Five times the idle time without a request.
    os.sleepMs(1500);
    try std.testing.expect(h.alive());
    try std.testing.expect(h.dir.exists(protocol.session_file));
    try std.testing.expectEqual(@as(u16, 200), try sendStatus(h.port, .{ .target = "/grid" }));
}

test "a helper ends soon after its window quits or crashes, and leaves nothing running" {
    const dir = try Dir.make();
    var buf: [512]u8 = undefined;
    const program = try programs.pidThenSleep(dir.file(&buf, "child.pid"));
    defer programs.freePidThenSleep(program);
    var h = try Helper.startIn(dir, .{ .idle_ms = "300", .window = .stand_in }, program);
    defer h.stop();
    const child = try awaitPid(h, "child.pid");
    os.sleepMs(600);
    try std.testing.expect(h.alive());

    // Ended at once, as a window that crashes ends: the helper exits within
    // its idle time and its program's hang-up.
    h.endWindow();
    try std.testing.expect(waitUntil(3000, h, gone));
    try std.testing.expect(!h.dir.exists(protocol.session_file));
    try std.testing.expect(refuses(h.port));
    try std.testing.expect(waitUntil(3000, child, childGone));
}

test "a second client reuses the running helper through the session file" {
    const h = try Helper.start(.{}, &programs.sleeper);
    defer h.stop();

    // Only its owner may read it: mode 0600 on macOS and Linux, and on
    // Windows an access list of one entry, the owner's, taking nothing
    // from its folder's.
    if (windows) {
        var path: [512]u8 = undefined;
        const access = try Win.accessOf(h.dir.file(&path, protocol.session_file));
        defer alloc.free(access);
        try std.testing.expectEqualStrings(Win.w.session_access, access);
    } else {
        var mode: [10]u8 = undefined;
        try std.testing.expectEqualStrings("-rw-------", try h.dir.mode(&mode, protocol.session_file));
    }
    const text = try h.dir.read(protocol.session_file);
    defer alloc.free(text);
    const s = protocol.parseSession(text) orelse return error.Unparsed;
    try std.testing.expectEqual(protocol.version, s.protocol);
    try std.testing.expectEqual(h.port, s.port);
    try std.testing.expectEqual(h.pid, s.pid);

    // The second client knows only the file: it checks the process on the
    // port holds the token, then reads the same screen the first one does.
    const nonce = "a0a1a2a3a4a5a6a7a8a9aaabacadaeaf";
    const c = try send(s.port, .{ .target = "/challenge?nonce=" ++ nonce, .token = null });
    defer c.deinit();
    try std.testing.expectEqualStrings(&protocol.challengeAnswer(&s.token, nonce), c.body);
    _ = try h.settled();
    const first = try h.grid();
    defer first.deinit();
    const second = try send(s.port, .{ .target = "/grid", .token = &s.token });
    defer second.deinit();
    try std.testing.expectEqual(@as(u16, 200), second.status);
    try std.testing.expectEqualSlices(u8, first.body, second.body);
    var target: [32]u8 = undefined;
    const unchanged = try std.fmt.bufPrint(&target, "/grid?gen={d}", .{generation(second.body)});
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(s.port, .{ .target = unchanged, .token = &s.token }));

    // A second launch while it runs finds the port taken and leaves the
    // running helper and its file alone.
    const l = try launch(.{ .token = other_token }, h.port, h.dir.path, &programs.sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.port_taken), l.status);
    const after = try h.dir.read(protocol.session_file);
    defer alloc.free(after);
    try std.testing.expectEqualStrings(text, after);
    try std.testing.expect(h.alive());
}

test "a port another program holds is reported in words" {
    const dir = try Dir.make();
    defer dir.remove();
    const squatter = try squat(false);
    defer os.close(squatter.socket);
    const port = squatter.port;

    const l = try launch(.{}, port, dir.path, &programs.sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.port_taken), l.status);
    var want: [64]u8 = undefined;
    const words = try std.fmt.bufPrint(&want, "127.0.0.1:{d} is already in use", .{port});
    try std.testing.expect(std.mem.indexOf(u8, l.err, words) != null);
    try std.testing.expectEqual(@as(usize, 0), l.out.len);
    try std.testing.expect(!dir.exists(protocol.session_file));
}

test "a window and a helper from different releases refuse each other" {
    const dir = try Dir.make();
    defer dir.remove();
    const l = try launch(.{ .protocol = "999" }, try os.freePort(), dir.path, &programs.sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.protocol_mismatch), l.status);
    try std.testing.expect(std.mem.indexOf(u8, l.err, "protocol 999") != null);
    try std.testing.expect(std.mem.indexOf(u8, l.err, "protocol " ++ version_text) != null);
    try std.testing.expect(!dir.exists(protocol.session_file));

    const h = try Helper.start(.{}, &programs.sleeper);
    defer h.stop();
    for ([_]?[]const u8{ "999", null }) |p| {
        for ([_][]const u8{ "/grid", "/challenge?nonce=00112233445566778899aabbccddeeff" }) |target| {
            const r = try send(h.port, .{ .target = target, .protocol = p });
            defer r.deinit();
            try std.testing.expectEqual(@as(u16, 409), r.status);
            try std.testing.expect(std.mem.indexOf(u8, r.body, "protocol " ++ version_text) != null);
            try std.testing.expectEqualStrings(version_text, r.header(protocol.version_header).?);
        }
    }
}

test "a launch without a 128-bit token refuses to start" {
    const dir = try Dir.make();
    defer dir.remove();
    for ([_]?[]const u8{ null, "abc", "0123456789ABCDEF0123456789ABCDEF" }) |t| {
        const l = try launch(.{ .token = t }, try os.freePort(), dir.path, &programs.sleeper);
        defer l.deinit();
        try std.testing.expectEqual(@backingInt(protocol.Exit.bad_token), l.status);
        try std.testing.expect(std.mem.indexOf(u8, l.err, protocol.token_env) != null);
    }
    try std.testing.expect(!dir.exists(protocol.session_file));
}

test "a program's output reaches the grid and typed input reaches the program" {
    const h = try Helper.start(.{}, &programs.talk);
    defer h.stop();

    const g = try h.waitForTextWithin("hello red", first_text_ms);
    defer g.deinit();
    const at = findText(g.body, "hello red").?;
    try std.testing.expectEqual([4]u8{ @backingInt(protocol.Colour.default_fg), 0, 0, 0 }, protocol.Cell.at(g.body, at.x, at.y).fg);
    try std.testing.expectEqual([4]u8{ @backingInt(protocol.Colour.palette), 1, 0, 0 }, protocol.Cell.at(g.body, at.x + 6, at.y).fg);

    var target: [32]u8 = undefined;
    const unchanged = try std.fmt.bufPrint(&target, "/grid?gen={d}", .{try h.settled()});
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .target = unchanged }));

    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/input", .body = "abc\r" }));
    const got = try h.waitForText("got:abc");
    got.deinit();

    // The program sees the new size as the system reports it.
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/resize?cols=50&rows=12" }));
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/input", .body = "\r" }));
    const sized = try h.waitForText("12 50");
    defer sized.deinit();
    try std.testing.expectEqual(@as(usize, 50), cols(sized.body));
    try std.testing.expectEqual(@as(usize, 12), rows(sized.body));
    try std.testing.expectEqual(@as(u16, 400), try sendStatus(h.port, .{ .method = "POST", .target = "/resize?cols=0&rows=12" }));
}

test "the terminal answers a program's queries on its input" {
    const h = try Helper.start(.{}, &programs.query);
    defer h.stop();
    const g = try h.waitForTextWithin("reply:E[1;1R", first_text_ms);
    g.deinit();
}

test "a program that cannot start says so on the grid" {
    const h = try Helper.start(.{ .cols = "100" }, &.{programs.missing});
    defer h.stop();
    const g = try h.waitForText("cannot run " ++ programs.missing);
    g.deinit();
    const deadline = os.monotonicNs() + 3 * std.time.ns_per_s;
    while (os.monotonicNs() < deadline) : (os.sleepMs(20)) {
        const r = try h.grid();
        defer r.deinit();
        if (r.body[8] == @backingInt(protocol.Child.exited)) {
            try std.testing.expectEqual(@as(i32, 127), std.mem.readInt(i32, r.body[16..20], .little));
            return;
        }
    }
    return error.ChildNeverEnded;
}

test "the program on the terminal sees a terminal's environment and never the token" {
    const h = try Helper.start(.{ .idle_ms = "4000", .cols = "100" }, &programs.env);
    defer h.stop();
    const g = try h.waitForTextWithin("env:[xterm-256color][truecolor][][]", first_text_ms);
    g.deinit();
}

fn connectIdle(port: u16) !os.Socket {
    const s = os.socket();
    if (!os.connect(s, port)) return error.ConnectionRefused;
    return s;
}

fn markClosed(socks: []const os.Socket, closed: []bool) void {
    for (socks, closed) |s, *c| {
        if (!c.*) c.* = os.closedByPeer(s);
    }
}

fn closedCount(closed: []const bool) usize {
    var n: usize = 0;
    for (closed) |c| n += @intFromBool(c);
    return n;
}

test "connections that send nothing or trickle bytes without the token hold up neither the window nor the heartbeat" {
    os.survivePeerClose();
    const h = try Helper.start(.{ .idle_ms = "1500" }, &programs.sleeper);
    defer h.stop();

    var idle: [40]os.Socket = undefined;
    for (&idle) |*s| s.* = try connectIdle(h.port);
    defer for (idle) |s| os.close(s);
    // Past the cap on connections without the token, the oldest are dropped
    // to admit new ones; the cap is 32, so the first 8 of these 40 go, as
    // soon as the helper has accepted all 40.
    var closed: [40]bool = @splat(false);
    const settle = os.monotonicNs() + 1000 * std.time.ns_per_ms;
    while (closedCount(&closed) < 8 and os.monotonicNs() < settle) : (os.sleepMs(20)) markClosed(&idle, &closed);
    markClosed(&idle, &closed);
    for (closed, 0..) |c, i| try std.testing.expectEqual(i < 8, c);
    var trickle: [4]os.Socket = undefined;
    for (&trickle) |*s| s.* = try connectIdle(h.port);
    defer for (trickle) |s| os.close(s);

    // Polled for twice the idle time while the others hold their
    // connections open and the tricklers send a byte every round.
    const start = os.monotonicNs();
    while (os.monotonicNs() - start < 3 * std.time.ns_per_s) {
        for (trickle) |s| os.sendSome(s, "G");
        const before = os.monotonicNs();
        try std.testing.expectEqual(@as(u16, 200), try sendStatus(h.port, .{ .target = "/grid" }));
        try std.testing.expect(os.monotonicNs() - before < 500 * std.time.ns_per_ms);
        os.sleepMs(150);
    }
    try std.testing.expect(h.alive());
    // One deadline covers a whole request, so a trickle does not extend it.
    for (trickle) |s| try std.testing.expect(os.closedByPeer(s));
}

test "the token does not stay in the helper's environment where another process reads it" {
    const h = try Helper.start(.{}, &programs.sleeper);
    defer h.stop();
    if (windows) {
        const block = try Win.environmentOf(h.pid);
        defer alloc.free(block);
        // UTF-16: each ASCII character is followed by a zero byte. Path is
        // in every Windows environment, in any case, so finding it shows the
        // block was read.
        var wide_token: [token.len * 2]u8 = undefined;
        for (token, 0..) |ch, i| wide_token[i * 2 ..][0..2].* = .{ ch, 0 };
        const lower = try std.ascii.allocLowerString(alloc, block);
        defer alloc.free(lower);
        try std.testing.expect(std.mem.indexOf(u8, lower, "p\x00a\x00t\x00h\x00=\x00") != null);
        try std.testing.expect(std.mem.indexOf(u8, block, &wide_token) == null);
        return;
    }
    var pid_text: [16]u8 = undefined;
    const pid = try std.fmt.bufPrint(&pid_text, "{d}", .{h.pid});
    const l = try os.run(&.{ "/bin/ps", "eww", "-p", pid }, &.{});
    defer l.deinit();
    try std.testing.expectEqual(@as(u8, 0), l.status);
    try std.testing.expect(std.mem.indexOf(u8, l.out, pid) != null);
    try std.testing.expect(std.mem.indexOf(u8, l.out, token) == null);
}

test "a helper leaves the session file of another helper in the same directory" {
    const a = try Helper.start(.{ .idle_ms = "800", .window = .quits }, &programs.sleeper);
    defer a.stop();
    const b = try launchFree(.{ .token = other_token }, a.dir.path, &programs.sleeper);
    const lb = b.launch;
    const port_b = b.port;
    defer lb.deinit();
    try std.testing.expectEqual(@as(u8, 0), lb.status);
    var it = std.mem.tokenizeAny(u8, lb.out, " \n");
    for (0..3) |_| _ = it.next();
    const pid_b = try std.fmt.parseInt(i32, it.next() orelse "", 10);
    defer os.stop(pid_b);

    // B is kept alive while A goes idle and exits.
    const start = os.monotonicNs();
    while (a.alive() and os.monotonicNs() - start < 3 * std.time.ns_per_s) {
        try std.testing.expectEqual(@as(u16, 200), try sendStatus(port_b, .{ .target = "/grid", .token = other_token }));
        os.sleepMs(100);
    }
    try std.testing.expect(!a.alive());
    const text = try a.dir.read(protocol.session_file);
    defer alloc.free(text);
    const s = protocol.parseSession(text) orelse return error.Unparsed;
    try std.testing.expectEqual(pid_b, s.pid);
}

test "a listener on 0.0.0.0 holding the port is reported as the port taken" {
    const dir = try Dir.make();
    defer dir.remove();
    const squatter = try squat(true);
    defer os.close(squatter.socket);
    const port = squatter.port;

    const l = try launch(.{}, port, dir.path, &programs.sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.port_taken), l.status);
    try std.testing.expect(!dir.exists(protocol.session_file));
}

/// The pid a program on the terminal wrote to `name` in the helper's
/// directory, polling the helper meanwhile so it does not go idle.
fn sessionGone(d: Dir) bool {
    return !d.exists(protocol.session_file);
}

/// Whether a socket can listen on 127.0.0.1 at the port now, bound as the
/// helper binds it.
fn portFree(port: u16) bool {
    const s = os.socket();
    defer os.close(s);
    os.asHelperBinds(s);
    return os.bindListen(s, port, false);
}

fn awaitPid(h: Helper, name: []const u8) !i32 {
    const deadline = os.monotonicNs() + first_text_ms * std.time.ns_per_ms;
    while (os.monotonicNs() < deadline) : (os.sleepMs(20)) {
        _ = sendStatus(h.port, .{ .target = "/grid" }) catch {};
        const t = h.dir.read(name) catch continue;
        defer alloc.free(t);
        if (std.mem.indexOfScalar(u8, t, '\n') == null) continue;
        return std.fmt.parseInt(i32, std.mem.trim(u8, t, " \r\n"), 10);
    }
    return error.ChildNeverStarted;
}

// An agent starts processes of its own (node, its tools); some hold no
// console or ignore the hang-up. A helper that goes idle once its window
// has quit hangs its program up and, two seconds later, ends every process
// it started.
test "a helper that goes idle ends every process the program started" {
    const dir = try Dir.make();
    var buf: [512]u8 = undefined;
    const program = try programs.tree(dir.file(&buf, "child.pid"));
    defer programs.freeTree(program);
    const h = try Helper.startIn(dir, .{ .idle_ms = "800", .window = .quits }, program);
    defer h.stop();
    const grandchild = try awaitPid(h, "child.pid");
    try std.testing.expect(processAlive(grandchild));
    // The port is free as soon as the session file is gone, while the
    // helper still waits out the hang-up, so a new helper can take it.
    try std.testing.expect(waitUntil(5000, h.dir, sessionGone));
    try std.testing.expect(waitUntil(500, h.port, portFree));
    try std.testing.expect(waitUntil(5000, h, gone));
    try std.testing.expect(waitUntil(3000, grandchild, childGone));
}

test "a Kitty graphics image is consumed and leaves the text around it as it was" {
    const h = try Helper.start(.{}, &programs.kitty);
    defer h.stop();
    const g = try h.waitForTextWithin("img:[]", first_text_ms);
    defer g.deinit();
    try std.testing.expect(!gridHas(g.body, "Ga="));
    try std.testing.expect(!gridHas(g.body, "AAAA"));
    try std.testing.expectEqual(@as(u16, 200), try sendStatus(h.port, .{ .target = "/grid" }));
    try std.testing.expect(h.alive());
}

fn u32At(g: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, g[at..][0..4], .little);
}

test "the rows scrolled off the screen are read back from the scrollback, and the live screen stays" {
    const h = try Helper.start(.{}, &programs.lines);
    defer h.stop();
    const live = try h.waitForTextWithin("line 30", first_text_ms);
    defer live.deinit();
    const total = u32At(live.body, 20);
    try std.testing.expect(total >= 31);
    try std.testing.expectEqual(total - @as(u32, @intCast(rows(live.body))), u32At(live.body, 24));
    try std.testing.expect(!gridHas(live.body, "line 1 "));

    const back = try send(h.port, .{ .target = "/grid?gen=0&top=0" });
    defer back.deinit();
    try std.testing.expectEqual(@as(u16, 200), back.status);
    try std.testing.expectEqual(@as(u32, 0), u32At(back.body, 24));
    try std.testing.expectEqual(total, u32At(back.body, 20));
    try std.testing.expect(gridHas(back.body, "line 1 "));
    try std.testing.expect(!gridHas(back.body, "line 30"));
    try std.testing.expectEqual(@as(u8, 0), back.body[10]);

    // the read further back left the live screen where it was
    const again = try h.grid();
    defer again.deinit();
    try std.testing.expect(gridHas(again.body, "line 30"));
    try std.testing.expectEqual(u32At(live.body, 24), u32At(again.body, 24));

    try std.testing.expectEqual(@as(u16, 400), try sendStatus(h.port, .{ .target = "/grid?gen=0&top=x" }));
}

/// The port a ready line names.
fn readyPort(out: []const u8) !u16 {
    var it = std.mem.tokenizeAny(u8, out, " \n");
    _ = it.next();
    _ = it.next();
    return std.fmt.parseInt(u16, it.next() orelse "", 10);
}

test "a launch over a range of ports listens on the first one free, and its session file names it" {
    const dir = try Dir.make();
    const squatter = try squat(false);
    defer os.close(squatter.socket);
    const first = squatter.port;
    if (first > std.math.maxInt(u16) - 4) {
        dir.remove();
        return error.SkipZigTest;
    }
    var range: [16]u8 = undefined;
    const l = try launch(.{ .ports = try std.fmt.bufPrint(&range, "{d}-{d}", .{ first, first + 3 }) }, 0, dir.path, &programs.sleeper);
    defer l.deinit();
    if (l.status != 0) {
        dir.remove();
        std.debug.print("launch failed ({d}): {s}\n", .{ l.status, l.err });
        return error.LaunchFailed;
    }
    const port = try readyPort(l.out);
    var it = std.mem.tokenizeAny(u8, l.out, " \n");
    _ = it.next();
    _ = it.next();
    _ = it.next();
    const h: Helper = .{ .pid = try std.fmt.parseInt(i32, it.next() orelse "", 10), .port = port, .dir = dir };
    defer h.stop();

    try std.testing.expect(port > first and port <= first + 3);
    const text = try h.dir.read(protocol.session_file);
    defer alloc.free(text);
    const s = protocol.parseSession(text) orelse return error.Unparsed;
    try std.testing.expectEqual(port, s.port);
    const g = try h.grid();
    defer g.deinit();
    try std.testing.expectEqual(@as(u16, 200), g.status);
}

test "a range whose every port is held is reported in words" {
    const dir = try Dir.make();
    defer dir.remove();
    const squatter = try squat(false);
    defer os.close(squatter.socket);
    const first = squatter.port;
    if (first == std.math.maxInt(u16)) return error.SkipZigTest;
    const second = os.socket();
    defer os.close(second);
    if (!os.bindListen(second, first + 1, false)) return error.SkipZigTest;

    var range: [16]u8 = undefined;
    const l = try launch(.{ .ports = try std.fmt.bufPrint(&range, "{d}-{d}", .{ first, first + 1 }) }, 0, dir.path, &programs.sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.port_taken), l.status);
    var want: [64]u8 = undefined;
    try std.testing.expect(std.mem.indexOf(u8, l.err, try std.fmt.bufPrint(&want, "every port from 127.0.0.1:{d} to {d}", .{ first, first + 1 })) != null);
    try std.testing.expect(!dir.exists(protocol.session_file));
}

test "the port seam picks one of the ports passed, and refuses any other" {
    const dir = try Dir.make();
    defer dir.remove();
    const port = try os.freePort();
    if (port > std.math.maxInt(u16) - 10) return error.SkipZigTest;
    var range: [16]u8 = undefined;
    var pick: [8]u8 = undefined;
    const ports = try std.fmt.bufPrint(&range, "{d}-{d}", .{ port - 2, port });
    const outside = try launch(.{ .ports = ports, .port_env = try std.fmt.bufPrint(&pick, "{d}", .{port + 5}) }, 0, dir.path, &programs.sleeper);
    defer outside.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.usage), outside.status);
    try std.testing.expect(std.mem.indexOf(u8, outside.err, protocol.port_env) != null);
    try std.testing.expect(!dir.exists(protocol.session_file));

    const bad = try launch(.{ .ports = "47836-47821" }, 0, dir.path, &programs.sleeper);
    defer bad.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.usage), bad.status);
}
