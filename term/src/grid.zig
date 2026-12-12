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

/// The input modes the program has set, as the header's modes byte.
pub fn modes(terminal: *const vt.Terminal) u8 {
    var m: u8 = 0;
    if (terminal.modes.get(.bracketed_paste)) m |= protocol.Mode.bracketed_paste;
    if (terminal.modes.get(.cursor_keys)) m |= protocol.Mode.cursor_keys;
    return m;
}

/// The screen the render state last took, under the caller's lock on the
/// terminal. The caller frees the result.
pub fn encode(
    alloc: std.mem.Allocator,
    render: *vt.RenderState,
    terminal: *vt.Terminal,
    child: ChildState,
    generation: u32,
) ![]u8 {
    try render.update(alloc, terminal);
    const r = render;
    const cols: usize = r.cols;
    const rows: usize = r.rows;
    const out = try alloc.alloc(u8, protocol.header_len + cols * rows * protocol.cell_len);
    @memset(out[0..protocol.header_len], 0);
    std.mem.writeInt(u16, out[0..2], @intCast(cols), .little);
    std.mem.writeInt(u16, out[2..4], @intCast(rows), .little);
    std.mem.writeInt(u16, out[4..6], @intCast(r.cursor.active.x), .little);
    std.mem.writeInt(u16, out[6..8], @intCast(r.cursor.active.y), .little);
    out[8] = @backingInt(child.state);
    out[9] = @intFromBool(r.screen == .alternate);
    out[10] = @intFromBool(r.cursor.visible);
    out[11] = modes(terminal);
    std.mem.writeInt(u32, out[12..16], generation, .little);
    std.mem.writeInt(i32, out[16..20], child.code, .little);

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
        return .{ .terminal = try vt.Terminal.init(vt.TinyIo.init.io(), std.testing.allocator, .{ .cols = cols, .rows = rows }) };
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
        return encode(std.testing.allocator, &self.render, &self.terminal, .{}, 7);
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
    const before = try f.grid();
    defer std.testing.allocator.free(before);
    try std.testing.expectEqual(@as(u8, 0), before[11]);
    f.feed("\x1b[?2004h");
    const paste = try f.grid();
    defer std.testing.allocator.free(paste);
    try std.testing.expectEqual(protocol.Mode.bracketed_paste, paste[11]);
    f.feed("\x1b[?1h");
    const both = try f.grid();
    defer std.testing.allocator.free(both);
    try std.testing.expectEqual(protocol.Mode.bracketed_paste | protocol.Mode.cursor_keys, both[11]);
    f.feed("\x1b[?2004l\x1b[?1l");
    const off = try f.grid();
    defer std.testing.allocator.free(off);
    try std.testing.expectEqual(@as(u8, 0), off[11]);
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
