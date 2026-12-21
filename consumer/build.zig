const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("zig_pgn", .{ .target = target, .optimize = optimize });
    const exe = b.addExecutable(.{
        .name = "zig-pgn-roundtrip",
        .root_module = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "chess", .module = dep.module("chess") },
                .{ .name = "pgn", .module = dep.module("pgn") },
            },
        }),
    });

    b.step("run", "Promote a PGN variation and print the re-exported game").dependOn(&b.addRunArtifact(exe).step);

    const smoke = b.addRunArtifact(exe);
    smoke.expectStdOutEqual(
        \\[Event "Тест вариантов"]
        \\[Result "*"]
        \\
        \\1. e4 1... c5 {Сицилианская} (1... e5 ) *
        \\
        \\
    );
    b.step("test", "Check public imports and the PGN round trip").dependOn(&smoke.step);
}
