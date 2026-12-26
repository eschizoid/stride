//! The libc calls stride-term makes, declared once with the constants and
//! struct layouts that differ between macOS and Linux. The helper and its
//! driver both import this file, so a layout is stated in one place.
//!
//! Zig's standard library wraps most of these, but its wrappers change
//! between releases; the C library's calls and numbers do not, so the
//! helper names them directly.
const std = @import("std");
const builtin = @import("builtin");

const os = builtin.os.tag;

comptime {
    if (os != .macos and os != .linux) @compileError("sys.zig declares the C library of macOS and Linux; win32.zig declares Windows");
}

pub const fd_t = c_int;
pub const pid_t = c_int;

pub const Winsize = extern struct { row: u16, col: u16, xpixel: u16 = 0, ypixel: u16 = 0 };

/// `struct sockaddr_in`: BSD systems lead with a length byte and a one-byte
/// family; Linux has a two-byte family and no length.
pub const SockAddrIn = switch (os) {
    .macos => extern struct { len: u8 = 16, family: u8 = AF_INET, port: u16, addr: u32, zero: [8]u8 = @splat(0) },
    else => extern struct { family: u16 = AF_INET, port: u16, addr: u32, zero: [8]u8 = @splat(0) },
};

pub const PollFd = extern struct { fd: fd_t, events: i16, revents: i16 = 0 };
pub const Timespec = extern struct { sec: isize, nsec: isize };

pub const AF_INET = 2;
pub const SOCK_STREAM = 1;
pub const SOL_SOCKET: c_int = if (os == .macos) 0xffff else 1;
pub const SO_REUSEADDR: c_int = if (os == .macos) 0x4 else 2;
pub const loopback: u32 = 0x7f000001;
pub const any_address: u32 = 0;
pub const SHUT_RDWR = 2;

pub const O_RDONLY = 0;
pub const O_WRONLY = 1;
pub const O_RDWR = 2;
pub const O_CREAT: c_int = if (os == .macos) 0x200 else 0x40;
pub const O_EXCL: c_int = if (os == .macos) 0x800 else 0x80;
pub const O_TRUNC: c_int = if (os == .macos) 0x400 else 0x200;
pub const O_CLOEXEC: c_int = if (os == .macos) 0x1000000 else 0x80000;

pub const F_SETFD = 2;
pub const FD_CLOEXEC = 1;

pub const POLLIN: i16 = 1;

pub const TIOCSWINSZ: c_ulong = if (os == .macos) 0x80087467 else 0x5414;

pub const CLOCK_MONOTONIC: c_int = if (os == .macos) 6 else 1;

pub const EINTR = 4;
pub const ESRCH = 3;
pub const EADDRINUSE: c_int = if (os == .macos) 48 else 98;
pub const ECONNREFUSED: c_int = if (os == .macos) 61 else 111;

pub const SIGHUP = 1;
pub const SIGKILL = 9;
pub const SIGPIPE = 13;
pub const SIGTERM = 15;
pub const SIGINT = 2;
pub const SIGSTOP: c_int = if (os == .macos) 17 else 19;
/// The signals every system numbers below 32; Linux's real-time signals above
/// them are no program's to inherit.
pub const NSIG_CLASSIC = 32;
pub const SIG_BLOCK: c_int = if (os == .macos) 1 else 0;
pub const SIG_SETMASK: c_int = if (os == .macos) 3 else 2;
/// `sigset_t`: one 32-bit word on macOS; on Linux glibc's 1024 bits, of
/// which the kernel reads and writes only the first 64, one per signal, so
/// the rest of a set read back is whatever the caller left there.
pub const SigSet = if (os == .macos) u32 else [16]u64;
/// One past the highest signal number: 31 signals on macOS, 64 on Linux
/// with the real-time ones.
pub const NSIG_ALL: c_int = if (os == .macos) 32 else 65;
pub const SIG_DFL: usize = 0;
pub const SIG_IGN: usize = 1;

pub const WNOHANG = 1;

pub extern "c" fn forkpty(amaster: *fd_t, name: ?[*]u8, termp: ?*anyopaque, winp: ?*const Winsize) pid_t;
pub extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;
pub extern "c" fn execve(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) c_int;
pub extern "c" fn read(fd: fd_t, buf: [*]u8, n: usize) isize;
pub extern "c" fn write(fd: fd_t, buf: [*]const u8, n: usize) isize;
pub extern "c" fn close(fd: fd_t) c_int;
pub extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
pub extern "c" fn unlink(path: [*:0]const u8) c_int;
pub extern "c" fn rename(from: [*:0]const u8, to: [*:0]const u8) c_int;
pub extern "c" fn fchmod(fd: fd_t, mode: c_uint) c_int;
pub extern "c" fn kill(pid: pid_t, sig: c_int) c_int;
pub extern "c" fn waitpid(pid: pid_t, status: *c_int, options: c_int) pid_t;
pub extern "c" fn fork() pid_t;
pub extern "c" fn setsid() pid_t;
pub extern "c" fn getpid() pid_t;
pub extern "c" fn getppid() pid_t;
pub extern "c" fn dup2(a: fd_t, b: fd_t) c_int;
pub extern "c" fn pipe(fds: *[2]fd_t) c_int;
pub extern "c" fn fcntl(fd: fd_t, cmd: c_int, ...) c_int;
pub extern "c" fn _exit(code: c_int) noreturn;
pub extern "c" fn socket(domain: c_int, kind: c_int, proto: c_int) c_int;
pub extern "c" fn setsockopt(fd: fd_t, level: c_int, name: c_int, value: *const anyopaque, len: u32) c_int;
pub extern "c" fn bind(fd: fd_t, addr: *const SockAddrIn, len: u32) c_int;
pub extern "c" fn listen(fd: fd_t, backlog: c_int) c_int;
pub extern "c" fn accept(fd: fd_t, addr: ?*anyopaque, len: ?*u32) c_int;
pub extern "c" fn connect(fd: fd_t, addr: *const SockAddrIn, len: u32) c_int;
pub extern "c" fn poll(fds: [*]PollFd, n: c_uint, timeout_ms: c_int) c_int;
pub extern "c" fn ioctl(fd: fd_t, req: c_ulong, ...) c_int;
pub extern "c" fn clock_gettime(clock: c_int, ts: *Timespec) c_int;
pub extern "c" fn nanosleep(req: *const Timespec, rem: ?*Timespec) c_int;
pub extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
pub extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
pub extern "c" fn unsetenv(name: [*:0]const u8) c_int;
pub extern "c" fn signal(sig: c_int, handler: usize) usize;
pub extern "c" fn sigprocmask(how: c_int, set: ?*const SigSet, old: ?*SigSet) c_int;
pub extern "c" fn sigismember(set: *const SigSet, sig: c_int) c_int;

/// Every signal at its default disposition and none blocked, as a program
/// started from a terminal expects. Dispositions set to ignore and the
/// blocked mask both survive fork and exec, so a program would otherwise
/// inherit whatever its launcher ignored: SIGINT ignored, Ctrl+C would
/// reach the program and interrupt nothing.
pub fn defaultSignals() void {
    var sig: c_int = 1;
    while (sig < NSIG_CLASSIC) : (sig += 1) {
        if (sig == SIGKILL or sig == SIGSTOP) continue;
        _ = signal(sig, SIG_DFL);
    }
    const none: SigSet = std.mem.zeroes(SigSet);
    _ = sigprocmask(SIG_SETMASK, &none, null);
}
pub extern "c" fn getsockname(fd: fd_t, addr: *SockAddrIn, len: *u32) c_int;
pub extern "c" fn mkdtemp(template: [*:0]u8) ?[*:0]u8;
pub extern "c" fn rmdir(path: [*:0]const u8) c_int;
pub extern "c" fn access(path: [*:0]const u8, mode: c_int) c_int;
pub extern "c" fn shutdown(fd: fd_t, how: c_int) c_int;

/// Opens a system library at run time and finds a name in it, for the
/// keyboard layout calls a system may or may not carry (layout_macos.zig,
/// layout_x11.zig). RTLD_NOW has the same number on macOS and Linux.
pub const RTLD_NOW: c_int = 2;
pub extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
pub extern "c" fn dlsym(handle: *anyopaque, name: [*:0]const u8) ?*anyopaque;

/// macOS's kernel event queue, which reports a process's exit
/// (EVFILT_PROC with NOTE_EXIT); Linux has none.
pub const Kevent = extern struct { ident: usize, filter: i16, flags: u16, fflags: u32, data: isize, udata: ?*anyopaque };
pub const EVFILT_PROC: i16 = -5;
pub const EV_ADD: u16 = 0x0001;
pub const NOTE_EXIT: u32 = 0x80000000;
pub extern "c" fn kqueue() c_int;
pub extern "c" fn kevent(kq: c_int, changes: ?[*]const Kevent, nchanges: c_int, events: ?[*]Kevent, nevents: c_int, timeout: ?*const Timespec) c_int;

/// Linux's descriptor for a process, readable once the process has ended
/// (`pidfd_open`, through `syscall`, since glibc wraps it only from 2.36);
/// macOS has none. The number is the same on every Linux architecture.
pub const SYS_pidfd_open: c_long = 434;
pub extern "c" fn syscall(number: c_long, ...) c_long;

pub fn errno() c_int {
    return std.c._errno().*;
}

pub fn monotonicNs() u64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

pub fn sleepMs(ms: u64) void {
    const ts: Timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast((ms % 1000) * std.time.ns_per_ms) };
    _ = nanosleep(&ts, null);
}

pub fn setCloexec(fd: fd_t) void {
    _ = fcntl(fd, F_SETFD, @as(c_int, FD_CLOEXEC));
}

pub fn loopbackAddr(port: u16) SockAddrIn {
    return .{ .port = std.mem.nativeToBig(u16, port), .addr = std.mem.nativeToBig(u32, loopback) };
}

pub fn anyAddr(port: u16) SockAddrIn {
    return .{ .port = std.mem.nativeToBig(u16, port), .addr = any_address };
}

/// Writes every byte unless the descriptor fails; a reader that went away
/// ends the write early, which is all a reply to a closed connection needs.
pub fn writeAll(fd: fd_t, bytes: []const u8) void {
    var at: usize = 0;
    while (at < bytes.len) {
        const n = write(fd, bytes[at..].ptr, bytes.len - at);
        if (n < 0 and errno() == EINTR) continue;
        if (n <= 0) return;
        at += @intCast(n);
    }
}

/// Formats into a stack buffer and writes it; output past the buffer is cut.
pub fn say(fd: fd_t, comptime fmt: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, fmt, args) catch buf[0..];
    writeAll(fd, text);
}
