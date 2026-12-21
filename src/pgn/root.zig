const std = @import("std");
const chess = @import("chess");

pub const Location = struct { byte: usize = 0, line: usize = 1, column: usize = 1 };
pub const Diagnostic = struct { location: Location, reason: Reason };
pub const Reason = enum {
    read_failed,
    invalid_utf8,
    invalid_tag,
    invalid_start,
    invalid_move,
    invalid_number,
    invalid_nag,
    invalid_variation,
    invalid_result,
    missing_result,
    byte_budget,
    token_budget,
    tag_budget,
    node_budget,
    ply_budget,
    nesting_budget,
};
pub const Limits = struct {
    bytes: usize = 2 * 1024 * 1024,
    token: usize = 64 * 1024,
    tags: usize = 128,
    nodes: usize = 4096,
    plies: usize = 300,
    nesting: usize = 32,
    pub const repertoire: Limits = .{ .nodes = 500, .plies = 20 };
};
pub const Result = enum {
    white,
    black,
    draw,
    ongoing,
    pub fn text(self: Result) []const u8 {
        return switch (self) {
            .white => "1-0",
            .black => "0-1",
            .draw => "1/2-1/2",
            .ongoing => "*",
        };
    }
    fn parse(value: []const u8) ?Result {
        for ([_]Result{ .white, .black, .draw, .ongoing }) |result| {
            if (std.mem.eql(u8, result.text(), value)) return result;
        }
        return null;
    }
};
pub const Tag = struct { name: []const u8, value: []const u8 };
pub const Annotation = union(enum) { brace: []const u8, line: []const u8, nag: u8 };
pub const Node = struct {
    move: ?chess.Move,
    san: ?chess.San,
    children: std.ArrayList(usize) = .empty,
    annotations: std.ArrayList(Annotation) = .empty,
    leading: std.ArrayList(Annotation) = .empty,
};
pub const Game = struct {
    arena: std.heap.ArenaAllocator,
    tags: std.ArrayList(Tag) = .empty,
    nodes: std.ArrayList(Node) = .empty,
    start: chess.Position,
    result: Result = .ongoing,
    trailing: std.ArrayList(Annotation) = .empty,

    pub fn deinit(self: *Game) void {
        self.arena.deinit();
        self.* = undefined;
    }
    pub fn tag(self: Game, name: []const u8) ?[]const u8 {
        for (self.tags.items) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return entry.value;
        }
        return null;
    }
};

pub const Parser = struct {
    reader: *std.Io.Reader,
    limits: Limits = .{},
    diagnostic: ?Diagnostic = null,
    location: Location = .{},
    begin: usize = 0,

    fn fail(self: *Parser, location: Location, reason: Reason) error{InvalidPgn} {
        self.diagnostic = .{ .location = location, .reason = reason };
        return error.InvalidPgn;
    }
    fn peek(self: *Parser) !?u8 {
        return self.reader.peekByte() catch |err| switch (err) {
            error.EndOfStream => null,
            error.ReadFailed => self.fail(self.location, .read_failed),
        };
    }
    fn take(self: *Parser) !?u8 {
        const byte = (try self.peek()) orelse return null;
        if (self.location.byte - self.begin >= self.limits.bytes) return self.fail(self.location, .byte_budget);
        self.reader.toss(1);
        self.location.byte += 1;
        if (byte == '\n') {
            self.location.line += 1;
            self.location.column = 1;
        } else self.location.column += 1;
        return byte;
    }
    fn skipSpace(self: *Parser) !void {
        while (try self.peek()) |byte| {
            if (!std.ascii.isWhitespace(byte)) break;
            _ = try self.take();
        }
    }
    fn need(self: *Parser, wanted: u8, location: Location) !void {
        if (try self.take() != wanted) return self.fail(location, .invalid_tag);
    }
    fn appendByte(self: *Parser, allocator: std.mem.Allocator, list: *std.ArrayList(u8), byte: u8) !void {
        if (list.items.len == self.limits.token) return self.fail(self.location, .token_budget);
        try list.append(allocator, byte);
    }
    fn utf8(self: *Parser, bytes: []const u8, location: Location) ![]const u8 {
        if (!std.unicode.utf8ValidateSlice(bytes)) return self.fail(location, .invalid_utf8);
        return bytes;
    }
    fn readTag(self: *Parser, allocator: std.mem.Allocator) !Tag {
        const location = self.location;
        try self.need('[', location);
        try self.skipSpace();
        var name: std.ArrayList(u8) = .empty;
        while (try self.peek()) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '_') break;
            try self.appendByte(allocator, &name, (try self.take()).?);
        }
        if (name.items.len == 0) return self.fail(location, .invalid_tag);
        try self.skipSpace();
        try self.need('"', location);
        var value: std.ArrayList(u8) = .empty;
        while (true) {
            const byte = (try self.take()) orelse return self.fail(location, .invalid_tag);
            switch (byte) {
                '"' => break,
                '\r', '\n' => return self.fail(location, .invalid_tag),
                '\\' => {
                    const escaped = (try self.take()) orelse return self.fail(location, .invalid_tag);
                    if (escaped != '\\' and escaped != '"') return self.fail(location, .invalid_tag);
                    try self.appendByte(allocator, &value, escaped);
                },
                else => try self.appendByte(allocator, &value, byte),
            }
        }
        try self.skipSpace();
        try self.need(']', location);
        return .{ .name = name.items, .value = try self.utf8(value.items, location) };
    }
    fn readComment(self: *Parser, allocator: std.mem.Allocator) !Annotation {
        const location = self.location;
        const brace = try self.take() == '{';
        // Leave refills and budget diagnostics to the scalar path.
        const buffered = self.reader.buffered();
        const bytes_left = self.limits.bytes - (self.location.byte - self.begin);
        const scan = buffered[0..@min(buffered.len, bytes_left, self.limits.token +| 1)];
        const delimiter = if (brace) std.mem.findScalar(u8, scan, '}') else std.mem.findAny(u8, scan, "\r\n");
        if (delimiter) |end| {
            const text = scan[0..end];
            const consumed = end + @intFromBool(brace);
            const copy = try allocator.dupe(u8, text);
            if (std.mem.findScalarLast(u8, text, '\n')) |last| {
                self.location.line += std.mem.countScalar(u8, text, '\n');
                self.location.column = consumed - last;
            } else self.location.column += consumed;
            self.reader.toss(consumed);
            self.location.byte += consumed;
            _ = try self.utf8(copy, location);
            return if (brace) .{ .brace = copy } else .{ .line = copy };
        }
        var value: std.ArrayList(u8) = .empty;
        while (try self.peek()) |byte| {
            if (brace and byte == '}') {
                _ = try self.take();
                return .{ .brace = try self.utf8(value.items, location) };
            }
            if (!brace and (byte == '\r' or byte == '\n')) break;
            try self.appendByte(allocator, &value, (try self.take()).?);
        }
        if (brace) return self.fail(location, .invalid_variation);
        return .{ .line = try self.utf8(value.items, location) };
    }
    fn wordDelimiter(byte: u8) bool {
        return switch (byte) {
            ' ', '\t'...'\r', '[', ']', '{', '}', '(', ')', ';', '$' => true,
            else => false,
        };
    }

    // The token borrows either the reader buffer or scratch; copy it before the next read.
    fn readWord(self: *Parser, allocator: std.mem.Allocator, scratch: *std.ArrayList(u8)) ![]const u8 {
        const buffered = self.reader.buffered();
        const bytes_left = self.limits.bytes - (self.location.byte - self.begin);
        const scan = buffered[0..@min(buffered.len, @min(bytes_left, self.limits.token) +| 1)];
        for (scan, 0..) |byte, i| {
            if (!wordDelimiter(byte)) continue;
            self.reader.toss(i);
            self.location.byte += i;
            self.location.column += i;
            return scan[0..i];
        }
        scratch.clearRetainingCapacity();
        while (try self.peek()) |byte| {
            if (wordDelimiter(byte)) break;
            try self.appendByte(allocator, scratch, (try self.take()).?);
        }
        return scratch.items;
    }
    fn readNag(self: *Parser) !u8 {
        const location = self.location;
        _ = try self.take();
        var value: u8 = 0;
        var count: usize = 0;
        while (try self.peek()) |byte| {
            if (!std.ascii.isDigit(byte)) break;
            _ = try self.take();
            const multiplied = @mulWithOverflow(value, 10);
            const added = @addWithOverflow(multiplied[0], byte - '0');
            if (multiplied[1] != 0 or added[1] != 0 or count == 3)
                return self.fail(location, .invalid_nag);
            value = added[0];
            count += 1;
        }
        if (count == 0) return self.fail(location, .invalid_nag);
        return value;
    }

    /// The caller owns the returned game's arena. The parser borrows its reader.
    pub fn next(self: *Parser, allocator: std.mem.Allocator) !?Game {
        self.diagnostic = null;
        self.begin = self.location.byte;
        try self.skipSpace();
        if (try self.peek() == null) return null;
        var game: Game = .{ .arena = std.heap.ArenaAllocator.init(allocator), .start = chess.Position.start() };
        errdefer game.deinit();
        const arena = game.arena.allocator();
        while (try self.peek() == '[') {
            if (game.tags.items.len >= self.limits.tags) return self.fail(self.location, .tag_budget);
            const location = self.location;
            const entry = try self.readTag(arena);
            if (game.tag(entry.name) != null) return self.fail(location, .invalid_tag);
            try game.tags.append(arena, entry);
            try self.skipSpace();
        }
        if (game.tag("SetUp")) |setup| {
            if (std.mem.eql(u8, setup, "1")) {
                const fen = game.tag("FEN") orelse return self.fail(self.location, .invalid_start);
                game.start = chess.Position.fromFen(fen) catch return self.fail(self.location, .invalid_start);
            } else if (!std.mem.eql(u8, setup, "0") or game.tag("FEN") != null) {
                return self.fail(self.location, .invalid_start);
            }
        } else if (game.tag("FEN") != null) return self.fail(self.location, .invalid_start);
        try game.nodes.append(arena, .{ .move = null, .san = null });
        const Frame = struct {
            position: chess.Position,
            prior: chess.Position,
            parent_of_last: usize = 0,
            current: usize = 0,
            ply: usize = 0,
            played: bool = false,
            needs_move: bool = false,
            leading: std.ArrayList(Annotation) = .empty,
        };
        var frame: Frame = .{ .position = game.start, .prior = game.start };
        var stack: std.ArrayList(Frame) = .empty;
        defer stack.deinit(allocator);
        var scratch: std.ArrayList(u8) = .empty;
        defer scratch.deinit(allocator);
        while (true) {
            try self.skipSpace();
            const location = self.location;
            const byte = (try self.peek()) orelse return self.fail(location, .missing_result);
            switch (byte) {
                '{', ';' => {
                    const comment = try self.readComment(arena);
                    if (!frame.played and stack.items.len != 0) {
                        try frame.leading.append(arena, comment);
                    } else {
                        try game.nodes.items[frame.current].annotations.append(arena, comment);
                    }
                },
                '$' => {
                    if (!frame.played or frame.needs_move) return self.fail(location, .invalid_nag);
                    const nag = try self.readNag();
                    try game.nodes.items[frame.current].annotations.append(arena, .{ .nag = nag });
                },
                '(' => {
                    if (!frame.played or frame.needs_move) return self.fail(location, .invalid_variation);
                    if (stack.items.len >= self.limits.nesting) return self.fail(location, .nesting_budget);
                    _ = try self.take();
                    try stack.append(allocator, frame);
                    frame = .{
                        .position = frame.prior,
                        .prior = frame.prior,
                        .current = frame.parent_of_last,
                        .ply = frame.ply - 1,
                    };
                },
                ')' => {
                    if (!frame.played or frame.needs_move) return self.fail(location, .invalid_variation);
                    frame = stack.pop() orelse return self.fail(location, .invalid_variation);
                    _ = try self.take();
                },
                '[' => return self.fail(location, .missing_result),
                else => {
                    var word = try self.readWord(allocator, &scratch);
                    if (word.len == 0) return self.fail(location, .invalid_move);
                    if (Result.parse(word)) |result| {
                        if (stack.items.len > 0) return self.fail(location, .invalid_variation);
                        if (frame.needs_move) return self.fail(location, .invalid_number);
                        if (game.tag("Result")) |value| {
                            if (Result.parse(value) != result) return self.fail(location, .invalid_result);
                        }
                        game.result = result;
                        while (true) {
                            try self.skipSpace();
                            const next_byte = (try self.peek()) orelse break;
                            if (next_byte != '{' and next_byte != ';') break;
                            try game.trailing.append(arena, try self.readComment(arena));
                        }
                        return game;
                    }
                    if (std.mem.indexOfScalar(u8, word, '.')) |dot| {
                        const number = std.fmt.parseInt(u32, word[0..dot], 10) catch return self.fail(location, .invalid_number);
                        var end = dot;
                        while (end < word.len and word[end] == '.') end += 1;
                        const expected: usize = if (frame.position.turn == .white) 1 else 3;
                        if (number != frame.position.fullmove or end - dot != expected or frame.needs_move)
                            return self.fail(location, .invalid_number);
                        frame.needs_move = true;
                        word = word[end..];
                        if (word.len == 0) continue;
                    }
                    if (frame.ply >= self.limits.plies) return self.fail(location, .ply_budget);
                    if (game.nodes.items.len - 1 >= self.limits.nodes) return self.fail(location, .node_budget);
                    var punctuation: ?u8 = null;
                    const symbols = [_][]const u8{ "!!", "??", "!?", "?!", "!", "?" };
                    const nags = [_]u8{ 3, 4, 5, 6, 1, 2 };
                    for (symbols, nags) |symbol, nag| {
                        if (std.mem.endsWith(u8, word, symbol)) {
                            punctuation = nag;
                            word = word[0 .. word.len - symbol.len];
                            break;
                        }
                    }
                    const move = chess.parseSan(frame.position, word) catch return self.fail(location, .invalid_move);
                    // parseSan already verified the canonical spelling.
                    var san: chess.San = .{};
                    @memcpy(san.bytes[0..word.len], word);
                    san.len = word.len;
                    const index = game.nodes.items.len;
                    try game.nodes.items[frame.current].children.append(arena, index);
                    try game.nodes.append(arena, .{ .move = move, .san = san, .leading = frame.leading });
                    if (punctuation) |nag| try game.nodes.items[index].annotations.append(arena, .{ .nag = nag });
                    frame.leading = .empty;
                    frame.parent_of_last = frame.current;
                    frame.current = index;
                    frame.prior = frame.position;
                    _ = frame.position.applyLegal(move);
                    frame.ply += 1;
                    frame.played = true;
                    frame.needs_move = false;
                },
            }
        }
    }
};

fn writeAnnotations(writer: *std.Io.Writer, annotations: []const Annotation) std.Io.Writer.Error!void {
    for (annotations) |annotation| switch (annotation) {
        .brace => |text| try writer.print("{{{s}}} ", .{text}),
        .line => |text| try writer.print(";{s}\n", .{text}),
        .nag => |nag| try writer.print("${d} ", .{nag}),
    };
}

fn writeNode(
    game: Game,
    writer: *std.Io.Writer,
    node_id: usize,
    alternatives: []const usize,
    color: chess.Color,
    number: u32,
) std.Io.Writer.Error!void {
    var current = node_id;
    var siblings = alternatives;
    var side = color;
    var fullmove = number;
    while (true) {
        const node = game.nodes.items[current];
        try writeAnnotations(writer, node.leading.items);
        try writer.print("{d}{s} {s} ", .{ fullmove, if (side == .white) "." else "...", node.san.?.slice() });
        try writeAnnotations(writer, node.annotations.items);
        for (siblings) |alternative| {
            try writer.writeByte('(');
            try writeNode(game, writer, alternative, &.{}, side, fullmove);
            try writer.writeAll(") ");
        }
        if (node.children.items.len == 0) return;
        current = node.children.items[0];
        siblings = node.children.items[1..];
        if (side == .black) fullmove +|= 1;
        side = side.other();
    }
}

pub fn write(game: Game, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (game.tags.items) |tag| {
        try writer.print("[{s} \"", .{tag.name});
        var start: usize = 0;
        for (tag.value, 0..) |byte, i| {
            if (byte != '"' and byte != '\\') continue;
            try writer.writeAll(tag.value[start..i]);
            try writer.writeByte('\\');
            start = i;
        }
        try writer.writeAll(tag.value[start..]);
        try writer.writeAll("\"]\n");
    }
    if (game.tags.items.len > 0) try writer.writeByte('\n');
    const root = game.nodes.items[0];
    try writeAnnotations(writer, root.annotations.items);
    if (root.children.items.len > 0)
        try writeNode(game, writer, root.children.items[0], root.children.items[1..], game.start.turn, game.start.fullmove);
    try writer.writeAll(game.result.text());
    if (game.trailing.items.len != 0) {
        try writer.writeByte(' ');
        try writeAnnotations(writer, game.trailing.items);
    }
    try writer.writeAll("\n\n");
}

pub const example =
    \\[Event "Тест вариантов"]
    \\[Result "*"]
    \\
    \\1. e4 {центр} (1. d4 d5 (1... Nf6) 2. c4) e5 $1 2. Nf3 Nc6 *
;

test "streaming variants, round trip and black numbering" {
    const allocator = std.testing.allocator;
    var reader = std.Io.Reader.fixed(example ++
        "\n[Event \"A \\\"quoted\\\" name\"]\n[SetUp \"1\"]\n[FEN \"7k/8/8/8/8/8/8/4K3 b - - 0 17\"]\n17... Kg8 ;line\n*");
    var parser: Parser = .{ .reader = &reader };
    var game = (try parser.next(allocator)).?;
    defer game.deinit();
    try std.testing.expectEqualStrings("Тест вариантов", game.tag("Event").?);
    try std.testing.expectEqualSlices(usize, &.{ 1, 2 }, game.nodes.items[0].children.items);
    try std.testing.expectEqualSlices(usize, &.{ 3, 4 }, game.nodes.items[2].children.items);
    var main_length: usize = 0;
    var current: usize = 0;
    while (game.nodes.items[current].children.items.len > 0) {
        current = game.nodes.items[current].children.items[0];
        main_length += 1;
    }
    try std.testing.expectEqual(4, main_length);
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    try write(game, &output.writer);
    var repeated_reader = std.Io.Reader.fixed(output.written());
    var repeated_parser: Parser = .{ .reader = &repeated_reader };
    var repeated = (try repeated_parser.next(allocator)).?;
    defer repeated.deinit();
    for (game.nodes.items, repeated.nodes.items) |node, again| {
        try std.testing.expectEqualDeep(node.move, again.move);
        try std.testing.expectEqualSlices(usize, node.children.items, again.children.items);
        try std.testing.expectEqualDeep(node.annotations.items, again.annotations.items);
    }
    var black = (try parser.next(allocator)).?;
    defer black.deinit();
    try std.testing.expectEqualStrings("A \"quoted\" name", black.tag("Event").?);
    try std.testing.expectEqual(17, black.start.fullmove);
    try std.testing.expectEqual(.black, black.start.turn);
    try std.testing.expectEqualStrings("line", black.nodes.items[1].annotations.items[0].line);
    try std.testing.expectEqual(null, try parser.next(allocator));
}

test "reports the failing token and enforces budgets" {
    const cases = .{
        .{ "[Event \"bad\n", Reason.invalid_tag, Limits{} },
        .{ "1. e4 (1. d4 *", Reason.invalid_variation, Limits{} },
        .{ example, Reason.node_budget, Limits{ .nodes = 1 } },
        .{ example, Reason.ply_budget, Limits{ .plies = 1 } },
        .{ example, Reason.nesting_budget, Limits{ .nesting = 0 } },
    };
    inline for (cases) |item| {
        var reader = std.Io.Reader.fixed(item[0]);
        var parser: Parser = .{ .reader = &reader, .limits = item[2] };
        try std.testing.expectError(error.InvalidPgn, parser.next(std.testing.allocator));
        try std.testing.expectEqual(item[1], parser.diagnostic.?.reason);
        try std.testing.expect(parser.diagnostic.?.location.column > 0);
    }
}

test "normalization is identical across refills and retains borrowed canonical SAN" {
    const allocator = std.testing.allocator;
    const source = "[Event \"x\\\"y\\\\z\"]\n1.e4!{a\nb} e5 (1... c5) * ;tail";
    const expected = "[Event \"x\\\"y\\\\z\"]\n\n1. e4 $1 {a\nb} 1... e5 (1... c5 ) * ;tail\n\n\n";
    for ([_]usize{ 1, 2, 7, 64 }) |size| {
        var fixed = std.Io.Reader.fixed(source);
        var buffer: [64]u8 = undefined;
        var limited = fixed.limited(.unlimited, buffer[0..size]);
        var parser: Parser = .{ .reader = &limited.interface };
        var game = (try parser.next(allocator)).?;
        defer game.deinit();
        try std.testing.expectEqual(@as(?Game, null), try parser.next(allocator));
        var written: std.Io.Writer.Allocating = .init(allocator);
        defer written.deinit();
        try write(game, &written.writer);
        try std.testing.expectEqualStrings(expected, written.written());
    }
}

test "buffered and split comments report precise token and byte budgets" {
    for ([_]usize{ 1, 3, 64 }) |size| {
        const input = "1.e4 {a\nbcd} *";
        for ([_]struct { limits: Limits, reason: Reason, byte: usize, column: usize }{
            .{ .limits = .{ .token = 4 }, .reason = .token_budget, .byte = 11, .column = 4 },
            .{ .limits = .{ .token = 4, .bytes = 10 }, .reason = .byte_budget, .byte = 10, .column = 3 },
            .{ .limits = .{ .bytes = 8 }, .reason = .byte_budget, .byte = 8, .column = 1 },
        }) |case| {
            var fixed = std.Io.Reader.fixed(input);
            var buffer: [64]u8 = undefined;
            var limited = fixed.limited(.unlimited, buffer[0..size]);
            var parser: Parser = .{ .reader = &limited.interface, .limits = case.limits };
            try std.testing.expectError(error.InvalidPgn, parser.next(std.testing.allocator));
            try std.testing.expectEqual(case.reason, parser.diagnostic.?.reason);
            try std.testing.expectEqual(Location{ .byte = case.byte, .line = 2, .column = case.column }, parser.diagnostic.?.location);
        }
    }
}
