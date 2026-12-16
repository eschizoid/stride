//! The program the driver runs on the helper's terminal on Windows, where
//! the scripts it gives /bin/sh on macOS and Linux have no shell to run
//! in. Each mode does what one of those scripts does, through the console
//! the pseudoconsole gives it:
//!
//!   probe sleep          read the console until it closes, echoing typing
//!   probe pid <file>     write its pid to <file>, then as sleep
//!   probe talk           print a coloured line, echo one typed line back,
//!                        then, after a second line, print `<rows> <cols>`
//!   probe query          ask the terminal for the cursor position and
//!                        print the reply, its ESC shown as E
//!   probe env            print TERM, COLORTERM and the helper's two
//!                        variables, each in brackets
//!   probe kitty          print a line holding a Kitty graphics image
//!   probe lines          print `line 1` to `line 30`, one to a line
//!   probe tree <file>    start `probe hold` with no console, as an agent
//!                        starts node, write its pid to <file>, then as sleep
//!   probe hold           wait for ever, holding no console
//!   probe window <path> <program> [args...]
//!                        stand in for the window: run the program to
//!                        completion, write its standard output and error
//!                        to <path>.out and <path>.err and then its exit
//!                        code to <path>.status, then wait for a minute,
//!                        or until it is ended
const std = @import("std");
const w = @import("win32");
const cmdline = @import("cmdline");

/// A one-pixel RGB image in the Kitty graphics protocol between two
/// brackets; the driver's POSIX script prints the same bytes.
const kitty_line = "img:[\x1b_Ga=T,f=24,s=1,v=1,q=2;AAAA\x1b\\]\r\n";

fn out(bytes: []const u8) void {
    const h = w.GetStdHandle(w.STD_OUTPUT_HANDLE) orelse return;
    w.writeAll(h, bytes);
}

fn input() w.HANDLE {
    return w.GetStdHandle(w.STD_INPUT_HANDLE) orelse w.ExitProcess(2);
}

/// One line of cooked console input without its line ending; the console
/// echoes it as it is typed.
fn readLine(buf: []u8) []const u8 {
    var len: usize = 0;
    while (len < buf.len) {
        var got: w.DWORD = 0;
        if (w.ReadFile(input(), buf[len..].ptr, @intCast(buf.len - len), &got, null) == 0 or got == 0) w.ExitProcess(0);
        len += got;
        if (std.mem.indexOfScalar(u8, buf[0..len], '\n')) |nl| return std.mem.trimEnd(u8, buf[0..nl], "\r");
    }
    return buf[0..len];
}

/// Reads until the console closes, which ends this process with it.
fn sleepOnInput() noreturn {
    var buf: [256]u8 = undefined;
    while (true) _ = readLine(&buf);
}

fn env(name: []const u8, buf: []u8) []const u8 {
    var wname: [64]u16 = undefined;
    for (name, 0..) |c, i| wname[i] = c;
    wname[name.len] = 0;
    var value: [256]u16 = undefined;
    const n = w.GetEnvironmentVariableW(wname[0..name.len :0], &value, value.len);
    const len = @min(n, buf.len, value.len);
    for (0..len) |i| buf[i] = if (value[i] < 0x80) @intCast(value[i]) else '?';
    return buf[0..len];
}

fn readAll(a: std.mem.Allocator, h: w.HANDLE) []u8 {
    var list: std.ArrayList(u8) = .empty;
    var buf: [4096]u8 = undefined;
    while (true) {
        var got: w.DWORD = 0;
        if (w.ReadFile(h, &buf, buf.len, &got, null) == 0 or got == 0) break;
        list.appendSlice(a, buf[0..got]) catch w.ExitProcess(2);
    }
    return list.items;
}

/// Writes `bytes` to `path`, through a file beside it renamed into place,
/// so a reader sees all of it or none.
fn writeWhole(a: std.mem.Allocator, path: []const u8, bytes: []const u8) void {
    const tmp = std.fmt.allocPrint(a, "{s}.tmp", .{path}) catch w.ExitProcess(2);
    const wtmp = w.wide(a, tmp) catch w.ExitProcess(2);
    const wpath = w.wide(a, path) catch w.ExitProcess(2);
    const h = w.CreateFileW(wtmp, w.GENERIC_WRITE, 0, null, w.CREATE_NEW, w.FILE_ATTRIBUTE_NORMAL, null);
    if (h == w.invalid_handle) w.ExitProcess(3);
    w.writeAll(h, bytes);
    _ = w.CloseHandle(h);
    if (w.MoveFileExW(wtmp, wpath, w.MOVEFILE_REPLACE_EXISTING) == 0) w.ExitProcess(3);
}

/// The `window` mode: the program runs as this process's child, with its
/// two output streams on pipes this process reads to their end.
fn standIn(a: std.mem.Allocator, base: []const u8, program: []const []const u8) noreturn {
    const inheritable: w.SECURITY_ATTRIBUTES = .{ .bInheritHandle = 1 };
    var out_r: w.HANDLE = undefined;
    var out_w: w.HANDLE = undefined;
    var err_r: w.HANDLE = undefined;
    var err_w: w.HANDLE = undefined;
    if (w.CreatePipe(&out_r, &out_w, &inheritable, 0) == 0) w.ExitProcess(3);
    if (w.CreatePipe(&err_r, &err_w, &inheritable, 0) == 0) w.ExitProcess(3);
    _ = w.SetHandleInformation(out_r, w.HANDLE_FLAG_INHERIT, 0);
    _ = w.SetHandleInformation(err_r, w.HANDLE_FLAG_INHERIT, 0);
    const line = cmdline.join(a, program) catch w.ExitProcess(2);
    const wline = w.wide(a, line) catch w.ExitProcess(2);
    var si: w.STARTUPINFOW = .{ .cb = @sizeOf(w.STARTUPINFOW), .dwFlags = w.STARTF_USESTDHANDLES, .hStdOutput = out_w, .hStdError = err_w };
    var pi: w.PROCESS_INFORMATION = undefined;
    // This process has no console, so the program is given one that draws
    // no window.
    const started = w.CreateProcessW(null, wline, null, null, 1, w.CREATE_NO_WINDOW, null, null, &si, &pi);
    _ = w.CloseHandle(out_w);
    _ = w.CloseHandle(err_w);
    if (started == 0) w.ExitProcess(3);
    _ = w.CloseHandle(pi.hThread);
    const out_bytes = readAll(a, out_r);
    const err_bytes = readAll(a, err_r);
    _ = w.WaitForSingleObject(pi.hProcess, w.INFINITE);
    var code: w.DWORD = 0;
    _ = w.GetExitCodeProcess(pi.hProcess, &code);
    var text: [16]u8 = undefined;
    writeWhole(a, std.fmt.allocPrint(a, "{s}.out", .{base}) catch w.ExitProcess(2), out_bytes);
    writeWhole(a, std.fmt.allocPrint(a, "{s}.err", .{base}) catch w.ExitProcess(2), err_bytes);
    writeWhole(a, std.fmt.allocPrint(a, "{s}.status", .{base}) catch w.ExitProcess(2), std.fmt.bufPrint(&text, "{d}", .{@as(u8, @truncate(code))}) catch unreachable);
    w.Sleep(60_000);
    w.ExitProcess(0);
}

pub fn main(init: std.process.Init.Minimal) void {
    const args = init.args.toSlice(std.heap.page_allocator) catch w.ExitProcess(2);
    if (args.len < 2) w.ExitProcess(2);
    const mode = args[1];
    if (std.mem.eql(u8, mode, "window") and args.len >= 4) {
        const program = std.heap.page_allocator.alloc([]const u8, args.len - 3) catch w.ExitProcess(2);
        for (args[3..], program) |arg, *slot| slot.* = arg;
        standIn(std.heap.page_allocator, args[2], program);
    }

    // Escape sequences are the console's to interpret only when asked.
    if (w.GetStdHandle(w.STD_OUTPUT_HANDLE)) |h| {
        var m: w.DWORD = 0;
        if (w.GetConsoleMode(h, &m) != 0) _ = w.SetConsoleMode(h, m | w.ENABLE_PROCESSED_OUTPUT | w.ENABLE_VIRTUAL_TERMINAL_PROCESSING);
    }

    var text: [512]u8 = undefined;
    if (std.mem.eql(u8, mode, "sleep")) sleepOnInput();
    if (std.mem.eql(u8, mode, "pid") and args.len == 3) {
        const path = w.wide(std.heap.page_allocator, args[2]) catch w.ExitProcess(2);
        const h = w.CreateFileW(path, w.GENERIC_WRITE, 0, null, w.CREATE_NEW, w.FILE_ATTRIBUTE_NORMAL, null);
        if (h == w.invalid_handle) w.ExitProcess(3);
        w.writeAll(h, std.fmt.bufPrint(&text, "{d}\n", .{w.GetCurrentProcessId()}) catch unreachable);
        _ = w.CloseHandle(h);
        sleepOnInput();
    }
    if (std.mem.eql(u8, mode, "hold")) w.Sleep(w.INFINITE);
    if (std.mem.eql(u8, mode, "tree") and args.len == 3) {
        var self: [32768]u16 = undefined;
        const n = w.GetModuleFileNameW(null, &self, self.len);
        if (n == 0 or n >= self.len) w.ExitProcess(3);
        self[n] = 0;
        const line = w.wide(std.heap.page_allocator, "probe hold") catch w.ExitProcess(2);
        var si: w.STARTUPINFOW = .{ .cb = @sizeOf(w.STARTUPINFOW) };
        var pi: w.PROCESS_INFORMATION = undefined;
        if (w.CreateProcessW(self[0..n :0], line, null, null, 0, w.DETACHED_PROCESS, null, null, &si, &pi) == 0) w.ExitProcess(3);
        _ = w.CloseHandle(pi.hThread);
        _ = w.CloseHandle(pi.hProcess);
        const path = w.wide(std.heap.page_allocator, args[2]) catch w.ExitProcess(2);
        const h = w.CreateFileW(path, w.GENERIC_WRITE, 0, null, w.CREATE_NEW, w.FILE_ATTRIBUTE_NORMAL, null);
        if (h == w.invalid_handle) w.ExitProcess(3);
        w.writeAll(h, std.fmt.bufPrint(&text, "{d}\n", .{pi.dwProcessId}) catch unreachable);
        _ = w.CloseHandle(h);
        sleepOnInput();
    }
    if (std.mem.eql(u8, mode, "talk")) {
        out("hello \x1b[31mred\x1b[0m\r\n");
        var line: [256]u8 = undefined;
        const got = readLine(&line);
        out(std.fmt.bufPrint(&text, "got:{s}\r\n", .{got}) catch unreachable);
        _ = readLine(&line);
        var info: w.CONSOLE_SCREEN_BUFFER_INFO = undefined;
        const h = w.GetStdHandle(w.STD_OUTPUT_HANDLE) orelse w.ExitProcess(2);
        if (w.GetConsoleScreenBufferInfo(h, &info) == 0) w.ExitProcess(3);
        const rows = @as(i32, info.srWindow.Bottom) - info.srWindow.Top + 1;
        const cols = @as(i32, info.srWindow.Right) - info.srWindow.Left + 1;
        out(std.fmt.bufPrint(&text, "{d} {d}\r\n", .{ rows, cols }) catch unreachable);
        sleepOnInput();
    }
    if (std.mem.eql(u8, mode, "query")) {
        // Raw input with escape sequences passed through, as `stty raw
        // -echo` gives a program on macOS and Linux.
        _ = w.SetConsoleMode(input(), w.ENABLE_VIRTUAL_TERMINAL_INPUT);
        out("\x1b[6n");
        var reply: [6]u8 = undefined;
        const n = w.readFull(input(), &reply);
        for (reply[0..n]) |*c| {
            if (c.* == 0x1b) c.* = 'E';
        }
        _ = w.SetConsoleMode(input(), w.ENABLE_PROCESSED_INPUT | w.ENABLE_LINE_INPUT | w.ENABLE_ECHO_INPUT);
        out(std.fmt.bufPrint(&text, "reply:{s}\r\n", .{reply[0..n]}) catch unreachable);
        sleepOnInput();
    }
    if (std.mem.eql(u8, mode, "lines")) {
        var i: usize = 1;
        while (i <= 30) : (i += 1) out(std.fmt.bufPrint(&text, "line {d}\r\n", .{i}) catch unreachable);
        sleepOnInput();
    }
    if (std.mem.eql(u8, mode, "kitty")) {
        out(kitty_line);
        sleepOnInput();
    }
    if (std.mem.eql(u8, mode, "env")) {
        var a: [64]u8 = undefined;
        var b: [64]u8 = undefined;
        var c: [64]u8 = undefined;
        var d: [64]u8 = undefined;
        out(std.fmt.bufPrint(&text, "env:[{s}][{s}][{s}][{s}]\r\n", .{ env("TERM", &a), env("COLORTERM", &b), env("STRIDE_TERM_TOKEN", &c), env("STRIDE_TERM_IDLE_MS", &d) }) catch unreachable);
        sleepOnInput();
    }
    w.ExitProcess(2);
}
