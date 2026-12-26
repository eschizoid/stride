//! The active keyboard layout on Windows. A layout belongs to a thread, so
//! the layout in force is the one of the thread that owns the foreground
//! window: the window the athlete is typing in, the coach panel's window
//! while they type in the panel. With no foreground window (a locked
//! session) it is the helper's own thread's, the user's default.
//!
//! A key is read as Windows reads it for a Control chord: by the virtual
//! key its scancode maps to under the layout, so a key whose virtual key is
//! a letter is that letter, as on layouts that type letters outside ASCII,
//! where the virtual keys keep the Latin letters. Any other key is the
//! character it types without a modifier (ToUnicodeEx), and a dead key types
//! none.
const std = @import("std");
const w = @import("win32.zig");
const layout = @import("layout.zig");

/// The scancode of each key in `layout.keys` on a PC keyboard (set 1):
/// the key's position, which Windows translates through the active layout.
const scancodes = [layout.keys.len]u16{
    // A to Z
    0x1E, 0x30, 0x2E, 0x20, 0x12, 0x21, 0x22, 0x23, 0x17, 0x24, 0x25, 0x26, 0x32,
    0x31, 0x18, 0x19, 0x10, 0x13, 0x1F, 0x14, 0x16, 0x2F, 0x11, 0x2D, 0x15, 0x2C,
    // 0 to 9
    0x0B, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A,
    // ` - = [ ] \ ; ' , . /
    0x29, 0x0C, 0x0D,
    0x1A, 0x1B, 0x2B, 0x27, 0x28, 0x33, 0x34, 0x35,
};

fn charsOf(hkl: w.HKL, out: *layout.Chars) void {
    const no_modifiers: [256]u8 = @splat(0);
    for (scancodes, 0..) |scan, i| {
        const vk = w.MapVirtualKeyExW(scan, w.MAPVK_VSC_TO_VK, hkl);
        if (vk >= 'A' and vk <= 'Z') {
            out[i] = @intCast(vk + ('a' - 'A'));
            continue;
        }
        var buf: [4]u16 = undefined;
        const n = if (vk == 0) 0 else w.ToUnicodeEx(vk, scan, &no_modifiers, &buf, buf.len, w.TOUNICODE_KEEP_STATE, hkl);
        out[i] = if (n == 1) layout.ascii(buf[0]) else 0;
    }
}

/// The active layout's characters; false when the system gives no answer.
pub fn current(out: *layout.Chars) bool {
    const thread: w.DWORD = if (w.GetForegroundWindow()) |win| w.GetWindowThreadProcessId(win, null) else 0;
    const hkl = w.GetKeyboardLayout(thread) orelse w.GetKeyboardLayout(0) orelse return false;
    charsOf(hkl, out);
    return true;
}

/// The characters of the layout `klid` ("00000407", German), loaded for the
/// call and unloaded after it unless it was loaded already; false when
/// Windows has no such layout. The tests read named layouts here, so no test
/// changes the layout the athlete types with.
pub fn named(klid: [*:0]const u16, out: *layout.Chars) bool {
    var before: [64]w.HKL = undefined;
    const n: usize = @intCast(@max(0, w.GetKeyboardLayoutList(before.len, &before)));
    const hkl = w.LoadKeyboardLayoutW(klid, w.KLF_NOTELLSHELL) orelse return false;
    charsOf(hkl, out);
    for (before[0..@min(n, before.len)]) |h| {
        if (h == hkl) return true;
    }
    _ = w.UnloadKeyboardLayout(hkl);
    return true;
}

fn expectLayout(klid: []const u8, comptime want: []const u8) !void {
    var id: [9:0]u16 = @splat(0);
    for (klid, 0..) |c, i| id[i] = c;
    var got: layout.Chars = undefined;
    try std.testing.expect(named(&id, &got));
    const text = layout.show(&got);
    try std.testing.expectEqualStrings(want, &text);
}

test "a named Windows layout's characters, key by key in the US order, a character outside ASCII as ." {
    // keys:                       ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789`-=[]\;',./
    try expectLayout("00000409", "abcdefghijklmnopqrstuvwxyz0123456789`-=[]\\;',./");
    // QWERTZ: z and y trade keys; ^ and the acute accent are dead keys
    try expectLayout("00000407", "abcdefghijklmnopqrstuvwxzy0123456789....+#..,.-");
    // AZERTY: a and q, z and w trade keys, m sits beside l, and the digits
    // are shifted
    try expectLayout("0000040C", "qbcdefghijkl,noparstuvzxyw.&.\"'(-._..)=.$*m.;:!");
    try expectLayout("00010409", "axje.uidchtnmbrl'poygk,qf;0123456789`[]/=\\s-wvz");
}

test "a layout whose letters are outside ASCII keeps the Latin letters on its letter keys" {
    var id: [9:0]u16 = @splat(0);
    for ("00000419", 0..) |c, i| id[i] = c;
    var got: layout.Chars = undefined;
    try std.testing.expect(named(&id, &got));
    try std.testing.expectEqualStrings("abcdefghijklmnopqrstuvwxyz", got[0..26]);
}

test "the active layout has an answer" {
    var got: layout.Chars = undefined;
    try std.testing.expect(current(&got));
}
