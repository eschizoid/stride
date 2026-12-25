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
//! The window talks to the helper over one TCP connection, which stays
//! open for as long as the window shows the terminal. Each side sends
//! frames: a little-endian u32, the length of what follows it, then a
//! kind byte (`Kind`) and the kind's payload. A window's frame is at most
//! `max_window_frame` bytes; a grid frame is as long as its grid.
//!
//!   window  hello   u16 protocol, then a fresh 32-character nonce
//!   helper  answer  u16 protocol, then `challengeAnswer(token, nonce)`
//!   window  token   the 32-character token
//!   window  want    u32 generation, u32 scrollback row (`live_rows` for
//!                   the live screen)
//!   helper  grid    the grid (below)
//!   window  input   bytes written to the terminal as typed
//!   window  resize  u16 cols, u16 rows
//!   helper  refused u16 protocol, then a sentence; the connection closes
//!
//! The hello comes first and the token second, within `handshake_ms` of
//! the connection; nothing else is read before the token. A hello, an
//! answer and a refusal keep their shape in every protocol version, so a
//! window and a helper from different releases can still tell each other
//! which version each speaks: a hello in another version gets a refusal
//! that names both, and a window that reads an answer or a refusal in
//! another version sends that port nothing more and, when it cannot start
//! a helper of its own instead, names both versions too. A wrong token, a
//! frame of an unknown kind or shape, or a window frame past
//! `max_window_frame` gets a refusal naming what was wrong.
//!
//! A want asks for one grid: as soon as the terminal's generation differs
//! from the one named, the helper sends the rows asked for, then waits for
//! the next want. A want that arrives while another waits replaces it. So
//! the helper sends a grid when the terminal changes and never faster than
//! the window takes them. A generation of 0 asks for the rows at once.
//!
//! Without a scrollback row the grid is the live screen. With one, the
//! grid is the screen's worth of rows that starts at row T of the
//! scrollback, row 0 being the oldest row kept, and it stops at the live
//! screen's last row however large T is: the history the window scrolls
//! back through. The helper keeps `scrollback_lines` rows above the
//! screen. Asking for a row leaves the live screen as it was, so the
//! program's output and every other connection see the live screen. A
//! window asking for other rows asks with a generation of 0: the
//! generation counts changes to the terminal, not to the rows asked for.
//!
//! The helper lives as long as its window, and ends soon after it. Its
//! window is the process that ran the launch: the window's command call
//! starts this executable directly and waits for it, so that process is
//! the launching process's parent, and the helper watches it for its end
//! (on macOS a kernel event, on Linux a process descriptor, on Windows a
//! process handle). A window that is minimized, covered, napped by the
//! system or asleep keeps its connection open and its process running, so
//! none of that ends the helper. The helper exits once its window has
//! ended, no connection that showed the token is open, and the last one
//! closed `idle_ms_default` ago. A window that quits or crashes closes its
//! connections with it, so nothing runs once that time has passed; a
//! second window that reuses the helper through the session file keeps it
//! running by its open connection once the first has ended.
//!
//! The challenge lets a window confirm that the process on the port holds
//! the token before it sends the token or a keystroke there: its hello
//! carries a fresh nonce and no token, and only a holder of the token can
//! answer with the HMAC. The answer reveals nothing about the token.
const std = @import("std");

/// Bumped whenever a frame, the grid layout or the session file changes
/// shape; the two sides compare it before anything else.
pub const version: u16 = 6;

pub const token_env = "STRIDE_TERM_TOKEN";

/// The kind byte of a frame; the window sends the first five, the helper
/// the rest.
pub const Kind = enum(u8) {
    hello = 1,
    token = 2,
    want = 3,
    input = 4,
    resize = 5,
    answer = 64,
    refused = 65,
    grid = 66,
};

/// The length word and the kind byte.
pub const frame_head_len = 5;
/// The longest frame a window sends, its length word included.
pub const max_window_frame = 64 * 1024;
/// How long a connection has, from its accept, to send its hello and its
/// token; one deadline, so a sender that trickles bytes gains nothing.
pub const handshake_ms = 2000;
/// A want's scrollback row that asks for the live screen.
pub const live_rows: u32 = 0xffff_ffff;

pub const hello_len = 2 + nonce_len;
pub const answer_frame_len = 2 + answer_len;
pub const want_len = 8;
pub const resize_len = 4;

/// A frame's length word and kind byte, for a payload of `len` bytes.
pub fn frameHead(kind: Kind, len: usize) [frame_head_len]u8 {
    var h: [frame_head_len]u8 = undefined;
    std.mem.writeInt(u32, h[0..4], @intCast(len + 1), .little);
    h[4] = @backingInt(kind);
    return h;
}

/// A frame's kind byte and payload length from its first five bytes; null
/// when the length word does not count the kind byte.
pub const Head = struct { kind: u8, len: usize };

pub fn parseHead(h: *const [frame_head_len]u8) ?Head {
    const n = std.mem.readInt(u32, h[0..4], .little);
    if (n == 0) return null;
    return .{ .kind = h[4], .len = n - 1 };
}

/// Shortens the idle exit for tests; it can only lower `idle_ms_default`.
/// The idle time counts only once the window has ended and no connection
/// that showed the token is open.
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
///   28 the keyboard layout, a byte for each of `layout_keys`
///
/// The live screen's first row is the total less the rows. The alternate
/// screen keeps no scrollback, so there the total is the rows and the
/// first row is 0.
///
/// The layout bytes say what the athlete's active keyboard layout types on
/// each key without a modifier, except that a letter key the system says a
/// Control chord names a letter on is its US letter (a layout whose letters
/// are outside ASCII keeps the Latin ones there): the character when it is
/// printable ASCII, `layout_none` for a key that types no character a chord
/// names while its US letter is on another key, and 0 when it types another
/// character or the system names none, which the window reads as the key's
/// US character. The window encodes a Control chord from them, so Ctrl with
/// the key that types z sends the code for z on any layout. The helper
/// reads the layout again a few times a second, and a change counts as a
/// change to the terminal, so the window's next want brings it.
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
pub const layout_at = 28;
/// The keys whose characters the header carries, named by what each types
/// on a US layout, in the order of the header's bytes: the letters, the
/// digits, then the eleven punctuation keys. A key is its position on the
/// keyboard, which is how the window knows a key.
pub const layout_keys = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789`-=[]\\;',./";
/// A layout byte for a key that types no character a Control chord names
/// (DEL, which no key of `layout_keys` types).
pub const layout_none: u8 = 0x7f;
/// The header's length, the layout's bytes last in it; a number the
/// scripts that read a grid (tools/viz-term.sh, tools/viz-emoji-windows.ps1)
/// take from this line.
pub const header_len = 75;
pub const cell_len = 13;

comptime {
    std.debug.assert(header_len == layout_at + layout_keys.len);
}

/// The widest and tallest terminal a window may ask for, so a grid frame's
/// payload is at most `header_len + max_side * max_side * cell_len` bytes,
/// the most a window reads from the helper in one frame. Before it has
/// shown the token a window reads at most `max_unproven_frame` bytes of a
/// frame's payload, room for an answer or a refusal's sentence; a longer
/// frame tells it the program on the port is not its stride-term.
pub const max_side = 1000;
pub const max_unproven_frame = 1024;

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

/// A cell's attributes, and what its character is: `wide` and `spacer`
/// mark the two cells a wide character takes, and `emoji` a character the
/// program followed with U+FE0F, the variation selector that asks for its
/// emoji presentation. A cell carries one code point, the first of what
/// was printed there, so `emoji` is how a window learns of the selector. A
/// window ignores a bit it does not know, so a bit added here changes no
/// frame's shape.
pub const Flag = struct {
    pub const bold: u8 = 1;
    pub const italic: u8 = 2;
    pub const underline: u8 = 4;
    pub const wide: u8 = 8;
    pub const spacer: u8 = 16;
    pub const faint: u8 = 32;
    pub const strikethrough: u8 = 64;
    pub const emoji: u8 = 128;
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

pub fn helloMismatchMessage(buf: []u8, window: u16) []const u8 {
    return std.fmt.bufPrint(buf, "stride-term speaks protocol {d} and this window speaks protocol {d}: the window and the running stride-term come from different stride releases. Close the window that started it; stride-term exits {d} seconds after that window and its last connection, and the next window starts its own.\n", .{ version, window, idle_ms_default / 1000 }) catch buf;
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

test "a frame's head carries its kind and the length of what follows the length word" {
    const h = frameHead(.want, want_len);
    try std.testing.expectEqualSlices(u8, &.{ 9, 0, 0, 0, @backingInt(Kind.want) }, &h);
    const back = parseHead(&h) orelse return error.Unparsed;
    try std.testing.expectEqual(@as(u8, @backingInt(Kind.want)), back.kind);
    try std.testing.expectEqual(@as(usize, want_len), back.len);
    try std.testing.expect(parseHead(&.{ 0, 0, 0, 0, 1 }) == null);
}

test "a hello in another version is refused with both versions named" {
    var buf: [512]u8 = undefined;
    const text = helloMismatchMessage(&buf, version + 1);
    var want: [64]u8 = undefined;
    try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.bufPrint(&want, "stride-term speaks protocol {d}", .{version})) != null);
    try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.bufPrint(&want, "this window speaks protocol {d}", .{version + 1})) != null);
}

test "every frame the helper sends before the token fits what a window reads then" {
    var buf: [512]u8 = undefined;
    const longest = helloMismatchMessage(&buf, std.math.maxInt(u16));
    try std.testing.expect(2 + longest.len <= max_unproven_frame);
    try std.testing.expect(answer_frame_len <= max_unproven_frame);
}
