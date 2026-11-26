const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const nanoui_dep = b.dependency("nanoui", .{
        .target = target,
        .optimize = optimize,
    });

    const root_module = b.createModule(.{
        .root_source_file = b.path("zig/src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nanoui", .module = nanoui_dep.module("nanoui") },
        },
    });

    const exe = b.addExecutable(.{
        .name = "hibiki",
        .root_module = root_module,
    });
    exe.linkLibC();
    exe.linkSystemLibrary("xkbcommon");
    exe.linkSystemLibrary("vorbisfile");
    exe.linkSystemLibrary("vorbis");
    exe.linkSystemLibrary("ogg");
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
    });
    const unit_tests = b.addTest(.{ .root_module = test_module });
    unit_tests.linkLibC();
    unit_tests.linkSystemLibrary("xkbcommon");
    unit_tests.linkSystemLibrary("vorbisfile");
    unit_tests.linkSystemLibrary("vorbis");
    unit_tests.linkSystemLibrary("ogg");
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run Zig unit tests");
    test_step.dependOn(&run_unit_tests.step);
}
