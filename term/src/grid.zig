//! Encodes the visible screen in the layout `protocol.zig` defines, so the
//! window does index arithmetic and nothing else.
const std = @import("std");
const vt = @import("ghostty-vt");
const protocol = @import("protocol.zig");

pub const ChildState = struct {
    state: protocol.Child = .running,
    /// The exit code, or the signal number, once the child has ended.
    code: i32 = 0,
};

const Colour = protocol.Colour;
const Flag = protocol.Flag;

const Tagged = struct {
    kind: Colour,
    data: [3]u8 = .{ 0, 0, 0 },

    fn put(self: Tagged, out: []u8) void {
        out[0] = @backingInt(self.kind);
        @memcpy(out[1..4], &self.data);
    }
};

fn rgb(c: vt.color.RGB) Tagged {
    return .{ .kind = .rgb, .data = .{ c.r, c.g, c.b } };
}

/// A palette entry: the sixteen ANSI colours stay indices for the window
/// to theme, every other entry is resolved against the terminal's palette,
/// which a program may have changed.
fn paletteEntry(idx: u8, palette: *const vt.color.Palette) Tagged {
    if (idx < 16) return .{ .kind = .palette, .data = .{ idx, 0, 0 } };
    return rgb(palette[idx]);
}

fn styleColour(c: vt.Style.Color, default: Colour, palette: *const vt.color.Palette) Tagged {
    return switch (c.value()) {
        .none => .{ .kind = default },
        .palette => |idx| paletteEntry(idx, palette),
        .rgb => |v| rgb(v),
    };
}

/// The terminal the helper holds, `cols` by `rows`, keeping
/// `protocol.scrollback_lines` rows of scrollback whatever their size.
pub fn options(cols: u16, rows: u16) vt.Terminal.Options {
    return .{ .cols = cols, .rows = rows, .max_scrollback_lines = protocol.scrollback_lines, .max_scrollback_bytes = null };
}

/// The input modes the program has set, as the header's modes byte.
pub fn modes(terminal: *const vt.Terminal) u8 {
    var m: u8 = 0;
    if (terminal.modes.get(.bracketed_paste)) m |= protocol.Mode.bracketed_paste;
    if (terminal.modes.get(.cursor_keys)) m |= protocol.Mode.cursor_keys;
    if (terminal.flags.mouse_event != .none) m |= protocol.Mode.mouse_report;
    if (terminal.flags.mouse_format == .sgr) m |= protocol.Mode.mouse_sgr;
    if (terminal.modes.get(.mouse_alternate_scroll)) m |= protocol.Mode.alternate_scroll;
    return m;
}

/// The screen under the caller's lock on the terminal: the live screen, or
/// with `top` the rows from that scrollback row on (protocol.zig's
/// `/grid`). The terminal's viewport is moved to `top` only while the rows
/// are read, and is back on the live screen when this returns. The caller
/// frees the result.
pub fn encode(
    alloc: std.mem.Allocator,
    render: *vt.RenderState,
    terminal: *vt.Terminal,
    child: ChildState,
    generation: u32,
    top: ?u32,
) ![]u8 {
    if (top) |row| terminal.scrollViewport(.{ .row = row });
    defer if (top != null) terminal.scrollViewport(.bottom);
    try render.update(alloc, terminal);
    const bar = terminal.screens.active.pages.scrollbar();
    const r = render;
    const cols: usize = r.cols;
    const rows: usize = r.rows;
    const out = try alloc.alloc(u8, protocol.header_len + cols * rows * protocol.cell_len);
    @memset(out[0..protocol.header_len], 0);
    std.mem.writeInt(u16, out[0..2], @intCast(cols), .little);
    std.mem.writeInt(u16, out[2..4], @intCast(rows), .little);
    // The cursor is on the live screen; rows read further back may not
    // hold it.
    const cursor = r.cursor.viewport;
    std.mem.writeInt(u16, out[4..6], @intCast(if (cursor) |c| c.x else r.cursor.active.x), .little);
    std.mem.writeInt(u16, out[6..8], @intCast(if (cursor) |c| c.y else r.cursor.active.y), .little);
    out[8] = @backingInt(child.state);
    out[9] = @intFromBool(r.screen == .alternate);
    out[10] = @intFromBool(r.cursor.visible and cursor != null);
    out[11] = modes(terminal);
    std.mem.writeInt(u32, out[12..16], generation, .little);
    std.mem.writeInt(i32, out[16..20], child.code, .little);
    std.mem.writeInt(u32, out[20..24], @intCast(@min(bar.total, std.math.maxInt(u32))), .little);
    std.mem.writeInt(u32, out[24..28], @intCast(@min(bar.offset, std.math.maxInt(u32))), .little);

    // Reverse-screen mode swaps the defaults for every cell.
    const reverse = terminal.modes.get(.reverse_colors);
    const default_fg: Colour = if (reverse) .default_bg else .default_fg;
    const default_bg: Colour = if (reverse) .default_fg else .default_bg;

    const palette = &r.colors.palette;
    const row_cells = r.row_data.items(.cells);
    var at: usize = protocol.header_len;
    for (0..rows) |y| {
        const cells = row_cells[y].slice();
        const raws = cells.items(.raw);
        const styles = cells.items(.style);
        const graphemes = cells.items(.grapheme);
        for (0..cols) |x| {
            const raw = raws[x];
            const style: vt.Style = if (raw.style_id == 0) .{} else styles[x];
            const cp: u32 = switch (raw.content_tag) {
                .codepoint, .codepoint_grapheme => raw.content.codepoint.data,
                else => 0,
            };
            var fg = styleColour(style.fg_color, default_fg, palette);
            // A cell holding only a background colour carries it in its
            // content rather than in a style.
            var bg = switch (raw.content_tag) {
                .bg_color_palette => paletteEntry(raw.content.color_palette.data, palette),
                .bg_color_rgb => rgb(.{ .r = raw.content.color_rgb.r, .g = raw.content.color_rgb.g, .b = raw.content.color_rgb.b }),
                else => styleColour(style.bg_color, default_bg, palette),
            };
            if (style.flags.inverse) std.mem.swap(Tagged, &fg, &bg);
            if (style.flags.invisible) fg = bg;

            var flags: u8 = 0;
            if (style.flags.bold) flags |= Flag.bold;
            if (style.flags.italic) flags |= Flag.italic;
            if (style.flags.underline != .none) flags |= Flag.underline;
            if (style.flags.faint) flags |= Flag.faint;
            if (style.flags.strikethrough) flags |= Flag.strikethrough;
            if (raw.wide == .wide) flags |= Flag.wide;
            if (raw.wide == .spacer_tail or raw.wide == .spacer_head) flags |= Flag.spacer;
            // the code points after the cell's first, which libghostty-vt keeps
            // only for a cell that has them
            if (raw.content_tag == .codepoint_grapheme and std.mem.indexOfScalar(u21, graphemes[x], 0xFE0F) != null) flags |= Flag.emoji;

            std.mem.writeInt(u32, out[at..][0..4], cp, .little);
            fg.put(out[at + 4 .. at + 8]);
            bg.put(out[at + 8 .. at + 12]);
            out[at + 12] = flags;
            at += protocol.cell_len;
        }
    }
    return out;
}

const Fixture = struct {
    terminal: vt.Terminal,
    render: vt.RenderState = .empty,

    fn init(cols: u16, rows: u16) !Fixture {
        return .{ .terminal = try vt.Terminal.init(vt.TinyIo.init.io(), std.testing.allocator, options(cols, rows)) };
    }

    fn deinit(self: *Fixture) void {
        self.render.deinit(std.testing.allocator);
        self.terminal.deinit(std.testing.allocator);
    }

    fn feed(self: *Fixture, bytes: []const u8) void {
        var stream = self.terminal.vtStream();
        defer stream.deinit();
        stream.nextSlice(bytes);
    }

    fn grid(self: *Fixture) ![]u8 {
        return encode(std.testing.allocator, &self.render, &self.terminal, .{}, 7, null);
    }

    fn gridFrom(self: *Fixture, top: u32) ![]u8 {
        return encode(std.testing.allocator, &self.render, &self.terminal, .{}, 7, top);
    }
};

test "the header carries the size, the cursor and the generation" {
    var f = try Fixture.init(12, 3);
    defer f.deinit();
    f.feed("ab\r\ncd");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    try std.testing.expectEqual(protocol.header_len + 12 * 3 * protocol.cell_len, g.len);
    try std.testing.expectEqual(@as(u16, 12), std.mem.readInt(u16, g[0..2], .little));
    try std.testing.expectEqual(@as(u16, 3), std.mem.readInt(u16, g[2..4], .little));
    try std.testing.expectEqual(@as(u16, 2), std.mem.readInt(u16, g[4..6], .little));
    try std.testing.expectEqual(@as(u16, 1), std.mem.readInt(u16, g[6..8], .little));
    try std.testing.expectEqual(@as(u8, 1), g[10]);
    try std.testing.expectEqual(@as(u32, 7), std.mem.readInt(u32, g[12..16], .little));
    try std.testing.expectEqual(@as(u32, 3), std.mem.readInt(u32, g[20..24], .little));
    try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, g[24..28], .little));
    var row: [12]u8 = undefined;
    try std.testing.expectEqualStrings("ab..........", protocol.rowText(&row, g, 0));
    try std.testing.expectEqualStrings("cd..........", protocol.rowText(&row, g, 1));
}

test "the sixteen ANSI colours stay indices and the rest arrive resolved" {
    var f = try Fixture.init(8, 1);
    defer f.deinit();
    f.feed("\x1b[31ma\x1b[38;5;196mb\x1b[38;2;1;2;3mc\x1b[0md");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.palette), 1, 0, 0 }, protocol.Cell.at(g, 0, 0).fg);
    const b = protocol.Cell.at(g, 1, 0).fg;
    try std.testing.expectEqual(@backingInt(Colour.rgb), b[0]);
    try std.testing.expectEqual(f.render.colors.palette[196].r, b[1]);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.rgb), 1, 2, 3 }, protocol.Cell.at(g, 2, 0).fg);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.default_fg), 0, 0, 0 }, protocol.Cell.at(g, 3, 0).fg);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.default_bg), 0, 0, 0 }, protocol.Cell.at(g, 3, 0).bg);
}

test "inverse swaps the two colours, defaults included" {
    var f = try Fixture.init(4, 1);
    defer f.deinit();
    f.feed("\x1b[7;32mx");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    const c = protocol.Cell.at(g, 0, 0);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.default_bg), 0, 0, 0 }, c.fg);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.palette), 2, 0, 0 }, c.bg);
}

test "reverse-screen mode swaps the defaults" {
    var f = try Fixture.init(4, 1);
    defer f.deinit();
    f.feed("\x1b[?5hx");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    const c = protocol.Cell.at(g, 0, 0);
    try std.testing.expectEqual(@backingInt(Colour.default_bg), c.fg[0]);
    try std.testing.expectEqual(@backingInt(Colour.default_fg), c.bg[0]);
}

test "attributes become flags and a wide character marks its spacer" {
    var f = try Fixture.init(8, 1);
    defer f.deinit();
    f.feed("\x1b[1;3;4mA\x1b[0m\x1b[2;9mB\x1b[0m\u{4e2d}");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    try std.testing.expectEqual(Flag.bold | Flag.italic | Flag.underline, protocol.Cell.at(g, 0, 0).flags);
    try std.testing.expectEqual(Flag.faint | Flag.strikethrough, protocol.Cell.at(g, 1, 0).flags);
    try std.testing.expectEqual(@as(u32, 0x4e2d), protocol.Cell.at(g, 2, 0).cp);
    try std.testing.expectEqual(Flag.wide, protocol.Cell.at(g, 2, 0).flags);
    try std.testing.expectEqual(Flag.spacer, protocol.Cell.at(g, 3, 0).flags);
}

test "a cleared cell keeps its background colour" {
    var f = try Fixture.init(4, 1);
    defer f.deinit();
    f.feed("\x1b[44m\x1b[2K\x1b[0m");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    try std.testing.expectEqual([4]u8{ @backingInt(Colour.palette), 4, 0, 0 }, protocol.Cell.at(g, 3, 0).bg);
}

test "the alternate screen is flagged" {
    var f = try Fixture.init(4, 1);
    defer f.deinit();
    f.feed("\x1b[?1049h");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    try std.testing.expectEqual(@as(u8, 1), g[9]);
}

test "the modes byte carries bracketed paste and cursor keys as the program sets them" {
    var f = try Fixture.init(4, 1);
    defer f.deinit();
    const keys = protocol.Mode.bracketed_paste | protocol.Mode.cursor_keys;
    const before = try f.grid();
    defer std.testing.allocator.free(before);
    try std.testing.expectEqual(@as(u8, 0), before[11] & keys);
    f.feed("\x1b[?2004h");
    const paste = try f.grid();
    defer std.testing.allocator.free(paste);
    try std.testing.expectEqual(protocol.Mode.bracketed_paste, paste[11] & keys);
    f.feed("\x1b[?1h");
    const both = try f.grid();
    defer std.testing.allocator.free(both);
    try std.testing.expectEqual(keys, both[11] & keys);
    f.feed("\x1b[?2004l\x1b[?1l");
    const off = try f.grid();
    defer std.testing.allocator.free(off);
    try std.testing.expectEqual(@as(u8, 0), off[11] & keys);
}

test "the modes byte carries mouse reporting, its SGR form and alternate scroll" {
    var f = try Fixture.init(4, 1);
    defer f.deinit();
    const mouse = protocol.Mode.mouse_report | protocol.Mode.mouse_sgr | protocol.Mode.alternate_scroll;
    // alternate scroll is on until a program turns it off
    const before = try f.grid();
    defer std.testing.allocator.free(before);
    try std.testing.expectEqual(protocol.Mode.alternate_scroll, before[11] & mouse);
    f.feed("\x1b[?1000h");
    const x10 = try f.grid();
    defer std.testing.allocator.free(x10);
    try std.testing.expectEqual(protocol.Mode.mouse_report | protocol.Mode.alternate_scroll, x10[11] & mouse);
    f.feed("\x1b[?1006h\x1b[?1007l");
    const sgr = try f.grid();
    defer std.testing.allocator.free(sgr);
    try std.testing.expectEqual(protocol.Mode.mouse_report | protocol.Mode.mouse_sgr, sgr[11] & mouse);
    f.feed("\x1b[?1000l\x1b[?1006l");
    const off = try f.grid();
    defer std.testing.allocator.free(off);
    try std.testing.expectEqual(@as(u8, 0), off[11] & mouse);
}

test "the rows scrolled off the screen are read back from a scrollback row, and the live screen stays" {
    var f = try Fixture.init(4, 3);
    defer f.deinit();
    f.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9");
    var row: [4]u8 = undefined;

    const live = try f.grid();
    defer std.testing.allocator.free(live);
    try std.testing.expectEqual(@as(u32, 9), std.mem.readInt(u32, live[20..24], .little));
    try std.testing.expectEqual(@as(u32, 6), std.mem.readInt(u32, live[24..28], .little));
    try std.testing.expectEqualStrings("7...", protocol.rowText(&row, live, 0));
    try std.testing.expectEqual(@as(u8, 1), live[10]);

    const back = try f.gridFrom(2);
    defer std.testing.allocator.free(back);
    try std.testing.expectEqual(@as(u32, 9), std.mem.readInt(u32, back[20..24], .little));
    try std.testing.expectEqual(@as(u32, 2), std.mem.readInt(u32, back[24..28], .little));
    try std.testing.expectEqualStrings("3...", protocol.rowText(&row, back, 0));
    try std.testing.expectEqualStrings("5...", protocol.rowText(&row, back, 2));
    // the cursor is on the live screen's last row, which these rows do not reach
    try std.testing.expectEqual(@as(u8, 0), back[10]);

    // output after a read further back lands on the live screen
    f.feed("\r\nA");
    const after = try f.grid();
    defer std.testing.allocator.free(after);
    try std.testing.expectEqual(@as(u32, 7), std.mem.readInt(u32, after[24..28], .little));
    try std.testing.expectEqualStrings("A...", protocol.rowText(&row, after, 2));

    // a row past the live screen's first is the live screen
    const past = try f.gridFrom(1000);
    defer std.testing.allocator.free(past);
    try std.testing.expectEqual(@as(u32, 7), std.mem.readInt(u32, past[24..28], .little));
    try std.testing.expectEqualStrings("A...", protocol.rowText(&row, past, 2));
    try std.testing.expectEqual(@as(u8, 1), past[10]);
}

test "the alternate screen keeps no scrollback" {
    var f = try Fixture.init(4, 3);
    defer f.deinit();
    f.feed("1\r\n2\r\n3\r\n4\r\n5\x1b[?1049h");
    const g = try f.gridFrom(0);
    defer std.testing.allocator.free(g);
    try std.testing.expectEqual(@as(u8, 1), g[9]);
    try std.testing.expectEqual(@as(u32, 3), std.mem.readInt(u32, g[20..24], .little));
    try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, g[24..28], .little));
}

test "a Kitty graphics image leaves the text around it as it was" {
    var f = try Fixture.init(12, 2);
    defer f.deinit();
    f.feed("img:[\x1b_Ga=T,f=24,s=1,v=1,q=2;AAAA\x1b\\]");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    var row: [12]u8 = undefined;
    try std.testing.expectEqualStrings("img:[]......", protocol.rowText(&row, g, 0));
}

test "an emoji sequence is one code point per cell, so the text after it sits where the cells say, and U+FE0F after an emoji is flagged" {
    var f = try Fixture.init(16, 8);
    defer f.deinit();
    // a hand and its skin tone, a family joined by U+200D, a flag, a heart
    // and U+FE0F, a keycap, a stopwatch with U+FE0F and one without, each
    // followed by x, and a sun, a mountain and a weight lifter, each with
    // U+FE0F, one cell each, libghostty-vt keeping the selector after the
    // first two only
    f.feed("\u{1F44D}\u{1F3FD}x\r\n\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}x\r\n\u{1F1FA}\u{1F1F8}x\r\n\u{2764}\u{FE0F}x\r\n1\u{FE0F}\u{20E3}x\r\n\u{23F1}\u{FE0F}x\r\n\u{23F1}x\r\n\u{2600}\u{FE0F}\u{26F0}\u{FE0F}\u{1F3CB}\u{FE0F}x");
    const g = try f.grid();
    defer std.testing.allocator.free(g);
    const Want = struct { cp: u32, flags: u8 };
    const rows = [_][]const Want{
        &.{ .{ .cp = 0x1F44D, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 0x1F3FD, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = 0x1F468, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 0x1F469, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 0x1F467, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = 0x1F1FA, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 0x1F1F8, .flags = Flag.wide }, .{ .cp = 0, .flags = Flag.spacer }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = 0x2764, .flags = Flag.emoji }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = '1', .flags = 0 }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = 0x23F1, .flags = Flag.emoji }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = 0x23F1, .flags = 0 }, .{ .cp = 'x', .flags = 0 } },
        &.{ .{ .cp = 0x2600, .flags = Flag.emoji }, .{ .cp = 0x26F0, .flags = Flag.emoji }, .{ .cp = 0x1F3CB, .flags = 0 }, .{ .cp = 'x', .flags = 0 } },
    };
    // every row that differs is printed whole, so one run shows them all
    var differs = false;
    for (rows, 0..) |want, y| {
        const same = for (want, 0..) |w, x| {
            const c = protocol.Cell.at(g, x, y);
            if (c.cp != w.cp or c.flags != w.flags) break false;
        } else true;
        if (same) continue;
        differs = true;
        std.debug.print("row {d} holds", .{y});
        for (0..16) |x| {
            const c = protocol.Cell.at(g, x, y);
            std.debug.print(" {x}/{d}", .{ c.cp, c.flags });
        }
        std.debug.print("\n", .{});
        std.debug.print("row {d} in the terminal's own cells", .{y});
        for (0..16) |x| {
            const at = f.terminal.screens.active.pages.getCell(.{ .active = .{ .x = @intCast(x), .y = @intCast(y) } }) orelse continue;
            const raw = at.cell.*;
            std.debug.print(" {s}:{x}:{s}", .{ @tagName(raw.content_tag), raw.content.codepoint.data, @tagName(raw.wide) });
        }
        std.debug.print(" (row grapheme {})\n", .{f.terminal.screens.active.pages.getCell(.{ .active = .{ .x = 0, .y = @intCast(y) } }).?.row.grapheme});
    }
    if (differs) {
        // the hand and its tone printed one code point at a time, past the
        // stream's batching
        var one = try Fixture.init(16, 1);
        defer one.deinit();
        try one.terminal.print(0x1F44D);
        try one.terminal.print(0x1F3FD);
        try one.terminal.print('x');
        std.debug.print("printed one by one, cursor at {d}:", .{one.terminal.screens.active.cursor.x});
        for (0..6) |x| {
            const at = one.terminal.screens.active.pages.getCell(.{ .active = .{ .x = @intCast(x), .y = 0 } }) orelse continue;
            std.debug.print(" {s}:{x}:{s}", .{ @tagName(at.cell.content_tag), at.cell.content.codepoint.data, @tagName(at.cell.wide) });
        }
        std.debug.print("\n", .{});
        return error.TestUnexpectedResult;
    }
}
