//! A window's side of the connection, for tools/viz-term.sh on macOS and
//! Linux, which checks the screen the helper holds and types beside the
//! window under test:
//!
//!   stride-term-client grid <session-file>         the live screen's grid
//!   stride-term-client type <session-file> <text>  types the text
//!   stride-term-client kinds                       the kind of each frame
//!                                                  read from standard input,
//!                                                  one a line
//!
//! `grid` and `type` reach the helper the session file names, check its
//! answer to the challenge, and show the file's token, as a window does.
//! `kinds` reads what a program listening in a helper's place heard.
const std = @import("std");
const protocol = @import("protocol");
const sys = @import("sys");

fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    sys.say(2, "stride-term-client: " ++ fmt ++ "\n", args);
    sys._exit(1);
}

fn readFull(fd: sys.fd_t, buf: []u8) bool {
    var len: usize = 0;
    while (len < buf.len) {
        var fds = [_]sys.PollFd{.{ .fd = fd, .events = sys.POLLIN }};
        if (sys.poll(&fds, 1, 5000) <= 0) return false;
        const n = sys.read(fd, buf[len..].ptr, buf.len - len);
        if (n <= 0) return false;
        len += @intCast(n);
    }
    return true;
}

fn writeFrame(fd: sys.fd_t, kind: protocol.Kind, payload: []const u8) void {
    const head = protocol.frameHead(kind, payload.len);
    sys.writeAll(fd, &head);
    sys.writeAll(fd, payload);
}

/// The next frame's kind, its payload in a buffer the caller frees.
fn readFrame(a: std.mem.Allocator, fd: sys.fd_t) ?struct { kind: u8, payload: []u8 } {
    var head: [protocol.frame_head_len]u8 = undefined;
    if (!readFull(fd, &head)) return null;
    const h = protocol.parseHead(&head) orelse return null;
    const payload = a.alloc(u8, h.len) catch fail("out of memory", .{});
    if (!readFull(fd, payload)) return null;
    return .{ .kind = h.kind, .payload = payload };
}

/// A connection to the helper the session file names, past its challenge
/// and with the token shown.
fn open(a: std.mem.Allocator, path: []const u8) sys.fd_t {
    const pathz = a.dupeSentinel(u8, path, 0) catch fail("out of memory", .{});
    const fd = sys.open(pathz, sys.O_RDONLY);
    if (fd < 0) fail("cannot read {s}", .{path});
    var buf: [256]u8 = undefined;
    const n = sys.read(fd, &buf, buf.len);
    _ = sys.close(fd);
    const s = protocol.parseSession(buf[0..@intCast(@max(n, 0))]) orelse fail("{s} is not a session file", .{path});

    const conn = sys.socket(sys.AF_INET, sys.SOCK_STREAM, 0);
    const addr = sys.loopbackAddr(s.port);
    if (sys.connect(conn, &addr, @sizeOf(sys.SockAddrIn)) != 0) fail("nothing answers on 127.0.0.1:{d}", .{s.port});
    const nonce = "c0c1c2c3c4c5c6c7c8c9cacbcccdcecf";
    var hello: [protocol.hello_len]u8 = undefined;
    std.mem.writeInt(u16, hello[0..2], protocol.version, .little);
    @memcpy(hello[2..], nonce);
    writeFrame(conn, .hello, &hello);
    const answer = readFrame(a, conn) orelse fail("127.0.0.1:{d} did not answer the hello", .{s.port});
    if (answer.kind != @backingInt(protocol.Kind.answer) or answer.payload.len < 2) fail("127.0.0.1:{d} refused the hello: {s}", .{ s.port, answer.payload });
    if (!std.mem.eql(u8, answer.payload[2..], &protocol.challengeAnswer(&s.token, nonce))) fail("127.0.0.1:{d} did not prove it holds the token", .{s.port});
    writeFrame(conn, .token, &s.token);
    return conn;
}

pub fn main(init: std.process.Init.Minimal) void {
    const a = std.heap.c_allocator;
    _ = sys.signal(sys.SIGPIPE, sys.SIG_IGN);
    const args = init.args.toSlice(a) catch fail("cannot read its arguments", .{});
    if (args.len < 2) fail("usage: stride-term-client grid <session-file> | type <session-file> <text> | kinds", .{});
    const mode: []const u8 = args[1];

    if (std.mem.eql(u8, mode, "kinds")) {
        while (readFrame(a, 0)) |f| sys.say(1, "{d}\n", .{f.kind});
        return;
    }
    if (args.len < 3) fail("{s} needs a session file", .{mode});
    const conn = open(a, args[2]);
    if (std.mem.eql(u8, mode, "grid")) {
        var want: [protocol.want_len]u8 = undefined;
        std.mem.writeInt(u32, want[0..4], 0, .little);
        std.mem.writeInt(u32, want[4..8], protocol.live_rows, .little);
        writeFrame(conn, .want, &want);
        const g = readFrame(a, conn) orelse fail("the helper sent no grid", .{});
        if (g.kind != @backingInt(protocol.Kind.grid)) fail("the helper refused: {s}", .{g.payload});
        sys.writeAll(1, g.payload);
    } else if (std.mem.eql(u8, mode, "type") and args.len == 4) {
        writeFrame(conn, .input, args[3]);
    } else {
        fail("no mode {s}", .{mode});
    }
    _ = sys.close(conn);
}
