//! What every system's layout reader shares: the keys it reads, in
//! `protocol.layout_keys`'s order, and how a character becomes the byte the
//! grid's header carries for its key.
const std = @import("std");
const protocol = @import("protocol.zig");

pub const keys = protocol.layout_keys;

pub const Chars = [keys.len]u8;

/// The byte the header carries for a key that types `c`: the character
/// when it is printable ASCII, and 0 for any other, which the window reads
/// as the key's US character.
pub fn ascii(c: u32) u8 {
    return if (c > ' ' and c < 0x7f) @intCast(c) else 0;
}

/// A table as text, `.` for a key with no character, for tests to compare.
pub fn show(chars: *const Chars) Chars {
    var out: Chars = undefined;
    for (chars, 0..) |c, i| out[i] = if (c == 0) '.' else c;
    return out;
}

test "a character is its key's byte when it is printable ASCII, and 0 otherwise" {
    try std.testing.expectEqual(@as(u8, 'z'), ascii('z'));
    try std.testing.expectEqual(@as(u8, '/'), ascii('/'));
    try std.testing.expectEqual(@as(u8, 0), ascii(0xFC)); // ü
    try std.testing.expectEqual(@as(u8, 0), ascii(0x0441)); // Cyrillic es
    try std.testing.expectEqual(@as(u8, 0), ascii(' '));
    try std.testing.expectEqual(@as(u8, 0), ascii(0x1B));
}

test "the keys are the US characters of the letters, the digits and the eleven punctuation keys" {
    try std.testing.expectEqual(@as(usize, 26 + 10 + 11), keys.len);
    for (keys) |k| try std.testing.expect(ascii(k) == k);
}
