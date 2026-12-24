//! The stream that feeds the helper's terminal: libghostty-vt's own parser
//! and handler, with every action passed on as the stream made it, except
//! that where the system file asks (`split_wide_runs`), a run of printable
//! characters is handed over in pieces that never hold two wide characters
//! side by side. A run cut that way prints the same cells: the terminal
//! prints a run one codepoint after another, and a cut only starts a new
//! run where the last one ended.
const ghostty = @import("ghostty-vt");
const plat = @import("plat.zig").system;

const Action = ghostty.StreamAction;

pub const Handler = struct {
    inner: ghostty.TerminalStream.Handler,

    pub fn vt(self: *Handler, comptime action: Action.Tag, value: Action.Value(action)) void {
        if (comptime plat.split_wide_runs and action == .print_slice) {
            const cps = value.cps;
            var start: usize = 0;
            for (1..cps.len) |i| {
                if (wide(cps[i - 1]) and wide(cps[i])) {
                    self.inner.vt(.print_slice, .{ .cps = cps[start..i] });
                    start = i;
                }
            }
            self.inner.vt(.print_slice, .{ .cps = cps[start..] });
            return;
        }
        self.inner.vt(action, value);
    }

    /// Printable ASCII is all one cell wide, so its runs pass whole.
    pub fn vtPrintAscii(self: *Handler, bytes: []const u8) void {
        self.inner.vtPrintAscii(bytes);
    }

    pub fn deinit(self: *Handler) void {
        self.inner.deinit();
    }
};

/// Below U+1100 no character is wide, so the common case asks no table.
fn wide(cp: u32) bool {
    return cp >= 0x1100 and ghostty.unicode.codepointWidth(@intCast(cp)) == 2;
}

pub const Stream = ghostty.Stream(Handler);

/// The stream for a terminal, its answers to the program unset.
pub fn stream(terminal: *ghostty.Terminal) Stream {
    return .init(.{ .allocator = terminal.gpa(), .handler = .{ .inner = terminal.vtHandler() } });
}
