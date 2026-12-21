const std = @import("std");
const chess = @import("chess");

fn expectMove(position: chess.Position, uci: []const u8, legal: bool) !void {
    const target = try chess.Move.parse(uci);
    const moves = position.legalMoves();
    for (moves.slice()) |move| {
        if (std.meta.eql(move, target)) {
            try std.testing.expect(legal);
            return;
        }
    }
    try std.testing.expect(!legal);
}

test "pinned pieces may move along an orthogonal or diagonal pin but not off it" {
    const rook = try chess.Position.fromFen("4r1k1/8/8/8/8/8/4R3/4K3 w - - 0 1");
    try expectMove(rook, "e2e3", true);
    try expectMove(rook, "e2e8", true);
    try expectMove(rook, "e2d2", false);

    const bishop = try chess.Position.fromFen("k7/8/8/8/7b/8/5B2/4K3 w - - 0 1");
    try expectMove(bishop, "f2g3", true);
    try expectMove(bishop, "f2h4", true);
    try expectMove(bishop, "f2e3", false);
}

test "a single check can be blocked but a double check requires a king move" {
    const single = try chess.Position.fromFen("k3r3/8/8/8/8/8/2B5/4K3 w - - 0 1");
    try std.testing.expectEqual(1, @popCount(single.checking(.white)));
    try expectMove(single, "c2e4", true);
    try expectMove(single, "c2b3", false);

    const double = try chess.Position.fromFen("k3r3/8/8/8/1b6/8/2B5/4K3 w - - 0 1");
    try std.testing.expectEqual(2, @popCount(double.checking(.white)));
    try expectMove(double, "c2e4", false);
    const moves = double.legalMoves();
    try std.testing.expect(moves.len > 0);
    for (moves.slice()) |move| {
        try std.testing.expectEqual(double.king(.white), move.from);
    }
}

test "king cannot retreat behind its own square on an attacking ray" {
    const position = try chess.Position.fromFen("k3r3/8/8/8/8/8/4K3/8 w - - 0 1");
    try expectMove(position, "e2e1", false);
    try expectMove(position, "e2d2", true);
}

test "castling requires safe transit and destination squares" {
    const transit = try chess.Position.fromFen("k4r2/8/8/8/8/8/8/4K2R w K - 0 1");
    try expectMove(transit, "e1g1", false);
    const destination = try chess.Position.fromFen("k5r1/8/8/8/8/8/8/4K2R w K - 0 1");
    try expectMove(destination, "e1g1", false);
    const safe = try chess.Position.fromFen("k7/8/8/8/8/8/8/4K2R w K - 0 1");
    try expectMove(safe, "e1g1", true);
}

test "en passant can expose a rook attack for either color even without a pinned pawn" {
    const white = try chess.Position.fromFen("k7/8/8/r4pPK/8/8/8/8 w - f6 0 1");
    try std.testing.expectEqual(0, white.pinned(.white));
    try expectMove(white, "g5f6", false);

    const black = try chess.Position.fromFen("8/8/8/8/R4Ppk/8/8/K7 b - f3 0 1");
    try std.testing.expectEqual(0, black.pinned(.black));
    try expectMove(black, "g4f3", false);
}

test "en passant can remove a checking pawn" {
    const position = try chess.Position.fromFen("k7/8/8/3pP3/4K3/8/8/8 w - d6 0 1");
    try std.testing.expect(position.inCheck());
    try expectMove(position, "e5d6", true);
}

test "safe pawn move preserves all promotion choices" {
    const position = try chess.Position.fromFen("7k/P7/8/8/8/8/8/7K w - - 0 1");
    for ([_][]const u8{ "a7a8q", "a7a8r", "a7a8b", "a7a8n" }) |uci| {
        try expectMove(position, uci, true);
    }
    try expectMove(position, "a7a8", false);
}

test "perft counts remain correct in a sparse rook and pawn endgame" {
    var position = try chess.Position.fromFen("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1");
    const original = position;
    for ([_]u64{ 14, 191, 2812, 43238 }, 1..) |expected, depth| {
        try std.testing.expectEqual(expected, chess.perft(&position, @intCast(depth)));
        try std.testing.expectEqualDeep(original, position);
    }
}
