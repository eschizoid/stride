//! The contract between stride-term and the window that drives it: every
//! value the two sides must agree on is defined here and nowhere else.
//!
//! Launch:
//!
//!   STRIDE_TERM_TOKEN=<token> stride-term <protocol> <ports> <session-dir> <cols> <rows> <program> [args...]
//!
//! The window creates the token, 32 lowercase hexadecimal characters
//! (128 bits), and passes it in the environment, where `ps` does not show
//! it to other users as it would an argument. `<protocol>` is the version
//! the window speaks and `<ports>` the loopback ports its network grant
//! names, `<first>-<last>` or a single port (`Ports`); the helper keeps
//! no port of its own. It listens on the first of them no other program
//! holds, and names that port in its ready line and its session file, so
//! two windows, or a test run beside the athlete's own window, each get a
//! helper of their own. On success the launching process prints the ready
//! line and exits 0 while the helper keeps running in its own session; on
//! failure it prints one sentence to stderr and exits with one of the
//! codes in `Exit`.
//!
//! Every request carries `Stride-Term-Protocol: <version>`, and every
//! reply carries the helper's. Every route but `/challenge` also requires
//! `Authorization: Bearer <token>`:
//!
//!   GET  /grid?gen=N[&top=T] 200 with the grid, or 204 when generation N is current
//!   POST /input              the body is written to the terminal as typed bytes
//!   POST /resize?cols=C&rows=R
//!   GET  /challenge?nonce=X  200 with `challengeAnswer(token, X)`
//!
//! Without `top` the grid is the live screen. With it, the grid is the
//! screen's worth of rows that starts at row T of the scrollback, row 0
//! being the oldest row kept, and it stops at the live screen's last row
//! however large T is: the history the window scrolls back through. The
//! helper keeps `scrollback_lines` rows above the screen. Asking for a
//! row leaves the live screen as it was, so the program's output and every
//! other request see the live screen. A window asking for another row
//! asks with a generation of 0: the generation counts changes to the
//! terminal, not to the rows asked for.
//!
//! A request in another protocol version gets 409 and a sentence naming
//! both versions; a missing or wrong token gets 401.
//!
//! The helper lives as long as its window, however long the window goes
//! without a request, and ends soon after it. Its window is the process
//! that ran the launch: the window's command call starts this executable
//! directly and waits for it, so that process is the launching process's
//! parent, and the helper watches it for its end (on macOS a kernel event,
//! on Linux a process descriptor, on Windows a process handle). A window's
//! requests ride its frames, and frames stop or slow for as long as the
//! system pleases: a window minimized, covered or unfocused, an app the
//! system naps, a machine asleep, whose sleep a monotonic clock may count.
//! None of that ends the window, so none of it ends the helper. The helper
//! exits once its window has ended and no authenticated request has
//! arrived for `idle_ms_default`, so a window that quits or crashes leaves
//! nothing running once that time has passed. Only an authenticated
//! request counts as a heartbeat, which keeps the helper running for a
//! second window that reuses it through the session file once the first
//! has ended.
//!
//! The challenge lets a window confirm that the process on the port holds
//! the token before it sends the token or a keystroke there: it sends a
//! fresh nonce without the token, and only a holder of the token can
//! answer with the HMAC. The answer reveals nothing about the token.
const std = @import("std");

/// Bumped whenever a route, a header, the grid layout or the session file
/// changes shape; the two sides compare it before anything else.
pub const version: u16 = 4;

pub const version_header = "Stride-Term-Protocol";
pub const token_env = "STRIDE_TERM_TOKEN";

/// Shortens the idle exit for tests; it can only lower `idle_ms_default`.
/// The idle time counts only once the window has ended.
pub const idle_env = "STRIDE_TERM_IDLE_MS";
pub const idle_ms_default: u64 = 5000;

/// Narrows the ports the window passed to one of them, for debugging with
/// a port known in advance; it can only pick a port the window passed,
/// which its network grant names.
pub const port_env = "STRIDE_TERM_PORT";

pub const token_len = 32;
pub const nonce_len = 32;
pub const answer_len = 64;

/// The session file a second window reads to reuse a running helper, and
/// the only place a window learns the port the helper listens on. One
/// line, mode 0600, removed when the helper exits:
///
///   stride-term <protocol> <port> <pid> <token>
///
/// `<port>` is the port the helper bound, one of the ports the window
/// passed.
pub const session_file = "term-session";

/// What the launching process prints on success: `stride-term <protocol> <port> <pid>`.
pub const ready_word = "stride-term";

/// The loopback ports a launch names, first to last inclusive: one port
/// written `47821`, or a range written `47821-47836`. Port 0 is none.
pub const Ports = struct {
    first: u16,
    last: u16,

    pub fn has(self: Ports, port: u16) bool {
        return port >= self.first and port <= self.last;
    }
};

pub fn parsePorts(text: []const u8) ?Ports {
    const dash = std.mem.indexOfScalar(u8, text, '-');
    const first = std.fmt.parseInt(u16, if (dash) |d| text[0..d] else text, 10) catch return null;
    const last = if (dash) |d| std.fmt.parseInt(u16, text[d + 1 ..], 10) catch return null else first;
    if (first == 0 or last < first) return null;
    return .{ .first = first, .last = last };
}

pub const Exit = enum(u8) {
    ready = 0,
    failed = 1,
    usage = 2,
    port_taken = 3,
    protocol_mismatch = 4,
    bad_token = 5,
};

/// The grid, little-endian. A header:
///
///   0  u16 cols            2  u16 rows
///   4  u16 cursor x        6  u16 cursor y
///   8  u8  child state     (Child)
///   9  u8  1 when the alternate screen is active
///   10 u8  1 when the cursor is visible on the rows sent
///   11 u8  the input modes the program has set (Mode)
///   12 u32 generation      16 i32 exit code, or the signal number, once the child has ended
///   20 u32 the rows of the scrollback and the screen together
///   24 u32 the scrollback row the grid's first row is
///
/// The live screen's first row is the total less the rows. The alternate
/// screen keeps no scrollback, so there the total is the rows and the
/// first row is 0.
///
/// Then `cols * rows` cells of `cell_len` bytes, row by row:
///
///   0  u32 codepoint (0 for an empty cell)
///   4  colour foreground   8  colour background   12 u8 flags (Flag)
///
/// A colour is four bytes, a kind (Colour) and three of data: the palette
/// index in the first for `.palette`, red, green and blue for `.rgb`, zeros
/// otherwise. The sixteen ANSI colours stay palette indices, so the window
/// draws them in its own theme; every other palette entry arrives resolved.
pub const header_len = 28;
pub const cell_len = 13;

/// The fewest rows the helper keeps above the screen once that many have
/// scrolled off it. libghostty-vt drops the oldest a page of rows at a
/// time, so it may hold up to a page more.
pub const scrollback_lines = 10_000;

/// The bits of the header's modes byte: the modes that change what the
/// window sends. Bracketed paste (mode 2004) frames a paste so the program
/// can tell it from typing; cursor keys (DECCKM, mode 1) makes the arrows,
/// Home and End send SS3 rather than CSI sequences. Mouse reporting (modes
/// 9, 1000, 1002 and 1003) asks for the wheel as mouse events, in SGR's
/// form (mode 1006) or else X10's; alternate scroll (mode 1007, on unless
/// the program turns it off) asks for the wheel as the up and down arrows
/// while the alternate screen is active and mouse reporting is off.
pub const Mode = struct {
    pub const bracketed_paste: u8 = 1;
    pub const cursor_keys: u8 = 2;
    pub const mouse_report: u8 = 4;
    pub const mouse_sgr: u8 = 8;
    pub const alternate_scroll: u8 = 16;
};

pub const Child = enum(u8) { running = 0, exited = 1, signaled = 2 };

pub const Colour = enum(u8) { default_fg = 0, default_bg = 1, palette = 2, rgb = 3 };

pub const Flag = struct {
    pub const bold: u8 = 1;
    pub const italic: u8 = 2;
    pub const underline: u8 = 4;
    pub const wide: u8 = 8;
    pub const spacer: u8 = 16;
    pub const faint: u8 = 32;
    pub const strikethrough: u8 = 64;
};

/// One cell of an encoded grid, read back.
pub const Cell = struct {
    cp: u32,
    fg: [4]u8,
    bg: [4]u8,
    flags: u8,

    pub fn at(grid: []const u8, x: usize, y: usize) Cell {
        const cols = std.mem.readInt(u16, grid[0..2], .little);
        const o = header_len + (y * cols + x) * cell_len;
        return .{
            .cp = std.mem.readInt(u32, grid[o..][0..4], .little),
            .fg = grid[o + 4 ..][0..4].*,
            .bg = grid[o + 8 ..][0..4].*,
            .flags = grid[o + 12],
        };
    }
};

/// The text of row `y`, one byte per cell, `.` for an empty or non-ASCII cell.
pub fn rowText(buf: []u8, grid: []const u8, y: usize) []const u8 {
    const cols = std.mem.readInt(u16, grid[0..2], .little);
    const n = @min(cols, buf.len);
    for (0..n) |x| {
        const cp = Cell.at(grid, x, y).cp;
        buf[x] = if (cp >= 0x20 and cp < 0x7f) @intCast(cp) else '.';
    }
    return buf[0..n];
}

pub fn isLowerHex(text: []const u8, len: usize) bool {
    if (text.len != len) return false;
    for (text) |c| switch (c) {
        '0'...'9', 'a'...'f' => {},
        else => return false,
    };
    return true;
}

/// HMAC-SHA256 keyed by the token's characters over the nonce's
/// characters, as lowercase hexadecimal.
pub fn challengeAnswer(token: []const u8, nonce: []const u8) [answer_len]u8 {
    const Hmac = std.crypto.auth.hmac.sha2.HmacSha256;
    var mac: [Hmac.mac_length]u8 = undefined;
    Hmac.create(&mac, nonce, token);
    return std.fmt.bytesToHex(mac, .lower);
}

/// Constant-time, so a reply's timing does not reveal how much of a wrong
/// token matched.
pub fn tokenMatches(want: *const [token_len]u8, got: []const u8) bool {
    if (got.len != token_len) return false;
    return std.crypto.timing_safe.eql([token_len]u8, want.*, got[0..token_len].*);
}

pub fn sessionLine(buf: []u8, port: u16, pid: i32, token: []const u8) ![]u8 {
    return std.fmt.bufPrint(buf, "{s} {d} {d} {d} {s}\n", .{ ready_word, version, port, pid, token });
}

pub fn readyLine(buf: []u8, port: u16, pid: i32) ![]u8 {
    return std.fmt.bufPrint(buf, "{s} {d} {d} {d}\n", .{ ready_word, version, port, pid });
}

pub const Session = struct { protocol: u16, port: u16, pid: i32, token: [token_len]u8 };

pub fn parseSession(text: []const u8) ?Session {
    var it = std.mem.tokenizeAny(u8, text, " \n");
    const word = it.next() orelse return null;
    if (!std.mem.eql(u8, word, ready_word)) return null;
    const protocol = std.fmt.parseInt(u16, it.next() orelse return null, 10) catch return null;
    const port = std.fmt.parseInt(u16, it.next() orelse return null, 10) catch return null;
    const pid = std.fmt.parseInt(i32, it.next() orelse return null, 10) catch return null;
    const token = it.next() orelse return null;
    if (!isLowerHex(token, token_len) or it.next() != null) return null;
    return .{ .protocol = protocol, .port = port, .pid = pid, .token = token[0..token_len].* };
}

pub fn portTakenMessage(buf: []u8, ports: Ports) []const u8 {
    if (ports.first == ports.last) {
        return std.fmt.bufPrint(buf, "stride-term: 127.0.0.1:{d} is already in use by another program, so the coach panel cannot start. Quit the program holding that port and open the panel again.\n", .{ports.first}) catch buf;
    }
    return std.fmt.bufPrint(buf, "stride-term: every port from 127.0.0.1:{d} to {d} is already in use by another program, so the coach panel cannot start. Close another Stride window, or the programs holding those ports, and open the panel again.\n", .{ ports.first, ports.last }) catch buf;
}

pub fn launchMismatchMessage(buf: []u8, window: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "stride-term: the window speaks protocol {s} and this stride-term speaks protocol {d}, so they come from different stride releases. Install one release of stride so the window and its stride-term match.\n", .{ window, version }) catch buf;
}

pub fn requestMismatchMessage(buf: []u8, window: ?[]const u8) []const u8 {
    if (window) |w| {
        return std.fmt.bufPrint(buf, "stride-term speaks protocol {d} and this request speaks protocol {s}: the window and the running stride-term come from different stride releases. Close the window that started it; stride-term exits {d} seconds after that window and its last request, and the next window starts its own.\n", .{ version, w, idle_ms_default / 1000 }) catch buf;
    }
    return std.fmt.bufPrint(buf, "stride-term speaks protocol {d} and this request names no protocol in its {s} header.\n", .{ version, version_header }) catch buf;
}

test "a token is 32 lowercase hexadecimal characters" {
    try std.testing.expect(isLowerHex("0123456789abcdef0123456789abcdef", token_len));
    try std.testing.expect(!isLowerHex("0123456789ABCDEF0123456789abcdef", token_len));
    try std.testing.expect(!isLowerHex("0123456789abcdef0123456789abcde", token_len));
    try std.testing.expect(!isLowerHex("0123456789abcdef0123456789abcdeg", token_len));
}

test "a token matches only itself" {
    const want = "00112233445566778899aabbccddeeff";
    try std.testing.expect(tokenMatches(want, want));
    try std.testing.expect(!tokenMatches(want, "00112233445566778899aabbccddeefe"));
    try std.testing.expect(!tokenMatches(want, "00112233445566778899aabbccddeef"));
    try std.testing.expect(!tokenMatches(want, ""));
}

// RFC 4231 test case 2: key "Jefe", data "what do ya want for nothing?".
// A window's own HMAC is checked against the same vector.
test "the challenge answer is HMAC-SHA256 as RFC 4231 defines it" {
    const got = challengeAnswer("Jefe", "what do ya want for nothing?");
    try std.testing.expectEqualStrings("5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843", &got);
}

test "the challenge answer depends on the token and the nonce" {
    const a = challengeAnswer("00112233445566778899aabbccddeeff", "ffeeddccbbaa99887766554433221100");
    const b = challengeAnswer("00112233445566778899aabbccddeefe", "ffeeddccbbaa99887766554433221100");
    const c = challengeAnswer("00112233445566778899aabbccddeeff", "ffeeddccbbaa99887766554433221101");
    try std.testing.expect(!std.mem.eql(u8, &a, &b));
    try std.testing.expect(!std.mem.eql(u8, &a, &c));
}

test "the session line parses back to what was written" {
    var buf: [128]u8 = undefined;
    const line = try sessionLine(&buf, 40000, 4242, "00112233445566778899aabbccddeeff");
    const s = parseSession(line) orelse return error.Unparsed;
    try std.testing.expectEqual(version, s.protocol);
    try std.testing.expectEqual(@as(u16, 40000), s.port);
    try std.testing.expectEqual(@as(i32, 4242), s.pid);
    try std.testing.expectEqualStrings("00112233445566778899aabbccddeeff", &s.token);
}

test "a session line with a bad token or extra fields does not parse" {
    try std.testing.expect(parseSession("stride-term 1 40000 4242 0011\n") == null);
    try std.testing.expect(parseSession("stride-term 1 40000 4242 00112233445566778899aabbccddeeff x\n") == null);
    try std.testing.expect(parseSession("other 1 40000 4242 00112233445566778899aabbccddeeff\n") == null);
}

test "the ports a launch names are one port or a range, first to last" {
    try std.testing.expectEqual(Ports{ .first = 47821, .last = 47821 }, parsePorts("47821").?);
    try std.testing.expectEqual(Ports{ .first = 47821, .last = 47836 }, parsePorts("47821-47836").?);
    try std.testing.expect(parsePorts("0") == null);
    try std.testing.expect(parsePorts("47836-47821") == null);
    try std.testing.expect(parsePorts("47821-") == null);
    try std.testing.expect(parsePorts("x") == null);
    try std.testing.expect(parsePorts("70000") == null);
    const r = parsePorts("47821-47836").?;
    try std.testing.expect(r.has(47821) and r.has(47836) and !r.has(47837) and !r.has(47820));
}
