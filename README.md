# zig-pgn

A small, dependency-free Zig package for standard chess games. Read and write PGN with legal-move checking, nested variations, comments and annotations. No engine, database, network or GUI is required.

## Try it

Use **Zig 0.17.1**, the tested version.

```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
cd consumer
zig build test --summary all
zig build run
```

The [example](consumer/main.zig) imports a short PGN, promotes `1...c5` to the main line, writes the game, and reads it back to verify that both replies and the comment survived. The consumer has its own package manifest and uses only the library's public imports.

The ReleaseSafe suite checks the standard starting and Kiwipete positions through four half-moves. Targeted regression tests cover checks, pins, castling, en passant and promotion.

### Use in another Zig project

For a local checkout, set `.dependencies.zig_pgn = .{ .path = "../zig-pgn" }` in `build.zig.zon`, adjusting the relative path. Then add the modules to your build:

```zig
const dep = b.dependency("zig_pgn", .{ .target = target, .optimize = optimize });
root_module.addImport("chess", dep.module("chess"));
root_module.addImport("pgn", dep.module("pgn"));
```

`pgn.Parser.next(allocator)` borrows a `std.Io.Reader` and returns one game at a time; call `game.deinit()` after use. Inspect `parser.diagnostic` after an import error for its location and reason. `pgn.write(game, writer)` exports to a `std.Io.Writer`. Import `chess` for standard-chess positions, legal moves, FEN, SAN and UCI move notation.

The parser checks SAN strictly. Use ASCII or UTF-8 **without a BOM**; a leading UTF-8 signature is not recognized. Export normalizes notation and whitespace, so a round trip preserves the game tree rather than the original bytes. The package does not promise API compatibility beyond the tested Zig version.

## По-русски

`zig-pgn` читает и записывает шахматные партии в PGN: проверяет допустимость ходов, сохраняет вложенные варианты, комментарии и знаки оценки. Не нужны Stockfish, база данных или интернет. Нужен **Zig 0.17.1**.

В корне запусти `zig build test`. Из каталога `consumer` команда `zig build run` покажет, как сделать `1...c5` главной линией, не потеряв ответ `1...e5` и комментарий. `zig build test` там же проверит результат от лица отдельного приложения. Импорты: `@import("pgn")` для партий и `@import("chess")` для позиций и ходов. Если файл не читается, проверь, что он сохранён в UTF-8 без BOM.

[Происхождение и условия этой копии](PROVENANCE.md) / [Provenance and distribution](PROVENANCE.md).
