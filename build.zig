const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ほかのプロジェクトから使うモジュール(build.zig.zon の依存にして b.dependency("ame_character", ...).module("ame-character"))
    _ = b.addModule("ame-character", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
    b.step("test", "テスト").dependOn(&b.addRunArtifact(tests).step);
}
