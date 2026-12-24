const std = @import("std");
const builtin = @import("builtin");
const manifest = @import("build.zig.zon");

// zig build                  the helper, at zig-out/bin/stride-term, and on macOS and
//                            Linux stride-term-client, which tools/viz-term.sh uses
// zig build test             the unit tests, then the driver against the built helper
pub fn build(b: *std.Build) void {
    // The manifest's minimum_zig_version is the pin, and it is exact:
    // ghostty's Zig API follows the compiler release it was written for.
    if (!std.mem.eql(u8, builtin.zig_version_string, manifest.minimum_zig_version)) {
        std.process.fatal("stride-term builds with Zig {s}, the version pinned in term/build.zig.zon; this is Zig {s}", .{ manifest.minimum_zig_version, builtin.zig_version_string });
    }

    // Windows builds for the GNU ABI. On a Windows host with Visual Studio
    // installed Zig's native ABI is MSVC's, and with it ghostty's Kitty
    // graphics image decoder, which is C (wuffs), does not compile: MinGW's
    // stdlib.h fails to parse. The GNU ABI needs nothing beyond what Zig
    // ships. A build for Windows from another system names that ABI too,
    // -Dtarget=x86_64-windows-gnu: with the ABI left out, translate-c finds
    // no C headers for that decoder.
    const target = b.standardTargetOptions(.{ .default_target = if (builtin.os.tag == .windows) .{ .abi = .gnu } else .{} });
    const optimize = b.standardOptimizeOption(.{});
    const windows = target.result.os.tag == .windows;

    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    // glibc keeps forkpty in libutil before 2.34 and in libc from then on;
    // naming libutil links on either.
    if (target.result.os.tag == .linux) mod.linkSystemLibrary("util", .{});
    // simd off: ghostty's SIMD paths are C++, and the helper links no C++.
    if (b.lazyDependency("ghostty", .{ .target = target, .optimize = optimize, .simd = false })) |dep| {
        mod.addImport("ghostty-vt", dep.module("ghostty-vt"));
    }
    const exe = b.addExecutable(.{ .name = "stride-term", .root_module = mod });
    b.installArtifact(exe);

    const test_step = b.step("test", "Run the unit tests, then drive the built helper");
    const unit = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    // A run step's result is cached by its inputs; these always run, so a
    // log that says they passed means they ran.
    unit.has_side_effects = true;
    test_step.dependOn(&unit.step);
    // The unit tests alone, for a build mode the driver need not repeat in.
    b.step("unit", "Run the unit tests").dependOn(&unit.step);

    const protocol = b.createModule(.{ .root_source_file = b.path("src/protocol.zig"), .target = target, .optimize = optimize });
    const options = b.addOptions();
    options.addOptionPath("helper", exe.getEmittedBin());
    const driver_mod = b.createModule(.{
        .root_source_file = b.path("test/driver.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    driver_mod.addImport("protocol", protocol);
    if (windows) {
        // Windows has no /bin/sh for the driver's scripts and no fork; the
        // probe is the program it runs on the terminal there, and the
        // stand-in window it launches under.
        const win32 = b.createModule(.{ .root_source_file = b.path("src/win32.zig"), .target = target, .optimize = optimize });
        const cmdline = b.createModule(.{ .root_source_file = b.path("src/cmdline.zig"), .target = target, .optimize = optimize });
        const probe_mod = b.createModule(.{ .root_source_file = b.path("test/probe.zig"), .target = target, .optimize = optimize });
        probe_mod.addImport("win32", win32);
        probe_mod.addImport("cmdline", cmdline);
        const probe = b.addExecutable(.{ .name = "stride-term-probe", .root_module = probe_mod });
        options.addOptionPath("probe", probe.getEmittedBin());
        driver_mod.addImport("win32", win32);
        driver_mod.addImport("cmdline", cmdline);
    } else {
        const sys = b.createModule(.{ .root_source_file = b.path("src/sys.zig"), .target = target, .optimize = optimize, .link_libc = true });
        driver_mod.addImport("sys", sys);
        // A window's side of the connection, which tools/viz-term.sh reads
        // the helper's screen and types through beside the window it drives.
        const client_mod = b.createModule(.{ .root_source_file = b.path("test/client.zig"), .target = target, .optimize = optimize, .link_libc = true });
        client_mod.addImport("protocol", protocol);
        client_mod.addImport("sys", sys);
        b.installArtifact(b.addExecutable(.{ .name = "stride-term-client", .root_module = client_mod }));
    }
    driver_mod.addOptions("build_options", options);
    const driver = b.addRunArtifact(b.addTest(.{ .root_module = driver_mod }));
    // The driver starts helpers that hold ports and children, so it runs
    // after the unit tests rather than beside them.
    driver.step.dependOn(&unit.step);
    driver.has_side_effects = true;
    test_step.dependOn(&driver.step);
}
