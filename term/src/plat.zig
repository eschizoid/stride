//! The one place stride-term picks its system: `posix.zig` (forkpty) on
//! macOS and Linux, `windows.zig` (ConPTY) on Windows. Both define the same
//! names and `main.zig` calls only those, so no other file of the helper
//! asks which system it runs on (tools/platform-check.sh).
const builtin = @import("builtin");

comptime {
    switch (builtin.os.tag) {
        .macos, .linux, .windows => {},
        else => @compileError("stride-term runs on macOS, Linux and Windows"),
    }
}

pub const system = if (builtin.os.tag == .windows) @import("windows.zig") else @import("posix.zig");
