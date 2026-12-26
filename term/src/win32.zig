//! The Windows calls stride-term makes, declared once with the constants
//! and struct layouts they take. The helper and its driver both import
//! this file. As `sys.zig` does for the C library, the helper names the
//! system's own calls rather than Zig's wrappers, which change between
//! releases while these do not.
const std = @import("std");

pub const BOOL = c_int;
pub const DWORD = u32;
pub const WORD = u16;
pub const HANDLE = *anyopaque;
pub const HRESULT = i32;
pub const HPCON = *anyopaque;
pub const SOCKET = usize;
pub const SRWLOCK = ?*anyopaque;

pub const invalid_handle: HANDLE = @ptrFromInt(std.math.maxInt(usize));
pub const invalid_socket: SOCKET = std.math.maxInt(usize);

pub const SECURITY_ATTRIBUTES = extern struct {
    nLength: DWORD = @sizeOf(SECURITY_ATTRIBUTES),
    lpSecurityDescriptor: ?*anyopaque = null,
    bInheritHandle: BOOL,
};

pub const STARTUPINFOW = extern struct {
    cb: DWORD,
    lpReserved: ?[*:0]u16 = null,
    lpDesktop: ?[*:0]u16 = null,
    lpTitle: ?[*:0]u16 = null,
    dwX: DWORD = 0,
    dwY: DWORD = 0,
    dwXSize: DWORD = 0,
    dwYSize: DWORD = 0,
    dwXCountChars: DWORD = 0,
    dwYCountChars: DWORD = 0,
    dwFillAttribute: DWORD = 0,
    dwFlags: DWORD = 0,
    wShowWindow: WORD = 0,
    cbReserved2: WORD = 0,
    lpReserved2: ?*u8 = null,
    hStdInput: ?HANDLE = null,
    hStdOutput: ?HANDLE = null,
    hStdError: ?HANDLE = null,
};

pub const STARTUPINFOEXW = extern struct {
    StartupInfo: STARTUPINFOW,
    lpAttributeList: ?*anyopaque,
};

pub const PROCESS_INFORMATION = extern struct {
    hProcess: HANDLE,
    hThread: HANDLE,
    dwProcessId: DWORD,
    dwThreadId: DWORD,
};

/// `JOBOBJECT_EXTENDED_LIMIT_INFORMATION`, of which only the limit flags are set.
pub const JobLimits = extern struct {
    per_process_user_time: i64 = 0,
    per_job_user_time: i64 = 0,
    limit_flags: DWORD = 0,
    minimum_working_set: usize = 0,
    maximum_working_set: usize = 0,
    active_process_limit: DWORD = 0,
    affinity: usize = 0,
    priority_class: DWORD = 0,
    scheduling_class: DWORD = 0,
    io_counters: [6]u64 = @splat(0),
    process_memory_limit: usize = 0,
    job_memory_limit: usize = 0,
    peak_process_memory_used: usize = 0,
    peak_job_memory_used: usize = 0,
};

pub const COORD = extern struct { X: i16, Y: i16 };
pub const SMALL_RECT = extern struct { Left: i16, Top: i16, Right: i16, Bottom: i16 };
pub const CONSOLE_SCREEN_BUFFER_INFO = extern struct {
    dwSize: COORD,
    dwCursorPosition: COORD,
    wAttributes: WORD,
    srWindow: SMALL_RECT,
    dwMaximumWindowSize: COORD,
};

/// `struct sockaddr_in`, which Windows lays out as Linux does.
pub const SockAddrIn = extern struct { family: u16 = AF_INET, port: u16, addr: u32, zero: [8]u8 = @splat(0) };
pub const PollFd = extern struct { fd: SOCKET, events: i16, revents: i16 = 0 };
/// `WSADATA`, which only WSAStartup reads or writes; large enough on 32-
/// and 64-bit Windows.
pub const WSADATA = extern struct { bytes: [512]u8 align(8) = undefined };
/// `WSAPROTOCOL_INFOW`: what WSADuplicateSocketW writes for another process
/// to open the same socket with WSASocketW. Its 628 bytes are passed
/// through whole, never read field by field.
pub const WSAPROTOCOL_INFOW = extern struct { bytes: [628]u8 align(4) = undefined };

pub const CREATE_NEW_PROCESS_GROUP: DWORD = 0x00000200;
pub const CREATE_UNICODE_ENVIRONMENT: DWORD = 0x00000400;
pub const DETACHED_PROCESS: DWORD = 0x00000008;
pub const CREATE_NO_WINDOW: DWORD = 0x08000000;
pub const CREATE_SUSPENDED: DWORD = 0x00000004;
pub const JobObjectExtendedLimitInformation: c_int = 9;
pub const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: DWORD = 0x00002000;
pub const EXTENDED_STARTUPINFO_PRESENT: DWORD = 0x00080000;
pub const STARTF_USESTDHANDLES: DWORD = 0x00000100;
pub const PROC_THREAD_ATTRIBUTE_HANDLE_LIST: usize = 0x00020002;
pub const PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE: usize = 0x00020016;
pub const HANDLE_FLAG_INHERIT: DWORD = 1;

pub const INFINITE: DWORD = 0xffffffff;
pub const WAIT_OBJECT_0: DWORD = 0;
pub const STILL_ACTIVE: DWORD = 259;

pub const PROCESS_TERMINATE: DWORD = 0x0001;
pub const PROCESS_VM_READ: DWORD = 0x0010;
pub const PROCESS_QUERY_INFORMATION: DWORD = 0x0400;
pub const PROCESS_QUERY_LIMITED_INFORMATION: DWORD = 0x1000;
pub const SYNCHRONIZE: DWORD = 0x00100000;

pub const GENERIC_READ: DWORD = 0x80000000;
pub const GENERIC_WRITE: DWORD = 0x40000000;
pub const FILE_SHARE_READ: DWORD = 1;
pub const FILE_SHARE_WRITE: DWORD = 2;
pub const FILE_SHARE_DELETE: DWORD = 4;
pub const CREATE_NEW: DWORD = 1;
pub const OPEN_EXISTING: DWORD = 3;
pub const FILE_ATTRIBUTE_NORMAL: DWORD = 0x80;
pub const INVALID_FILE_ATTRIBUTES: DWORD = 0xffffffff;
pub const MOVEFILE_REPLACE_EXISTING: DWORD = 1;

pub const STD_INPUT_HANDLE: DWORD = @bitCast(@as(i32, -10));
pub const STD_OUTPUT_HANDLE: DWORD = @bitCast(@as(i32, -11));
pub const STD_ERROR_HANDLE: DWORD = @bitCast(@as(i32, -12));

pub const ENABLE_PROCESSED_INPUT: DWORD = 0x0001;
pub const ENABLE_LINE_INPUT: DWORD = 0x0002;
pub const ENABLE_ECHO_INPUT: DWORD = 0x0004;
pub const ENABLE_VIRTUAL_TERMINAL_INPUT: DWORD = 0x0200;
pub const ENABLE_PROCESSED_OUTPUT: DWORD = 0x0001;
pub const ENABLE_VIRTUAL_TERMINAL_PROCESSING: DWORD = 0x0004;

pub const ERROR_FILE_NOT_FOUND: DWORD = 2;
pub const ERROR_BROKEN_PIPE: DWORD = 109;
pub const ERROR_ENVVAR_NOT_FOUND: DWORD = 203;

pub const AF_INET = 2;
pub const SOCK_STREAM = 1;
pub const SOL_SOCKET: c_int = 0xffff;
pub const SO_REUSEADDR: c_int = 4;
pub const SD_BOTH = 2;
pub const POLLRDNORM: i16 = 0x0100;
pub const WSA_FLAG_OVERLAPPED: DWORD = 0x01;
pub const WSA_FLAG_NO_HANDLE_INHERIT: DWORD = 0x80;
pub const FROM_PROTOCOL_INFO: c_int = -1;
pub const WSAEINTR: c_int = 10004;
pub const WSAEACCES: c_int = 10013;
pub const WSAEWOULDBLOCK: c_int = 10035;
pub const WSAEADDRINUSE: c_int = 10048;
pub const FIONBIO: i32 = @bitCast(@as(u32, 0x8004667e));
pub const loopback: u32 = 0x7f000001;

pub extern "kernel32" fn GetLastError() callconv(.winapi) DWORD;
pub extern "kernel32" fn CloseHandle(h: HANDLE) callconv(.winapi) BOOL;
pub extern "kernel32" fn CreatePipe(read: *HANDLE, write: *HANDLE, attrs: ?*const SECURITY_ATTRIBUTES, size: DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn ReadFile(h: HANDLE, buf: [*]u8, n: DWORD, got: ?*DWORD, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
pub extern "kernel32" fn WriteFile(h: HANDLE, buf: [*]const u8, n: DWORD, put: ?*DWORD, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
pub extern "kernel32" fn SetHandleInformation(h: HANDLE, mask: DWORD, flags: DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetStdHandle(which: DWORD) callconv(.winapi) ?HANDLE;
pub extern "kernel32" fn CreateProcessW(
    application: ?[*:0]const u16,
    command_line: ?[*:0]u16,
    process_attrs: ?*const SECURITY_ATTRIBUTES,
    thread_attrs: ?*const SECURITY_ATTRIBUTES,
    inherit_handles: BOOL,
    flags: DWORD,
    environment: ?*anyopaque,
    current_directory: ?[*:0]const u16,
    startup: *STARTUPINFOW,
    info: *PROCESS_INFORMATION,
) callconv(.winapi) BOOL;
pub extern "kernel32" fn InitializeProcThreadAttributeList(list: ?*anyopaque, count: DWORD, flags: DWORD, size: *usize) callconv(.winapi) BOOL;
pub extern "kernel32" fn UpdateProcThreadAttribute(list: *anyopaque, flags: DWORD, attribute: usize, value: *const anyopaque, size: usize, previous: ?*anyopaque, returned: ?*usize) callconv(.winapi) BOOL;
pub extern "kernel32" fn DeleteProcThreadAttributeList(list: *anyopaque) callconv(.winapi) void;
pub extern "kernel32" fn CreatePseudoConsole(size: COORD, input: HANDLE, output: HANDLE, flags: DWORD, pc: *HPCON) callconv(.winapi) HRESULT;
pub extern "kernel32" fn CreateJobObjectW(attrs: ?*const SECURITY_ATTRIBUTES, name: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
pub extern "kernel32" fn SetInformationJobObject(job: HANDLE, class: c_int, info: *const anyopaque, len: DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn AssignProcessToJobObject(job: HANDLE, process: HANDLE) callconv(.winapi) BOOL;
pub extern "kernel32" fn TerminateJobObject(job: HANDLE, code: u32) callconv(.winapi) BOOL;
pub extern "kernel32" fn ResumeThread(thread: HANDLE) callconv(.winapi) DWORD;
pub extern "kernel32" fn ResizePseudoConsole(pc: HPCON, size: COORD) callconv(.winapi) HRESULT;
pub extern "kernel32" fn ClosePseudoConsole(pc: HPCON) callconv(.winapi) void;
pub extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: DWORD) callconv(.winapi) DWORD;
pub extern "kernel32" fn GetExitCodeProcess(h: HANDLE, code: *DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn TerminateProcess(h: HANDLE, code: u32) callconv(.winapi) BOOL;
pub extern "kernel32" fn OpenProcess(access: DWORD, inherit: BOOL, pid: DWORD) callconv(.winapi) ?HANDLE;
pub extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) DWORD;
pub extern "kernel32" fn GetCurrentProcess() callconv(.winapi) HANDLE;
pub extern "kernel32" fn ExitProcess(code: u32) callconv(.winapi) noreturn;
pub extern "kernel32" fn Sleep(ms: DWORD) callconv(.winapi) void;
pub extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.winapi) BOOL;
pub extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const u16, buf: ?[*]u16, size: DWORD) callconv(.winapi) DWORD;
pub extern "kernel32" fn SetEnvironmentVariableW(name: [*:0]const u16, value: ?[*:0]const u16) callconv(.winapi) BOOL;
pub extern "kernel32" fn CreateFileW(path: [*:0]const u16, access: DWORD, share: DWORD, attrs: ?*const SECURITY_ATTRIBUTES, disposition: DWORD, flags: DWORD, template: ?HANDLE) callconv(.winapi) HANDLE;
pub extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) BOOL;
pub extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetFileAttributesW(path: [*:0]const u16) callconv(.winapi) DWORD;
pub extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, attrs: ?*const SECURITY_ATTRIBUTES) callconv(.winapi) BOOL;
pub extern "kernel32" fn RemoveDirectoryW(path: [*:0]const u16) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetTempPathW(size: DWORD, buf: [*]u16) callconv(.winapi) DWORD;
pub extern "kernel32" fn AcquireSRWLockExclusive(lock: *SRWLOCK) callconv(.winapi) void;
pub extern "kernel32" fn ReleaseSRWLockExclusive(lock: *SRWLOCK) callconv(.winapi) void;
pub const CONDITION_VARIABLE = ?*anyopaque;
pub extern "kernel32" fn SleepConditionVariableSRW(cv: *CONDITION_VARIABLE, lock: *SRWLOCK, ms: DWORD, flags: u32) callconv(.winapi) BOOL;
pub extern "kernel32" fn WakeAllConditionVariable(cv: *CONDITION_VARIABLE) callconv(.winapi) void;
pub extern "kernel32" fn ReadProcessMemory(process: HANDLE, address: usize, buf: [*]u8, n: usize, got: ?*usize) callconv(.winapi) BOOL;
pub extern "advapi32" fn ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl: [*:0]const u16, revision: DWORD, sd: *?*anyopaque, size: ?*u32) callconv(.winapi) BOOL;
pub extern "advapi32" fn ConvertSecurityDescriptorToStringSecurityDescriptorW(sd: *anyopaque, revision: DWORD, info: DWORD, sddl: *?[*:0]u16, len: ?*u32) callconv(.winapi) BOOL;
pub extern "advapi32" fn GetFileSecurityW(path: [*:0]const u16, info: DWORD, sd: ?*anyopaque, len: DWORD, needed: *DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn LocalFree(mem: ?*anyopaque) callconv(.winapi) ?*anyopaque;
pub const DACL_SECURITY_INFORMATION: DWORD = 4;
/// The session file's access list, in SDDL: protected from its folder's
/// (P), one entry allowing all access (FA) to the owner (OW), none else.
pub const session_access = "D:P(A;;FA;;;OW)";
pub extern "kernel32" fn GetModuleFileNameW(module: ?HANDLE, buf: [*]u16, size: DWORD) callconv(.winapi) DWORD;
pub extern "kernel32" fn GetCommandLineW() callconv(.winapi) [*:0]u16;
pub extern "kernel32" fn GetConsoleMode(h: HANDLE, mode: *DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn SetConsoleMode(h: HANDLE, mode: DWORD) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetConsoleScreenBufferInfo(h: HANDLE, info: *CONSOLE_SCREEN_BUFFER_INFO) callconv(.winapi) BOOL;

/// `PROCESS_BASIC_INFORMATION`: the PEB's address, and the pid of the
/// process that started this one.
pub const ProcessBasicInformation = extern struct {
    exit_status: i32,
    peb: usize,
    affinity: usize,
    base_priority: i32,
    pid: usize,
    parent_pid: usize,
};
pub extern "ntdll" fn NtQueryInformationProcess(process: HANDLE, class: c_int, info: *anyopaque, len: u32, got: ?*u32) callconv(.winapi) i32;

/// The keyboard layout calls (layout_windows.zig). An HKL names a loaded
/// layout; a thread's is the one its windows type with.
pub const HKL = *anyopaque;
pub const MAPVK_VSC_TO_VK: u32 = 1;
pub const KLF_NOTELLSHELL: u32 = 0x80;
/// ToUnicodeEx's flag that leaves the thread's dead-key state as it was
/// (Windows 10 version 1607 and later; earlier releases ignore it).
pub const TOUNICODE_KEEP_STATE: u32 = 4;
pub extern "user32" fn GetForegroundWindow() callconv(.winapi) ?HANDLE;
pub extern "user32" fn GetWindowThreadProcessId(window: HANDLE, pid: ?*DWORD) callconv(.winapi) DWORD;
pub extern "user32" fn GetKeyboardLayout(thread: DWORD) callconv(.winapi) ?HKL;
pub extern "user32" fn GetKeyboardLayoutList(n: c_int, list: ?[*]HKL) callconv(.winapi) c_int;
pub extern "user32" fn LoadKeyboardLayoutW(id: [*:0]const u16, flags: u32) callconv(.winapi) ?HKL;
pub extern "user32" fn UnloadKeyboardLayout(hkl: HKL) callconv(.winapi) BOOL;
pub extern "user32" fn MapVirtualKeyExW(code: u32, map: u32, hkl: ?HKL) callconv(.winapi) u32;
pub extern "user32" fn ToUnicodeEx(vk: u32, scan: u32, state: *const [256]u8, buf: [*]u16, n: c_int, flags: u32, hkl: ?HKL) callconv(.winapi) c_int;

pub extern "ws2_32" fn WSAStartup(version: u16, data: *WSADATA) callconv(.winapi) c_int;
pub extern "ws2_32" fn WSAGetLastError() callconv(.winapi) c_int;
pub extern "ws2_32" fn WSADuplicateSocketW(s: SOCKET, pid: DWORD, info: *WSAPROTOCOL_INFOW) callconv(.winapi) c_int;
pub extern "ws2_32" fn WSASocketW(af: c_int, kind: c_int, proto: c_int, info: ?*const WSAPROTOCOL_INFOW, group: u32, flags: DWORD) callconv(.winapi) SOCKET;
pub extern "ws2_32" fn WSAPoll(fds: [*]PollFd, n: u32, timeout_ms: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn socket(af: c_int, kind: c_int, proto: c_int) callconv(.winapi) SOCKET;
pub extern "ws2_32" fn bind(s: SOCKET, addr: *const SockAddrIn, len: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn listen(s: SOCKET, backlog: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn accept(s: SOCKET, addr: ?*anyopaque, len: ?*c_int) callconv(.winapi) SOCKET;
pub extern "ws2_32" fn connect(s: SOCKET, addr: *const SockAddrIn, len: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn closesocket(s: SOCKET) callconv(.winapi) c_int;
pub extern "ws2_32" fn shutdown(s: SOCKET, how: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn setsockopt(s: SOCKET, level: c_int, name: c_int, value: *const anyopaque, len: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn getsockname(s: SOCKET, addr: *SockAddrIn, len: *c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn ioctlsocket(s: SOCKET, cmd: i32, arg: *u32) callconv(.winapi) c_int;
pub extern "ws2_32" fn recv(s: SOCKET, buf: [*]u8, n: c_int, flags: c_int) callconv(.winapi) c_int;
pub extern "ws2_32" fn send(s: SOCKET, buf: [*]const u8, n: c_int, flags: c_int) callconv(.winapi) c_int;

/// Winsock must be started once per process before any socket call; a
/// second start only counts up a reference.
pub fn startWinsock() bool {
    var data: WSADATA = .{};
    return WSAStartup(0x0202, &data) == 0;
}

pub fn loopbackAddr(port: u16) SockAddrIn {
    return .{ .port = std.mem.nativeToBig(u16, port), .addr = std.mem.nativeToBig(u32, loopback) };
}

pub fn anyAddr(port: u16) SockAddrIn {
    return .{ .port = std.mem.nativeToBig(u16, port), .addr = 0 };
}

pub fn monotonicNs() u64 {
    var count: i64 = 0;
    var freq: i64 = 1;
    _ = QueryPerformanceCounter(&count);
    _ = QueryPerformanceFrequency(&freq);
    const c: u128 = @intCast(count);
    return @intCast(c * std.time.ns_per_s / @as(u128, @intCast(freq)));
}

/// A UTF-8 path or argument as the UTF-16 Windows takes. Zig hands a
/// program its arguments as WTF-8, which keeps an unpaired surrogate in a
/// Windows name, so the conversion is WTF-8's.
pub fn wide(alloc: std.mem.Allocator, text: []const u8) ![:0]u16 {
    return std.unicode.wtf8ToWtf16LeAllocZ(alloc, text);
}

/// Writes every byte unless the handle fails.
pub fn writeAll(h: HANDLE, bytes: []const u8) void {
    var at: usize = 0;
    while (at < bytes.len) {
        var put: DWORD = 0;
        const n: DWORD = @intCast(@min(bytes.len - at, 1 << 20));
        if (WriteFile(h, bytes[at..].ptr, n, &put, null) == 0 or put == 0) return;
        at += put;
    }
}

/// Reads until the buffer is full or the writer has closed its end.
pub fn readFull(h: HANDLE, buf: []u8) usize {
    var len: usize = 0;
    while (len < buf.len) {
        var got: DWORD = 0;
        const n: DWORD = @intCast(@min(buf.len - len, 1 << 20));
        if (ReadFile(h, buf[len..].ptr, n, &got, null) == 0 or got == 0) break;
        len += got;
    }
    return len;
}

pub fn sendAll(s: SOCKET, bytes: []const u8) void {
    var at: usize = 0;
    while (at < bytes.len) {
        const n = send(s, bytes[at..].ptr, @intCast(@min(bytes.len - at, 1 << 20)), 0);
        if (n <= 0) return;
        at += @intCast(n);
    }
}

/// A thread attribute list holding one attribute, which CreateProcessW
/// reads through STARTUPINFOEXW. The list's size is the system's to say.
pub const AttributeList = struct {
    mem: []align(16) u8,

    pub fn init(alloc: std.mem.Allocator, attribute: usize, value: *const anyopaque, size: usize) !AttributeList {
        var need: usize = 0;
        _ = InitializeProcThreadAttributeList(null, 1, 0, &need);
        const mem = try alloc.alignedAlloc(u8, .@"16", need);
        errdefer alloc.free(mem);
        if (InitializeProcThreadAttributeList(mem.ptr, 1, 0, &need) == 0) return error.AttributeList;
        if (UpdateProcThreadAttribute(mem.ptr, 0, attribute, value, size, null, null) == 0) {
            DeleteProcThreadAttributeList(mem.ptr);
            return error.AttributeList;
        }
        return .{ .mem = mem };
    }

    pub fn deinit(self: AttributeList, alloc: std.mem.Allocator) void {
        DeleteProcThreadAttributeList(self.mem.ptr);
        alloc.free(self.mem);
    }
};

comptime {
    if (@sizeOf(usize) == 8) std.debug.assert(@sizeOf(JobLimits) == 144);
}
