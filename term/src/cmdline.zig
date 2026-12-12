//! A program line as the one command-line string Windows passes a new
//! process. Windows has no argument vector: CreateProcessW takes a single
//! string, and each program splits it again, by the C runtime's rules,
//! which CommandLineToArgvW shares. Pure, so it is tested on every system.
const std = @import("std");

pub const Error = error{ EmptyProgram, QuoteInProgram, OutOfMemory };

/// The command line whose split is `argv`, UTF-8 as given. The program
/// name is split by CreateProcessW's own rule, which knows quotes but not
/// backslash escapes, so it is quoted when it holds a space or a tab and
/// may not hold a quote. Every later argument is quoted when it is empty
/// or holds a space, a tab, a newline or a quote; inside quotes a run of
/// backslashes is doubled where a quote or the closing quote follows it,
/// and a quote is preceded by one more backslash.
pub fn join(alloc: std.mem.Allocator, argv: []const []const u8) Error![]u8 {
    if (argv.len == 0 or argv[0].len == 0) return error.EmptyProgram;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);

    const program = argv[0];
    if (std.mem.indexOfScalar(u8, program, '"') != null) return error.QuoteInProgram;
    if (std.mem.indexOfAny(u8, program, " \t") != null) {
        try out.append(alloc, '"');
        try out.appendSlice(alloc, program);
        try out.append(alloc, '"');
    } else {
        try out.appendSlice(alloc, program);
    }

    for (argv[1..]) |arg| {
        try out.append(alloc, ' ');
        if (arg.len > 0 and std.mem.indexOfAny(u8, arg, " \t\n\x0b\"") == null) {
            try out.appendSlice(alloc, arg);
            continue;
        }
        try out.append(alloc, '"');
        var backslashes: usize = 0;
        for (arg) |c| {
            if (c == '\\') {
                backslashes += 1;
                continue;
            }
            if (c == '"') {
                try out.appendNTimes(alloc, '\\', backslashes * 2 + 1);
            } else {
                try out.appendNTimes(alloc, '\\', backslashes);
            }
            backslashes = 0;
            try out.append(alloc, c);
        }
        try out.appendNTimes(alloc, '\\', backslashes * 2);
        try out.append(alloc, '"');
    }
    return out.toOwnedSlice(alloc);
}

/// Splits a command line by the C runtime's rules, the reader `join` is
/// written for; arguments after the program name only.
fn split(alloc: std.mem.Allocator, line: []const u8) !std.ArrayList([]u8) {
    var args: std.ArrayList([]u8) = .empty;
    var i: usize = 0;
    // The program name: up to the first space or tab outside quotes.
    var quoted = false;
    while (i < line.len) : (i += 1) {
        if (line[i] == '"') quoted = !quoted else if (!quoted and (line[i] == ' ' or line[i] == '\t')) break;
    }
    while (true) {
        while (i < line.len and (line[i] == ' ' or line[i] == '\t')) i += 1;
        if (i == line.len) break;
        var arg: std.ArrayList(u8) = .empty;
        quoted = false;
        while (i < line.len) {
            var backslashes: usize = 0;
            while (i < line.len and line[i] == '\\') : (i += 1) backslashes += 1;
            if (i < line.len and line[i] == '"') {
                try arg.appendNTimes(alloc, '\\', backslashes / 2);
                if (backslashes % 2 == 1) {
                    try arg.append(alloc, '"');
                } else {
                    quoted = !quoted;
                }
                i += 1;
                continue;
            }
            try arg.appendNTimes(alloc, '\\', backslashes);
            if (i == line.len) break;
            if (!quoted and (line[i] == ' ' or line[i] == '\t')) break;
            try arg.append(alloc, line[i]);
            i += 1;
        }
        try args.append(alloc, try arg.toOwnedSlice(alloc));
    }
    return args;
}

fn expectRoundTrip(argv: []const []const u8) !void {
    const alloc = std.testing.allocator;
    const line = try join(alloc, argv);
    defer alloc.free(line);
    var back = try split(alloc, line);
    defer {
        for (back.items) |a| alloc.free(a);
        back.deinit(alloc);
    }
    try std.testing.expectEqual(argv.len - 1, back.items.len);
    for (argv[1..], back.items) |want, got| try std.testing.expectEqualStrings(want, got);
}

test "a command line splits back into the arguments it was joined from" {
    try expectRoundTrip(&.{ "powershell", "-NoProfile", "-Command", "Write-Host 'a b'" });
    try expectRoundTrip(&.{ "p", "", "a\"b", "ends\\", "\\\\server\\share", "back\\\"quote", "two\\\\", "tab\there", "line\nbreak" });
    try expectRoundTrip(&.{ "C:\\Program Files\\x\\p.exe", "C:\\Users\\A B\\.stride\\coach", "You are my coach. Run `stride doctor --json`." });
}

test "a plain argument is written as it is, and others are quoted" {
    const alloc = std.testing.allocator;
    const line = try join(alloc, &.{ "C:\\Program Files\\p.exe", "plain", "", "a b", "q\"", "d\\" });
    defer alloc.free(line);
    try std.testing.expectEqualStrings("\"C:\\Program Files\\p.exe\" plain \"\" \"a b\" \"q\\\"\" d\\", line);
}

test "a program name with a quote, or none, has no command line" {
    try std.testing.expectError(error.QuoteInProgram, join(std.testing.allocator, &.{"a\"b"}));
    try std.testing.expectError(error.EmptyProgram, join(std.testing.allocator, &.{""}));
}
