//! Drives the built stride-term as a window would: launches it with a
//! token in its environment, talks to it over loopback, and reads what it
//! leaves on disk. Each test starts its own helper on its own port and
//! session directory, and stops it when the test ends.
const std = @import("std");
const sys = @import("sys");
const protocol = @import("protocol");
const build_options = @import("build_options");
const builtin = @import("builtin");

const alloc = std.testing.allocator;
const token = "0123456789abcdef0123456789abcdef";
const other_token = "fedcba9876543210fedcba9876543210";
const version_text = std.fmt.comptimePrint("{d}", .{protocol.version});
const sleeper = [_][]const u8{ "/bin/sh", "-c", "sleep 30" };

const Launch = struct {
    status: u8,
    out: []u8,
    err: []u8,

    fn deinit(self: Launch) void {
        alloc.free(self.out);
        alloc.free(self.err);
    }
};

const Options = struct {
    protocol: []const u8 = version_text,
    token: ?[]const u8 = token,
    idle_ms: ?[]const u8 = null,
    cols: []const u8 = "40",
    rows: []const u8 = "8",
};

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

/// Runs the helper's launching process to completion, as the window's
/// command call does, and returns its exit code and both streams.
fn launch(opts: Options, port: u16, dir: []const u8, program: []const []const u8) !Launch {
    var owned: std.ArrayList([:0]u8) = .empty;
    defer {
        for (owned.items) |s| alloc.free(s);
        owned.deinit(alloc);
    }
    var argv: std.ArrayList(?[*:0]const u8) = .empty;
    defer argv.deinit(alloc);
    var port_text: [8]u8 = undefined;
    const fixed = [_][]const u8{ build_options.helper, opts.protocol, std.fmt.bufPrint(&port_text, "{d}", .{port}) catch unreachable, dir, opts.cols, opts.rows };
    for (fixed) |arg| {
        const z = try alloc.dupeSentinel(u8, arg, 0);
        try owned.append(alloc, z);
        try argv.append(alloc, z.ptr);
    }
    for (program) |arg| {
        const z = try alloc.dupeSentinel(u8, arg, 0);
        try owned.append(alloc, z);
        try argv.append(alloc, z.ptr);
    }
    try argv.append(alloc, null);

    var envp: std.ArrayList(?[*:0]const u8) = .empty;
    defer envp.deinit(alloc);
    try envp.append(alloc, "PATH=/usr/bin:/bin");
    if (opts.token) |t| {
        const z = try std.fmt.allocPrintSentinel(alloc, "{s}={s}", .{ protocol.token_env, t }, 0);
        try owned.append(alloc, z);
        try envp.append(alloc, z.ptr);
    }
    if (opts.idle_ms) |ms| {
        const z = try std.fmt.allocPrintSentinel(alloc, "{s}={s}", .{ protocol.idle_env, ms }, 0);
        try owned.append(alloc, z);
        try envp.append(alloc, z.ptr);
    }
    try envp.append(alloc, null);
    return run(argv.items, envp.items);
}

fn run(argv: []const ?[*:0]const u8, envp: []const ?[*:0]const u8) !Launch {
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
        _ = sys.execve(argv[0].?, @ptrCast(argv.ptr), @ptrCast(envp.ptr));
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

/// A process that has ended but is not yet reaped still answers signal 0;
/// on Linux its state in /proc is Z, and it counts as gone.
fn processAlive(pid: sys.pid_t) bool {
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

/// A port nothing listens on now: the kernel's pick for a socket bound to 0.
fn freePort() !u16 {
    const fd = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    defer _ = sys.close(fd);
    const addr = sys.loopbackAddr(0);
    if (sys.bind(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0) return error.Bind;
    var got: sys.SockAddrIn = undefined;
    var len: u32 = @sizeOf(sys.SockAddrIn);
    if (sys.getsockname(fd, &got, &len) != 0) return error.Sockname;
    return std.mem.bigToNative(u16, got.port);
}

const Dir = struct {
    path: [:0]u8,

    fn make() !Dir {
        const base = if (sys.getenv("TMPDIR")) |t| std.mem.span(t) else "/tmp";
        const template = try std.fmt.allocPrintSentinel(alloc, "{s}/stride-term-test.XXXXXX", .{std.mem.trimEnd(u8, base, "/")}, 0);
        if (sys.mkdtemp(template.ptr) == null) return error.Mkdtemp;
        return .{ .path = template };
    }

    fn file(self: Dir, buf: []u8, name: []const u8) [:0]const u8 {
        return std.fmt.bufPrintSentinel(buf, "{s}/{s}", .{ self.path, name }, 0) catch unreachable;
    }

    fn exists(self: Dir, name: []const u8) bool {
        var buf: [512]u8 = undefined;
        return sys.access(self.file(&buf, name), 0) == 0;
    }

    fn read(self: Dir, name: []const u8) ![]u8 {
        var buf: [512]u8 = undefined;
        const fd = sys.open(self.file(&buf, name), sys.O_RDONLY);
        if (fd < 0) return error.Open;
        defer _ = sys.close(fd);
        return readAll(fd);
    }

    /// The permission column `ls -l` prints, which reads the same on
    /// macOS and Linux where `struct stat` does not.
    fn mode(self: Dir, buf: *[10]u8, name: []const u8) ![]const u8 {
        var path: [512]u8 = undefined;
        const argv = [_]?[*:0]const u8{ "/bin/ls", "-ld", self.file(&path, name), null };
        const envp = [_]?[*:0]const u8{null};
        const l = try run(&argv, &envp);
        defer l.deinit();
        if (l.status != 0 or l.out.len < buf.len) return error.Ls;
        buf.* = l.out[0..10].*;
        return buf;
    }

    fn remove(self: Dir) void {
        var buf: [512]u8 = undefined;
        for ([_][]const u8{ protocol.session_file, "child.pid" }) |name| _ = sys.unlink(self.file(&buf, name));
        _ = sys.rmdir(self.path);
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
    const fd = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    defer _ = sys.close(fd);
    const addr = sys.loopbackAddr(port);
    if (sys.connect(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0) return error.ConnectionRefused;
    var head: std.ArrayList(u8) = .empty;
    defer head.deinit(alloc);
    try head.print(alloc, "{s} {s} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nContent-Length: {d}\r\n", .{ req.method, req.target, port, req.body.len });
    if (req.token) |t| try head.print(alloc, "Authorization: Bearer {s}\r\n", .{t});
    if (req.protocol) |p| try head.print(alloc, "{s}: {s}\r\n", .{ protocol.version_header, p });
    try head.appendSlice(alloc, "\r\n");
    sys.writeAll(fd, head.items);
    sys.writeAll(fd, req.body);
    const raw = try readAll(fd);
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
    pid: sys.pid_t,
    port: u16,
    dir: Dir,

    fn start(opts: Options, program: []const []const u8) !Helper {
        return startIn(try Dir.make(), opts, program);
    }

    /// Takes ownership of `dir`: `stop` removes it.
    fn startIn(dir: Dir, opts: Options, program: []const []const u8) !Helper {
        errdefer dir.remove();
        const port = try freePort();
        const l = try launch(opts, port, dir.path, program);
        defer l.deinit();
        if (l.status != 0) {
            std.debug.print("launch failed ({d}): {s}\n", .{ l.status, l.err });
            return error.LaunchFailed;
        }
        var it = std.mem.tokenizeAny(u8, l.out, " \n");
        try std.testing.expectEqualStrings(protocol.ready_word, it.next() orelse "");
        try std.testing.expectEqualStrings(version_text, it.next() orelse "");
        try std.testing.expectEqual(port, try std.fmt.parseInt(u16, it.next() orelse "", 10));
        const pid = try std.fmt.parseInt(sys.pid_t, it.next() orelse "", 10);
        return .{ .pid = pid, .port = port, .dir = dir };
    }

    fn alive(self: Helper) bool {
        return processAlive(self.pid);
    }

    fn stop(self: Helper) void {
        _ = sys.kill(self.pid, sys.SIGTERM);
        _ = waitUntil(3000, self, gone);
        self.dir.remove();
    }

    fn grid(self: Helper) !Response {
        return send(self.port, .{ .target = "/grid" });
    }

    /// Polls the grid until some row contains `text`, as a window polls.
    fn waitForText(self: Helper, text: []const u8) !Response {
        const deadline = sys.monotonicNs() + 5 * std.time.ns_per_s;
        while (sys.monotonicNs() < deadline) {
            const r = try self.grid();
            if (r.status == 200 and gridHas(r.body, text)) return r;
            r.deinit();
            sys.sleepMs(50);
        }
        const r = try self.grid();
        defer r.deinit();
        std.debug.print("never saw '{s}' on the grid:\n", .{text});
        dumpGrid(r.body);
        return error.TextNeverAppeared;
    }
};

fn gone(h: Helper) bool {
    return !h.alive();
}

fn waitUntil(ms: u64, ctx: anytype, comptime cond: fn (@TypeOf(ctx)) bool) bool {
    const deadline = sys.monotonicNs() + ms * std.time.ns_per_ms;
    while (sys.monotonicNs() < deadline) {
        if (cond(ctx)) return true;
        sys.sleepMs(20);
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

fn findText(g: []const u8, text: []const u8) ?struct { x: usize, y: usize } {
    if (g.len < protocol.header_len) return null;
    var buf: [1000]u8 = undefined;
    for (0..rows(g)) |y| {
        if (std.mem.indexOf(u8, protocol.rowText(&buf, g, y), text)) |x| return .{ .x = x, .y = y };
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
    const h = try Helper.start(.{}, &sleeper);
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
    const g = try h.waitForText("typed");
    defer g.deinit();
    try std.testing.expect(!gridHas(g.body, "pwned"));
    try std.testing.expectEqual(@as(usize, 40), cols(g.body));
    try std.testing.expectEqual(@as(usize, 8), rows(g.body));
    try std.testing.expectEqual(@as(usize, protocol.header_len + 40 * 8 * protocol.cell_len), g.body.len);
    try std.testing.expectEqualStrings(version_text, g.header(protocol.version_header).?);
}

test "the challenge is answered only with the token" {
    const h = try Helper.start(.{}, &sleeper);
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

fn childGone(pid: sys.pid_t) bool {
    return !processAlive(pid);
}

fn refuses(port: u16) bool {
    const r = send(port, .{ .target = "/grid" }) catch return true;
    r.deinit();
    return false;
}

test "the helper exits once authenticated requests stop, and not before" {
    const dir = try Dir.make();
    var buf: [512]u8 = undefined;
    const script = try std.fmt.allocPrint(alloc, "echo $$ > {s}; exec sleep 30", .{dir.file(&buf, "child.pid")});
    defer alloc.free(script);
    const h = try Helper.startIn(dir, .{ .idle_ms = "800" }, &.{ "/bin/sh", "-c", script });
    defer h.stop();

    const pid_text = blk: {
        const deadline = sys.monotonicNs() + 3 * std.time.ns_per_s;
        while (sys.monotonicNs() < deadline) : (sys.sleepMs(20)) {
            const t = h.dir.read("child.pid") catch continue;
            if (std.mem.indexOfScalar(u8, t, '\n') != null) break :blk t;
            alloc.free(t);
        }
        return error.ChildNeverStarted;
    };
    defer alloc.free(pid_text);
    const child = try std.fmt.parseInt(sys.pid_t, std.mem.trim(u8, pid_text, " \n"), 10);

    // Polled for twice the idle time, it stays.
    for (0..8) |_| {
        try std.testing.expectEqual(@as(u16, 200), try sendStatus(h.port, .{ .target = "/grid" }));
        sys.sleepMs(200);
    }
    try std.testing.expect(h.alive());

    // A challenge needs no token, so it keeps nobody alive.
    const deadline = sys.monotonicNs() + 3 * std.time.ns_per_s;
    while (h.alive() and sys.monotonicNs() < deadline) {
        _ = sendStatus(h.port, .{ .target = "/challenge?nonce=00112233445566778899aabbccddeeff", .token = null }) catch {};
        sys.sleepMs(100);
    }
    try std.testing.expect(!h.alive());
    try std.testing.expect(!h.dir.exists(protocol.session_file));
    try std.testing.expect(refuses(h.port));
    try std.testing.expect(waitUntil(3000, child, childGone));
}

test "a second client reuses the running helper through the session file" {
    const h = try Helper.start(.{}, &sleeper);
    defer h.stop();

    var mode: [10]u8 = undefined;
    try std.testing.expectEqualStrings("-rw-------", try h.dir.mode(&mode, protocol.session_file));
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
    const l = try launch(.{ .token = other_token }, h.port, h.dir.path, &sleeper);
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
    const port = try freePort();
    const squatter = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    defer _ = sys.close(squatter);
    const addr = sys.loopbackAddr(port);
    try std.testing.expectEqual(@as(c_int, 0), sys.bind(squatter, &addr, @sizeOf(sys.SockAddrIn)));
    try std.testing.expectEqual(@as(c_int, 0), sys.listen(squatter, 1));

    const l = try launch(.{}, port, dir.path, &sleeper);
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
    const l = try launch(.{ .protocol = "999" }, try freePort(), dir.path, &sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.protocol_mismatch), l.status);
    try std.testing.expect(std.mem.indexOf(u8, l.err, "protocol 999") != null);
    try std.testing.expect(std.mem.indexOf(u8, l.err, "protocol " ++ version_text) != null);
    try std.testing.expect(!dir.exists(protocol.session_file));

    const h = try Helper.start(.{}, &sleeper);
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
        const l = try launch(.{ .token = t }, try freePort(), dir.path, &sleeper);
        defer l.deinit();
        try std.testing.expectEqual(@backingInt(protocol.Exit.bad_token), l.status);
        try std.testing.expect(std.mem.indexOf(u8, l.err, protocol.token_env) != null);
    }
    try std.testing.expect(!dir.exists(protocol.session_file));
}

test "a program's output reaches the grid and typed input reaches the program" {
    const script = "printf 'hello \\033[31mred\\033[0m\\r\\n'; IFS= read -r line; printf 'got:%s\\r\\n' \"$line\"; IFS= read -r _; stty size; sleep 30";
    const h = try Helper.start(.{}, &.{ "/bin/sh", "-c", script });
    defer h.stop();

    const g = try h.waitForText("hello red");
    defer g.deinit();
    const at = findText(g.body, "hello red").?;
    try std.testing.expectEqual([4]u8{ @backingInt(protocol.Colour.default_fg), 0, 0, 0 }, protocol.Cell.at(g.body, at.x, at.y).fg);
    try std.testing.expectEqual([4]u8{ @backingInt(protocol.Colour.palette), 1, 0, 0 }, protocol.Cell.at(g.body, at.x + 6, at.y).fg);

    var target: [32]u8 = undefined;
    const unchanged = try std.fmt.bufPrint(&target, "/grid?gen={d}", .{generation(g.body)});
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .target = unchanged }));

    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/input", .body = "abc\r" }));
    const got = try h.waitForText("got:abc");
    got.deinit();

    // The program sees the new size as the kernel reports it.
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/resize?cols=50&rows=12" }));
    try std.testing.expectEqual(@as(u16, 204), try sendStatus(h.port, .{ .method = "POST", .target = "/input", .body = "\r" }));
    const sized = try h.waitForText("12 50");
    defer sized.deinit();
    try std.testing.expectEqual(@as(usize, 50), cols(sized.body));
    try std.testing.expectEqual(@as(usize, 12), rows(sized.body));
    try std.testing.expectEqual(@as(u16, 400), try sendStatus(h.port, .{ .method = "POST", .target = "/resize?cols=0&rows=12" }));
}

test "the terminal answers a program's queries on its input" {
    // ESC [ 6 n asks for the cursor position; the reply is six bytes,
    // shown with its ESC as E.
    const script = "stty raw -echo; printf '\\033[6n'; r=$(dd bs=1 count=6 2>/dev/null | tr '\\033' E); stty sane; printf 'reply:%s\\r\\n' \"$r\"; sleep 30";
    const h = try Helper.start(.{}, &.{ "/bin/sh", "-c", script });
    defer h.stop();
    const g = try h.waitForText("reply:E[1;1R");
    g.deinit();
}

test "a program that cannot start says so on the grid" {
    const h = try Helper.start(.{ .cols = "100" }, &.{"/nonexistent/stride-term-program"});
    defer h.stop();
    const g = try h.waitForText("cannot run /nonexistent/stride-term-program");
    g.deinit();
    const deadline = sys.monotonicNs() + 3 * std.time.ns_per_s;
    while (sys.monotonicNs() < deadline) : (sys.sleepMs(20)) {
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
    const script = "printf 'env:[%s][%s][%s][%s]\\r\\n' \"$TERM\" \"$COLORTERM\" \"$STRIDE_TERM_TOKEN\" \"$STRIDE_TERM_IDLE_MS\"; sleep 30";
    const h = try Helper.start(.{ .idle_ms = "4000", .cols = "100" }, &.{ "/bin/sh", "-c", script });
    defer h.stop();
    const g = try h.waitForText("env:[xterm-256color][truecolor][][]");
    g.deinit();
}

fn connectIdle(port: u16) !sys.fd_t {
    const fd = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    if (fd < 0) return error.Socket;
    const addr = sys.loopbackAddr(port);
    if (sys.connect(fd, &addr, @sizeOf(sys.SockAddrIn)) != 0) return error.ConnectionRefused;
    return fd;
}

/// Whether the helper has closed its end: readable, with nothing to read.
fn closedByPeer(fd: sys.fd_t) bool {
    var fds = [_]sys.PollFd{.{ .fd = fd, .events = sys.POLLIN }};
    if (sys.poll(&fds, 1, 0) <= 0) return false;
    var buf: [256]u8 = undefined;
    return sys.read(fd, &buf, buf.len) <= 0;
}

test "connections that send nothing or trickle bytes without the token hold up neither the window nor the heartbeat" {
    // A write to a connection the helper closed must fail, not end the test.
    _ = sys.signal(sys.SIGPIPE, sys.SIG_IGN);
    const h = try Helper.start(.{ .idle_ms = "1500" }, &sleeper);
    defer h.stop();

    var idle: [40]sys.fd_t = undefined;
    for (&idle) |*fd| fd.* = try connectIdle(h.port);
    defer for (idle) |fd| {
        _ = sys.close(fd);
    };
    // Past the cap on connections without the token, the oldest are dropped
    // to admit new ones; the cap is 32, so the first 8 of these 40 go.
    sys.sleepMs(200);
    for (idle[0..8]) |fd| try std.testing.expect(closedByPeer(fd));
    for (idle[8..]) |fd| try std.testing.expect(!closedByPeer(fd));
    var trickle: [4]sys.fd_t = undefined;
    for (&trickle) |*fd| fd.* = try connectIdle(h.port);
    defer for (trickle) |fd| {
        _ = sys.close(fd);
    };

    // Polled for twice the idle time while the others hold their
    // connections open and the tricklers send a byte every round.
    const start = sys.monotonicNs();
    while (sys.monotonicNs() - start < 3 * std.time.ns_per_s) {
        for (trickle) |fd| _ = sys.write(fd, "G", 1);
        const before = sys.monotonicNs();
        try std.testing.expectEqual(@as(u16, 200), try sendStatus(h.port, .{ .target = "/grid" }));
        try std.testing.expect(sys.monotonicNs() - before < 500 * std.time.ns_per_ms);
        sys.sleepMs(150);
    }
    try std.testing.expect(h.alive());
    // One deadline covers a whole request, so a trickle does not extend it.
    for (trickle) |fd| try std.testing.expect(closedByPeer(fd));
}

test "the token does not stay in the helper's environment where ps reads it" {
    const h = try Helper.start(.{}, &sleeper);
    defer h.stop();
    var pid_text: [16]u8 = undefined;
    const argv = [_]?[*:0]const u8{ "/bin/ps", "eww", "-p", (try std.fmt.bufPrintSentinel(&pid_text, "{d}", .{h.pid}, 0)).ptr, null };
    const envp = [_]?[*:0]const u8{null};
    const l = try run(&argv, &envp);
    defer l.deinit();
    try std.testing.expectEqual(@as(u8, 0), l.status);
    try std.testing.expect(std.mem.indexOf(u8, l.out, pid_text[0..std.mem.indexOfScalar(u8, &pid_text, 0).?]) != null);
    try std.testing.expect(std.mem.indexOf(u8, l.out, token) == null);
}

test "a helper leaves the session file of another helper in the same directory" {
    const a = try Helper.start(.{ .idle_ms = "800" }, &sleeper);
    defer a.stop();
    const port_b = try freePort();
    const lb = try launch(.{ .token = other_token }, port_b, a.dir.path, &sleeper);
    defer lb.deinit();
    try std.testing.expectEqual(@as(u8, 0), lb.status);
    var it = std.mem.tokenizeAny(u8, lb.out, " \n");
    for (0..3) |_| _ = it.next();
    const pid_b = try std.fmt.parseInt(sys.pid_t, it.next() orelse "", 10);
    defer _ = sys.kill(pid_b, sys.SIGTERM);

    // B is kept alive while A goes idle and exits.
    const start = sys.monotonicNs();
    while (a.alive() and sys.monotonicNs() - start < 3 * std.time.ns_per_s) {
        try std.testing.expectEqual(@as(u16, 200), try sendStatus(port_b, .{ .target = "/grid", .token = other_token }));
        sys.sleepMs(100);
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
    const port = try freePort();
    const squatter = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    defer _ = sys.close(squatter);
    const addr = sys.anyAddr(port);
    try std.testing.expectEqual(@as(c_int, 0), sys.bind(squatter, &addr, @sizeOf(sys.SockAddrIn)));
    try std.testing.expectEqual(@as(c_int, 0), sys.listen(squatter, 1));

    const l = try launch(.{}, port, dir.path, &sleeper);
    defer l.deinit();
    try std.testing.expectEqual(@backingInt(protocol.Exit.port_taken), l.status);
    try std.testing.expect(!dir.exists(protocol.session_file));
}
