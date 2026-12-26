//! The active keyboard layout on macOS: the input source HIToolbox names,
//! turned into characters with UCKeyTranslate, the call AppKit makes for a
//! key.
//!
//! CoreFoundation and Carbon are opened at run time, in the helper, rather
//! than linked: the helper is a fork of the launching process with no exec
//! after it, and CoreFoundation refuses to run in a child forked after it
//! was loaded. Opened after the fork, it starts in the helper itself, which
//! may then call it from any thread.
//!
//! The helper has no application and runs no run loop, so the copy of the
//! current input source HIToolbox keeps in the process is not refreshed by
//! the notification a switch of layouts posts. The layout in force is read
//! instead from the preference HIToolbox writes on every switch,
//! `AppleCurrentKeyboardLayoutInputSourceID` in `com.apple.HIToolbox`,
//! after asking the preferences daemon for its latest values. Where that
//! preference is missing, the process's own copy is the answer.
const std = @import("std");
const sys = @import("sys.zig");
const protocol = @import("protocol.zig");
const layout = @import("layout.zig");

/// The macOS virtual key code (`kVK_ANSI_*`, Events.h) of each key in
/// `layout.keys`, in that order: the key's position, as GLFW reads it.
const key_codes = [layout.keys.len]u16{
    // A to Z
    0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E,
    0x2D, 0x1F, 0x23, 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06,
    // 0 to 9
    0x1D, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19,
    // ` - = [ ] \ ; ' , . /
    0x32, 0x1B, 0x18,
    0x21, 0x1E, 0x2A, 0x29, 0x27, 0x2B, 0x2F, 0x2C,
};

const CFTypeRef = ?*const anyopaque;
const CFIndex = isize;
const kCFStringEncodingUTF8: u32 = 0x08000100;
const kUCKeyActionDisplay: u16 = 3;
const kUCKeyTranslateNoDeadKeysMask: u32 = 1;
/// controlKey (Events.h) as UCKeyTranslate takes modifiers, shifted right by 8.
const control_mods: u32 = 0x10;

const Api = struct {
    release: *const fn (CFTypeRef) callconv(.c) void,
    string: *const fn (?*const anyopaque, [*:0]const u8, u32) callconv(.c) CFTypeRef,
    c_string: *const fn (CFTypeRef, [*]u8, CFIndex, u32) callconv(.c) u8,
    type_of: *const fn (CFTypeRef) callconv(.c) usize,
    string_type: *const fn () callconv(.c) usize,
    dictionary: *const fn (?*const anyopaque, [*]const CFTypeRef, [*]const CFTypeRef, CFIndex, ?*const anyopaque, ?*const anyopaque) callconv(.c) CFTypeRef,
    count: *const fn (CFTypeRef) callconv(.c) CFIndex,
    at: *const fn (CFTypeRef, CFIndex) callconv(.c) CFTypeRef,
    bytes: *const fn (CFTypeRef) callconv(.c) ?[*]const u8,
    synchronize: *const fn (CFTypeRef) callconv(.c) u8,
    preference: *const fn (CFTypeRef, CFTypeRef) callconv(.c) CFTypeRef,
    key_callbacks: *const anyopaque,
    value_callbacks: *const anyopaque,
    current: *const fn () callconv(.c) CFTypeRef,
    list: *const fn (CFTypeRef, u8) callconv(.c) CFTypeRef,
    property: *const fn (CFTypeRef, CFTypeRef) callconv(.c) CFTypeRef,
    source_id: CFTypeRef,
    layout_data: CFTypeRef,
    kbd_type: *const fn () callconv(.c) u8,
    translate: *const fn ([*]const u8, u16, u16, u32, u32, u32, *u32, usize, *usize, [*]u16) callconv(.c) i32,
    domain: CFTypeRef,
    selected: CFTypeRef,
};

var api: ?Api = null;
var opened = false;
var once: std.c.pthread_mutex_t = .{};

fn symbol(comptime T: type, lib: *anyopaque, name: [*:0]const u8) ?T {
    return @ptrCast(@alignCast(sys.dlsym(lib, name) orelse return null));
}

/// A data symbol: the address dlsym gives holds the value.
fn constant(lib: *anyopaque, name: [*:0]const u8) ?CFTypeRef {
    const p = symbol(*const CFTypeRef, lib, name) orelse return null;
    return p.*;
}

fn open() ?Api {
    const cf = sys.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", sys.RTLD_NOW) orelse return null;
    const carbon = sys.dlopen("/System/Library/Frameworks/Carbon.framework/Carbon", sys.RTLD_NOW) orelse return null;
    var a: Api = .{
        .release = symbol(@FieldType(Api, "release"), cf, "CFRelease") orelse return null,
        .string = symbol(@FieldType(Api, "string"), cf, "CFStringCreateWithCString") orelse return null,
        .c_string = symbol(@FieldType(Api, "c_string"), cf, "CFStringGetCString") orelse return null,
        .type_of = symbol(@FieldType(Api, "type_of"), cf, "CFGetTypeID") orelse return null,
        .string_type = symbol(@FieldType(Api, "string_type"), cf, "CFStringGetTypeID") orelse return null,
        .dictionary = symbol(@FieldType(Api, "dictionary"), cf, "CFDictionaryCreate") orelse return null,
        .count = symbol(@FieldType(Api, "count"), cf, "CFArrayGetCount") orelse return null,
        .at = symbol(@FieldType(Api, "at"), cf, "CFArrayGetValueAtIndex") orelse return null,
        .bytes = symbol(@FieldType(Api, "bytes"), cf, "CFDataGetBytePtr") orelse return null,
        .synchronize = symbol(@FieldType(Api, "synchronize"), cf, "CFPreferencesAppSynchronize") orelse return null,
        .preference = symbol(@FieldType(Api, "preference"), cf, "CFPreferencesCopyAppValue") orelse return null,
        .key_callbacks = sys.dlsym(cf, "kCFTypeDictionaryKeyCallBacks") orelse return null,
        .value_callbacks = sys.dlsym(cf, "kCFTypeDictionaryValueCallBacks") orelse return null,
        .current = symbol(@FieldType(Api, "current"), carbon, "TISCopyCurrentKeyboardLayoutInputSource") orelse return null,
        .list = symbol(@FieldType(Api, "list"), carbon, "TISCreateInputSourceList") orelse return null,
        .property = symbol(@FieldType(Api, "property"), carbon, "TISGetInputSourceProperty") orelse return null,
        .source_id = constant(carbon, "kTISPropertyInputSourceID") orelse return null,
        .layout_data = constant(carbon, "kTISPropertyUnicodeKeyLayoutData") orelse return null,
        .kbd_type = symbol(@FieldType(Api, "kbd_type"), carbon, "LMGetKbdType") orelse return null,
        .translate = symbol(@FieldType(Api, "translate"), carbon, "UCKeyTranslate") orelse return null,
        .domain = null,
        .selected = null,
    };
    // Made once and kept for the helper's life.
    a.domain = a.string(null, "com.apple.HIToolbox", kCFStringEncodingUTF8) orelse return null;
    a.selected = a.string(null, "AppleCurrentKeyboardLayoutInputSourceID", kCFStringEncodingUTF8) orelse return null;
    return a;
}

/// The calls, opened on first use; null where the system lacks one.
fn calls() ?Api {
    _ = std.c.pthread_mutex_lock(&once);
    defer _ = std.c.pthread_mutex_unlock(&once);
    if (!opened) {
        api = open();
        opened = true;
    }
    return api;
}

/// The characters the input source types on each key, unshifted; false
/// when it carries no Unicode layout (an input method in place of a
/// keyboard layout). A key that types an ASCII letter is that letter. A
/// letter key that types anything else, while the layout gives it a
/// letter's control code (1 to 26) under Control, is its US letter, as
/// Terminal.app sends a chord there, so layouts whose letters are outside
/// ASCII keep the Latin letters on their letter keys, even one that types
/// an ASCII mark without a modifier (Hebrew's q key types /). It is the US
/// letter, not the code's own: a Control layer may name another key's
/// letter (Hebrew-PC's trades a and s), and Ctrl+S would stop the
/// terminal's output. Where another key of the layout types that US letter,
/// the key keeps its own character, or names none (`protocol.layout_none`),
/// so no letter is on two keys.
fn translateSource(a: Api, source: CFTypeRef, out: *layout.Chars) bool {
    const data = a.property(source, a.layout_data) orelse return false;
    const table = a.bytes(data) orelse return false;
    const kind = a.kbd_type();
    var plain: [layout.keys.len]u32 = undefined;
    var typed_letter: [26]bool = @splat(false);
    for (key_codes, 0..) |code, i| {
        plain[i] = typed(a, table, code, 0, kind);
        if (plain[i] >= 'a' and plain[i] <= 'z') typed_letter[plain[i] - 'a'] = true;
    }
    for (key_codes, 0..) |code, i| {
        const p = plain[i];
        const control = typed(a, table, code, control_mods, kind);
        const us = std.ascii.toLower(layout.keys[i]);
        out[i] = if (p >= 'a' and p <= 'z')
            @intCast(p)
        else if (i < 26 and control >= 1 and control <= 26 and !typed_letter[us - 'a'])
            us
        else if (layout.ascii(p) != 0)
            layout.ascii(p)
        else if (i < 26 and typed_letter[us - 'a'])
            protocol.layout_none
        else
            0;
    }
    return true;
}

/// What the key types with `mods` held (Carbon's modifier bits shifted
/// right by 8), one UTF-16 unit, or 0 when it types none or more than one.
fn typed(a: Api, table: [*]const u8, code: u16, mods: u32, kind: u8) u32 {
    var dead: u32 = 0;
    var chars: [4]u16 = undefined;
    var n: usize = 0;
    const status = a.translate(table, code, kUCKeyActionDisplay, mods, kind, kUCKeyTranslateNoDeadKeysMask, &dead, chars.len, &n, &chars);
    return if (status == 0 and n == 1) chars[0] else 0;
}

fn namedWith(a: Api, name: CFTypeRef, out: *layout.Chars) bool {
    const keys = [_]CFTypeRef{a.source_id};
    const values = [_]CFTypeRef{name};
    const filter = a.dictionary(null, &keys, &values, 1, a.key_callbacks, a.value_callbacks) orelse return false;
    defer a.release(filter);
    const found = a.list(filter, 1) orelse return false;
    defer a.release(found);
    if (a.count(found) < 1) return false;
    return translateSource(a, a.at(found, 0), out);
}

/// The characters of the installed layout `id` (`com.apple.keylayout.German`),
/// whether or not the athlete has enabled it; false when there is no such
/// layout. The tests read named layouts here, so no test changes the
/// athlete's own.
pub fn named(id: [*:0]const u8, out: *layout.Chars) bool {
    const a = calls() orelse return false;
    const name = a.string(null, id, kCFStringEncodingUTF8) orelse return false;
    defer a.release(name);
    return namedWith(a, name, out);
}

/// The input source the athlete last switched to, as HIToolbox's
/// preference names it, written into `buf` with a NUL after it; null when
/// it names none.
fn selectedId(a: Api, buf: []u8) ?[]const u8 {
    _ = a.synchronize(a.domain);
    const value = a.preference(a.selected, a.domain) orelse return null;
    defer a.release(value);
    if (a.type_of(value) != a.string_type()) return null;
    if (a.c_string(value, buf.ptr, @intCast(buf.len), kCFStringEncodingUTF8) == 0) return null;
    return std.mem.sliceTo(buf, 0);
}

/// The last layout read, by its id, so a read that finds the same id
/// translates nothing. Only the helper's layout watch reads the current
/// layout, from one thread.
var last_id: [256]u8 = @splat(0);
var last_len: usize = 0;
var last_chars: layout.Chars = @splat(0);

/// The active layout's characters; false when the system gives no answer.
pub fn current(out: *layout.Chars) bool {
    const a = calls() orelse return false;
    var buf: [256]u8 = @splat(0);
    if (selectedId(a, &buf)) |id| {
        if (last_len > 0 and std.mem.eql(u8, id, last_id[0..last_len])) {
            out.* = last_chars;
            return true;
        }
        const name = a.string(null, @ptrCast(&buf), kCFStringEncodingUTF8) orelse return false;
        defer a.release(name);
        if (namedWith(a, name, out)) {
            @memcpy(last_id[0..id.len], id);
            last_len = id.len;
            last_chars = out.*;
            return true;
        }
    }
    const source = a.current() orelse return false;
    defer a.release(source);
    return translateSource(a, source, out);
}

fn expectLayout(id: [*:0]const u8, comptime want: []const u8) !void {
    var got: layout.Chars = undefined;
    try std.testing.expect(named(id, &got));
    const text = layout.show(&got);
    try std.testing.expectEqualStrings(want, &text);
}

test "a named macOS layout's characters, key by key in the US order, a character outside ASCII as ." {
    // keys:                                          ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789`-=[]\;',./
    try expectLayout("com.apple.keylayout.US", "abcdefghijklmnopqrstuvwxyz0123456789`-=[]\\;',./");
    // QWERTZ: z and y trade keys
    try expectLayout("com.apple.keylayout.German", "abcdefghijklmnopqrstuvwxzy0123456789<...+#..,.-");
    // AZERTY: a and q, z and w trade keys, m sits beside l, and the digits
    // are shifted
    try expectLayout("com.apple.keylayout.French", "qbcdefghijkl,noparstuvzxyw.&.\"'(..!.<)-^$`m.;:=");
    try expectLayout("com.apple.keylayout.Dvorak", "axje.uidchtnmbrl'poygk,qf;0123456789`[]/=\\s-wvz");
    // letters outside ASCII: the letter keys are the Latin letters macOS
    // gives their Control layer, including the keys that type an ASCII mark
    try expectLayout("com.apple.keylayout.Russian", "abcdefghijklmnopqrstuvwxyz0123456789]-=......./");
    try expectLayout("com.apple.keylayout.Hebrew", "abcdefghijklmnopqrstuvwxyz0123456789;-=][..,...");
    try expectLayout("com.apple.keylayout.Greek", "abcdefghijklmnopqrstuvwxyz0123456789`-=[]\\.',./");
    // Hebrew-PC's Control layer trades a and s; the keys keep their US letters
    try expectLayout("com.apple.keylayout.Hebrew-PC", "abcdefghijklmnopqrstuvwxyz0123456789\\-=][\\.,...");
}

test "an input source that is not installed gives no answer" {
    var got: layout.Chars = undefined;
    try std.testing.expect(!named("com.apple.keylayout.NoSuchLayout", &got));
}

test "the active layout has an answer, the same on a second read" {
    var got: layout.Chars = undefined;
    try std.testing.expect(current(&got));
    var again: layout.Chars = undefined;
    try std.testing.expect(current(&again));
    try std.testing.expectEqualSlices(u8, &got, &again);
}

// Every layout the system lists, Latin or not: a key that types an ASCII
// letter is that letter, and a letter the reader gives a key that types
// none (its US letter) is on no other key, so no chord moves to a key the
// layout gives another letter.
test "every keyboard layout installed keeps the ASCII letters it types, and gains none a key already types" {
    const a = calls() orelse return error.NoCalls;
    const carbon = sys.dlopen("/System/Library/Frameworks/Carbon.framework/Carbon", sys.RTLD_NOW) orelse return error.NoCarbon;
    const kind_key = constant(carbon, "kTISPropertyInputSourceType") orelse return error.NoSymbol;
    const kind_layout = constant(carbon, "kTISTypeKeyboardLayout") orelse return error.NoSymbol;
    const keys = [_]CFTypeRef{kind_key};
    const values = [_]CFTypeRef{kind_layout};
    const filter = a.dictionary(null, &keys, &values, 1, a.key_callbacks, a.value_callbacks) orelse return error.NoFilter;
    defer a.release(filter);
    const found = a.list(filter, 1) orelse return error.NoList;
    defer a.release(found);
    const n = a.count(found);
    try std.testing.expect(n > 0);
    var i: CFIndex = 0;
    while (i < n) : (i += 1) {
        const source = a.at(found, i);
        var got: layout.Chars = undefined;
        if (!translateSource(a, source, &got)) continue;
        const data = a.property(source, a.layout_data) orelse continue;
        const table = a.bytes(data) orelse continue;
        var plain: [layout.keys.len]u32 = undefined;
        for (key_codes, 0..) |code, k| plain[k] = typed(a, table, code, 0, a.kbd_type());
        for (got, 0..) |c, k| {
            if (plain[k] >= 'a' and plain[k] <= 'z') try std.testing.expectEqual(@as(u8, @intCast(plain[k])), c);
            if (c >= 'a' and c <= 'z' and plain[k] != c) {
                for (got, 0..) |other, j| try std.testing.expect(j == k or other != c);
            }
        }
    }
}
