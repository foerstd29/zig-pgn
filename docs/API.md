# API

## PGN

`Parser.next(allocator)` borrows its reader and returns one game at a time. Each game owns its tags, notes and tree; free them with `game.deinit()`. The root is `game.nodes.items[0]`. Children are node indices, with the main line first. Node slices are valid only while the game is alive and may move if the underlying list grows.

```zig
const std = @import("std");
const pgn = @import("pgn");

pub fn copyGames(allocator: std.mem.Allocator, source: *std.Io.Reader, sink: *std.Io.Writer) !void {
    var parser: pgn.Parser = .{ .reader = source };
    while (try parser.next(allocator)) |game| {
        var owned = game;
        defer owned.deinit();
        try pgn.write(owned, sink);
    }
}
```

On `error.InvalidPgn`, `parser.diagnostic` records a reason, a zero-based byte offset, and one-based line and column. The default limits per game are 2 MiB of input, 64 KiB per token, 128 tags, 4,096 move nodes, 300 plies per line and 32 nested variations. Set `Parser.limits` to change them.

Use exact SAN (for example `O-O` and `Qxf7#`) and end each game with a result marker (`1-0`, `0-1`, `1/2-1/2` or `*`). `pgn.write` emits normalized PGN rather than preserving the source bytes. The caller manages the writer and flushes it if needed.

## Chess

- `Position.start()` and `Position.fromFen(text)` construct a position.
- `position.legalMoves()` returns a list by value. Keep the list alive while using its `slice()`.
- `parseSan(position, text)` and `formatSan(position, move)` check legality; `Move.parse(uci)` only parses coordinate notation.
- `position.make(move)` checks legality and returns an undo record. Use `applyLegal` only with a move already known to be legal; use its undo record to undo moves in reverse order.
