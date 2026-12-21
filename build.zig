const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const chess = b.addModule("chess", .{
        .root_source_file = b.path("src/chess/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const pgn = b.addModule("pgn", .{
        .root_source_file = b.path("src/pgn/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "chess", .module = chess }},
    });

    const legality_tests = b.createModule(.{
        .root_source_file = b.path("src/chess/legality_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "chess", .module = chess }},
    });

    const test_step = b.step("test", "Run the chess and PGN tests");
    for ([_]*std.Build.Module{ chess, pgn, legality_tests }) |module| {
        const test_exe = b.addTest(.{ .root_module = module });
        test_step.dependOn(&b.addRunArtifact(test_exe).step);
    }
}
