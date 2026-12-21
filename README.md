# zig-pgn

A Zig library for reading, editing, and writing PGN for standard chess. It validates moves and keeps nested variations, comments, and numeric annotation glyphs (NAGs). No external dependencies.

- `pgn` reads one game at a time from a `std.Io.Reader` and writes games to a `std.Io.Writer`.
- `chess` handles positions (FEN), legal moves, and SAN and UCI move notation.

## Quick start

Tested with **Zig 0.17.1**. From the repository root:

```sh
zig build test
cd consumer
zig build run
```

The [example](consumer/main.zig) imports a game, makes `1...c5` the main line, and exports it. It then reads the export back and checks that `1...e5` is still a variation and the comment on `1...c5` survived.

## Use in a Zig project

For a checkout next to your project, add this entry under `.dependencies` in your `build.zig.zon`:

```zig
.zig_pgn = .{ .path = "../zig-pgn" },
```

Then add the modules you need in `build.zig`:

```zig
const dep = b.dependency("zig_pgn", .{ .target = target, .optimize = optimize });
root_module.addImport("pgn", dep.module("pgn"));
root_module.addImport("chess", dep.module("chess"));
```

`pgn.Parser.next(allocator)` returns one owned game or `null` at EOF. Call `game.deinit()` when you're done. See the [API guide](docs/API.md) for parsing, writing, parser limits, and error locations.

## Scope

Input uses strict SAN and UTF-8 without a BOM. Export preserves the game tree, not the original whitespace or spelling of annotations.

The scope overlaps with [python-chess](https://github.com/niklasf/python-chess) for standard chess and PGN. This is a separate Zig library, not a port or a drop-in replacement. It does not include variant rules, an engine or engine protocol client, opening-book probing, or tablebases.

[Project provenance](PROVENANCE.md)
