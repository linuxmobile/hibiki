const std = @import("std");
const manifest = @import("build.zig.zon");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const nanoui_dep = b.dependency("nanoui", .{
        .target = target,
        .optimize = optimize,
    });

    const app_options = b.addOptions();
    app_options.addOption([]const u8, "version", manifest.version);
    app_options.addOption([]const u8, "logo_svg", @embedFile("src/assets/logo-symbolic.svg"));
    const app_options_module = app_options.createModule();

    const root_module = b.createModule(.{
        .root_source_file = b.path("zig/src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nanoui", .module = nanoui_dep.module("nanoui") },
            .{ .name = "app_options", .module = app_options_module },
        },
    });

    const exe = b.addExecutable(.{
        .name = "hibiki",
        .root_module = root_module,
    });
    exe.root_module.link_libc = true;
    exe.root_module.linkSystemLibrary("xkbcommon", .{});
    exe.root_module.linkSystemLibrary("vorbisfile", .{});
    exe.root_module.linkSystemLibrary("vorbis", .{});
    exe.root_module.linkSystemLibrary("ogg", .{});
    exe.root_module.linkSystemLibrary("dbus-1", .{});
    exe.root_module.linkSystemLibrary("pulse-simple", .{});
    exe.root_module.linkSystemLibrary("pulse", .{});
    b.installArtifact(exe);

    const run_artifact = b.addRunArtifact(exe);
    run_artifact.step.dependOn(b.getInstallStep());
    run_artifact.addPassthruArgs();
    const run_step = b.step("run", "Run the Zig port of Hibiki");
    run_step.dependOn(&run_artifact.step);

    const test_module = b.createModule(.{
        .root_source_file = b.path("zig/src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nanoui", .module = nanoui_dep.module("nanoui") },
            .{ .name = "app_options", .module = app_options_module },
        },
    });
    const unit_tests = b.addTest(.{ .root_module = test_module });
    unit_tests.root_module.link_libc = true;
    unit_tests.root_module.linkSystemLibrary("xkbcommon", .{});
    unit_tests.root_module.linkSystemLibrary("vorbisfile", .{});
    unit_tests.root_module.linkSystemLibrary("vorbis", .{});
    unit_tests.root_module.linkSystemLibrary("ogg", .{});
    unit_tests.root_module.linkSystemLibrary("dbus-1", .{});
    unit_tests.root_module.linkSystemLibrary("pulse-simple", .{});
    unit_tests.root_module.linkSystemLibrary("pulse", .{});
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run Zig unit tests");
    test_step.dependOn(&run_unit_tests.step);
}
