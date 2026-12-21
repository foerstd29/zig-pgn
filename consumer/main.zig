const std = @import("std");
const chess = @import("chess");
const pgn = @import("pgn");

const example =
    \\[Event "Тест вариантов"]
    \\[Result "*"]
    \\
    \\1. e4 e5 (1... c5 {Сицилианская}) *
;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var reader = std.Io.Reader.fixed(example);
    var parser: pgn.Parser = .{ .reader = &reader };
    var game = (try parser.next(allocator)) orelse return error.EmptyPgn;
    defer game.deinit();

    // Make 1...c5 the mainline without losing 1...e5.
    const root_moves = game.nodes.items[0].children.items;
    if (root_moves.len != 1) return error.UnexpectedTree;
    const replies = game.nodes.items[root_moves[0]].children.items;
    if (replies.len != 2) return error.UnexpectedTree;
    std.mem.swap(usize, &replies[0], &replies[1]);

    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    try pgn.write(game, &output.writer);

    // Check that the re-exported PGN still has both branches and the annotation.
    var exported = std.Io.Reader.fixed(output.written());
    var verifier: pgn.Parser = .{ .reader = &exported };
    var roundtrip = (try verifier.next(allocator)) orelse return error.EmptyPgn;
    defer roundtrip.deinit();
    const first_moves = roundtrip.nodes.items[0].children.items;
    if (first_moves.len != 1) return error.UnexpectedTree;
    const checked_replies = roundtrip.nodes.items[first_moves[0]].children.items;
    if (checked_replies.len != 2) return error.UnexpectedTree;
    const main_reply = roundtrip.nodes.items[checked_replies[0]];
    const sideline = roundtrip.nodes.items[checked_replies[1]];
    const main_move = main_reply.move orelse return error.UnexpectedTree;
    const side_move = sideline.move orelse return error.UnexpectedTree;
    if (main_move.from != try chess.parseSquare("c7") or main_move.to != try chess.parseSquare("c5") or
        side_move.from != try chess.parseSquare("e7") or side_move.to != try chess.parseSquare("e5"))
        return error.UnexpectedTree;
    const annotations = main_reply.annotations.items;
    if (annotations.len != 1) return error.MissingComment;
    switch (annotations[0]) {
        .brace => |comment| if (!std.mem.eql(u8, comment, "Сицилианская")) return error.MissingComment,
        else => return error.MissingComment,
    }

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try stdout.interface.writeAll(output.written());
    try stdout.interface.flush();
}
