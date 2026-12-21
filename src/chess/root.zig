const std = @import("std");

pub const START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -";
pub const Bitboard = u64;
pub const Square = u6;
pub const Color = enum(u1) {
    white,
    black,
    pub fn other(self: Color) Color {
        return if (self == .white) .black else .white;
    }
};
pub const Kind = enum(u3) { pawn, knight, bishop, rook, queen, king };
pub const Piece = packed struct {
    kind: Kind,
    color: Color,
};
pub const Move = struct {
    from: Square,
    to: Square,
    promote: ?Kind = null,

    pub fn parse(text: []const u8) !Move {
        if (text.len != 4 and text.len != 5) return error.InvalidUci;
        return .{
            .from = parseSquare(text[0..2]) catch return error.InvalidUci,
            .to = parseSquare(text[2..4]) catch return error.InvalidUci,
            .promote = if (text.len == 4) null else switch (text[4]) {
                'q' => .queen,
                'r' => .rook,
                'b' => .bishop,
                'n' => .knight,
                else => return error.InvalidUci,
            },
        };
    }

    pub fn uci(self: Move) Text(5) {
        const from = coordinate(self.from);
        const to = coordinate(self.to);
        var result: Text(5) = .{ .bytes = .{ from[0], from[1], to[0], to[1], 0 }, .len = 4 };
        if (self.promote) |kind| {
            result.bytes[4] = "pnbrqk"[@backingInt(kind)];
            result.len = 5;
        }
        return result;
    }
};

pub fn Text(comptime capacity: usize) type {
    return struct {
        bytes: [capacity]u8 = undefined,
        len: usize = 0,
        pub fn slice(self: *const @This()) []const u8 {
            return self.bytes[0..self.len];
        }
        fn push(self: *@This(), byte: u8) void {
            self.bytes[self.len] = byte;
            self.len += 1;
        }
        fn append(self: *@This(), value: []const u8) void {
            @memcpy(self.bytes[self.len..][0..value.len], value);
            self.len += value.len;
        }
    };
}

pub fn bit(square: Square) Bitboard {
    return @as(Bitboard, 1) << square;
}
pub fn coordinate(square: Square) [2]u8 {
    return .{ 'a' + @as(u8, square % 8), '1' + @as(u8, square / 8) };
}
pub fn parseSquare(text: []const u8) !Square {
    if (text.len != 2 or text[0] < 'a' or text[0] > 'h' or text[1] < '1' or text[1] > '8')
        return error.InvalidSquare;
    return @intCast((text[0] - 'a') + 8 * (text[1] - '1'));
}
fn step(square: Square, df: i8, dr: i8) ?Square {
    const file = @as(i8, square % 8) + df;
    const rank = @as(i8, square / 8) + dr;
    if (file < 0 or file >= 8 or rank < 0 or rank >= 8) return null;
    return @intCast(file + 8 * rank);
}
const directions = [8][2]i8{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 }, .{ 1, 1 }, .{ -1, 1 }, .{ 1, -1 }, .{ -1, -1 } };
const jumps = [8][2]i8{ .{ 1, 2 }, .{ -1, 2 }, .{ 1, -2 }, .{ -1, -2 }, .{ 2, 1 }, .{ 2, -1 }, .{ -2, 1 }, .{ -2, -1 } };
fn leap(square: Square, deltas: []const [2]i8) Bitboard {
    var result: Bitboard = 0;
    for (deltas) |delta| if (step(square, delta[0], delta[1])) |to| {
        result |= bit(to);
    };
    return result;
}
fn makeLeaps(comptime deltas: []const [2]i8) [64]Bitboard {
    @setEvalBranchQuota(5000);
    var result: [64]Bitboard = undefined;
    for (&result, 0..) |*mask, square| mask.* = leap(@intCast(square), deltas);
    return result;
}
const kings = makeLeaps(&directions);
const knights = makeLeaps(&jumps);
const white_pawns = makeLeaps(&.{ .{ -1, 1 }, .{ 1, 1 } });
const black_pawns = makeLeaps(&.{ .{ -1, -1 }, .{ 1, -1 } });

pub fn kingMask(square: Square) Bitboard {
    return kings[square];
}
pub fn knightMask(square: Square) Bitboard {
    return knights[square];
}
pub fn pawnMask(square: Square, color: Color) Bitboard {
    return if (color == .white) white_pawns[square] else black_pawns[square];
}

fn makeRays() [64][8]Bitboard {
    @setEvalBranchQuota(18000);
    var masks: [64][8]Bitboard = undefined;
    for (&masks, 0..) |*row, square| {
        for (directions, row) |delta, *mask| mask.* = walk(@intCast(square), delta, 0);
    }
    return masks;
}
fn walk(square: Square, delta: [2]i8, occupied: Bitboard) Bitboard {
    var result: Bitboard = 0;
    var current = square;
    while (step(current, delta[0], delta[1])) |next| {
        result |= bit(next);
        if (occupied & bit(next) != 0) break;
        current = next;
    }
    return result;
}
const rays = makeRays();
pub fn ray(square: Square, direction: u3, occupied: Bitboard) Bitboard {
    const full = rays[square][direction];
    const blockers = full & occupied;
    if (blockers == 0) return full;
    const increasing = [_]bool{ true, false, true, false, true, true, false, false };
    const first: Square = @intCast(if (increasing[direction]) @ctz(blockers) else 63 - @clz(blockers));
    return full & ~rays[first][direction];
}
pub fn between(from: Square, to: Square) Bitboard {
    for (directions, 0..) |_, i| {
        if (rays[from][i] & bit(to) != 0) return rays[from][i] & ~(rays[to][i] | bit(to));
    }
    return 0;
}
fn pop(mask: *Bitboard) Square {
    const square: Square = @intCast(@ctz(mask.*));
    mask.* &= mask.* - 1;
    return square;
}

pub const Undo = struct {
    moved: Piece,
    captured: ?Piece,
    capture_square: Square,
    castling: u4,
    ep: ?Square,
    halfmove: u32,
    fullmove: u32,
};

pub const Moves = struct {
    // At most eight pawn origins can each generate twelve promotions, on top
    // of the geometric moves of the other pieces. Keep room for composed FENs.
    entries: [512]Move = undefined,
    len: usize = 0,
    pub fn slice(self: *const Moves) []const Move {
        return self.entries[0..self.len];
    }
    fn add(self: *Moves, move: Move) void {
        self.entries[self.len] = move;
        self.len += 1;
    }
    fn addPawn(self: *Moves, from: Square, to: Square) void {
        if (to / 8 == 0 or to / 8 == 7) {
            for ([_]Kind{ .queen, .rook, .bishop, .knight }) |kind|
                self.add(.{ .from = from, .to = to, .promote = kind });
        } else {
            self.add(.{ .from = from, .to = to });
        }
    }
};

const Castle = struct {
    flag: u4,
    king: Square,
    rook: Square,
    transit: Square,
    destination: Square,
    extra: Bitboard = 0,
};
const castles = [4]Castle{
    .{ .flag = 1, .king = 4, .rook = 7, .transit = 5, .destination = 6 },
    .{ .flag = 2, .king = 4, .rook = 0, .transit = 3, .destination = 2, .extra = bit(1) },
    .{ .flag = 4, .king = 60, .rook = 63, .transit = 61, .destination = 62 },
    .{ .flag = 8, .king = 60, .rook = 56, .transit = 59, .destination = 58, .extra = bit(57) },
};

const Threats = struct {
    by: Color,
    orthogonal: Bitboard,
    diagonal: Bitboard,
    knights: Bitboard,
    pawns: Bitboard,
    king: Bitboard,

    fn init(position: *const Position, by: Color) Threats {
        const enemy = position.colors[@backingInt(by)];
        const queens = position.kinds[@backingInt(Kind.queen)];
        return .{
            .by = by,
            .orthogonal = enemy & (position.kinds[@backingInt(Kind.rook)] | queens),
            .diagonal = enemy & (position.kinds[@backingInt(Kind.bishop)] | queens),
            .knights = enemy & position.kinds[@backingInt(Kind.knight)],
            .pawns = enemy & position.kinds[@backingInt(Kind.pawn)],
            .king = enemy & position.kinds[@backingInt(Kind.king)],
        };
    }

    fn leaps(self: Threats, square: Square) Bitboard {
        return (knightMask(square) & self.knights) |
            (pawnMask(square, self.by.other()) & self.pawns) |
            (kingMask(square) & self.king);
    }

    // A surviving slider keeps blockers nonempty after removing the first friendly piece.
    fn first(blockers: Bitboard, comptime dir: u3) Bitboard {
        std.debug.assert(blockers != 0);
        return if (([_]bool{ true, false, true, false, true, true, false, false })[dir])
            blockers & (0 -% blockers)
        else
            bit(@intCast(63 - @clz(blockers)));
    }

    // Occupancy is post-move; removed bits exclude captures from the pre-move enemy sets.
    fn isAttacked(self: Threats, square: Square, occupancy: Bitboard, removed: Bitboard) bool {
        if (self.leaps(square) & ~removed != 0) return true;
        inline for (0..8) |dir| {
            const line = rays[square][dir];
            const sliders = (if (dir < 4) self.orthogonal else self.diagonal) & line & ~removed;
            if (sliders != 0 and first(line & occupancy, dir) & sliders != 0) return true;
        }
        return false;
    }

    const Tactics = struct { checkers: Bitboard, pinned: Bitboard };

    fn tactics(self: Threats, square: Square, own: Bitboard, occupancy: Bitboard) Tactics {
        var result: Tactics = .{ .checkers = self.leaps(square), .pinned = 0 };
        inline for (0..8) |dir| {
            const line = rays[square][dir];
            const sliders = (if (dir < 4) self.orthogonal else self.diagonal) & line;
            if (sliders != 0) {
                const blockers = line & occupancy;
                const nearest = first(blockers, dir);
                result.checkers |= nearest & sliders;
                if (nearest & own != 0 and first(blockers & ~nearest, dir) & sliders != 0)
                    result.pinned |= nearest;
            }
        }
        return result;
    }
};

pub const Position = struct {
    board: [64]?Piece = @splat(null),
    colors: [2]Bitboard = @splat(0),
    kinds: [6]Bitboard = @splat(0),
    turn: Color = .white,
    castling: u4 = 0,
    ep: ?Square = null,
    halfmove: u32 = 0,
    fullmove: u32 = 1,

    pub fn start() Position {
        @setEvalBranchQuota(20000);
        return comptime fromFen(START) catch unreachable;
    }

    fn set(self: *Position, square: Square, piece: ?Piece) void {
        const mask = bit(square);
        if (self.board[square]) |old| {
            self.colors[@backingInt(old.color)] &= ~mask;
            self.kinds[@backingInt(old.kind)] &= ~mask;
        }
        self.board[square] = piece;
        if (piece) |value| {
            self.colors[@backingInt(value.color)] |= mask;
            self.kinds[@backingInt(value.kind)] |= mask;
        }
    }
    pub fn occupied(self: Position) Bitboard {
        return self.colors[0] | self.colors[1];
    }
    pub fn of(self: Position, color: Color, kind: Kind) Bitboard {
        return self.colors[@backingInt(color)] & self.kinds[@backingInt(kind)];
    }
    pub fn king(self: Position, color: Color) Square {
        return @intCast(@ctz(self.of(color, .king)));
    }
    fn attackersWith(self: Position, square: Square, by: Color, occupancy: Bitboard) Bitboard {
        const own = self.colors[@backingInt(by)];
        const orthogonal = own & (self.kinds[@backingInt(Kind.rook)] | self.kinds[@backingInt(Kind.queen)]);
        const diagonal = own & (self.kinds[@backingInt(Kind.bishop)] | self.kinds[@backingInt(Kind.queen)]);
        var result = (knightMask(square) & self.of(by, .knight)) |
            (kingMask(square) & self.of(by, .king)) |
            (pawnMask(square, by.other()) & self.of(by, .pawn));
        for (0..8) |i| {
            result |= ray(square, @intCast(i), occupancy) & (if (i < 4) orthogonal else diagonal);
        }
        return result;
    }
    pub fn attackers(self: Position, square: Square, by: Color) Bitboard {
        return self.attackersWith(square, by, self.occupied());
    }
    pub fn checking(self: Position, color: Color) Bitboard {
        return self.attackers(self.king(color), color.other());
    }
    pub fn inCheck(self: Position) bool {
        return self.checking(self.turn) != 0;
    }
    pub fn pinned(self: Position, color: Color) Bitboard {
        const square = self.king(color);
        const occupied_mask = self.occupied();
        const own = self.colors[@backingInt(color)];
        const enemy = color.other();
        const queen = self.of(enemy, .queen);
        var result: Bitboard = 0;
        for (0..8) |i| {
            const direction: u3 = @intCast(i);
            const first = ray(square, direction, occupied_mask) & own;
            if (first == 0) continue;
            const sliders = queen | self.of(enemy, if (i < 4) .rook else .bishop);
            if (ray(square, direction, occupied_mask & ~first) & sliders != 0) result |= first;
        }
        return result;
    }

    pub fn legalMoves(self: Position) Moves {
        var result: Moves = .{};
        const occupied_mask = self.occupied();
        const own = self.colors[@backingInt(self.turn)];
        const opponent = self.turn.other();
        const enemy_king = self.of(opponent, .king);
        const enemy = self.colors[@backingInt(opponent)] & ~enemy_king;
        const forbidden = own | enemy_king;
        const threats = Threats.init(&self, opponent);
        const king_square = self.king(self.turn);
        const tactics = threats.tactics(king_square, own, occupied_mask);
        const forward: i8 = if (self.turn == .white) 1 else -1;
        const initial_rank: Square = if (self.turn == .white) 1 else 6;
        const ep_square = if (self.ep) |ep| bit(ep) else 0;

        var origins = own;
        while (origins != 0) {
            const from = pop(&origins);
            const from_bit = bit(from);
            const vacant = occupied_mask & ~from_bit;
            const king_move = from == king_square;
            // A normal move outside check can expose the king only by
            // vacating a pinned square. A king move changes the safe square.
            const needs_probe = tactics.checkers != 0 or king_move or tactics.pinned & from_bit != 0;
            const piece = self.board[from].?;
            var destinations: Bitboard = 0;
            switch (piece.kind) {
                .pawn => {
                    // External iteration expects single push, double push, then
                    // captures in ascending square order for each pawn.
                    if (step(from, 0, forward)) |one| {
                        if (occupied_mask & bit(one) == 0) {
                            if (!needs_probe or !threats.isAttacked(king_square, vacant | bit(one), 0))
                                result.addPawn(from, one);
                            if (from / 8 == initial_rank) {
                                const two = step(one, 0, forward).?;
                                if (occupied_mask & bit(two) == 0 and
                                    (!needs_probe or !threats.isAttacked(king_square, vacant | bit(two), 0)))
                                    result.addPawn(from, two);
                            }
                        }
                    }
                    var captures_mask = pawnMask(from, self.turn) & (enemy | ep_square);
                    while (captures_mask != 0) {
                        const to = pop(&captures_mask);
                        const to_bit = bit(to);
                        const en_passant = ep_square == to_bit and occupied_mask & to_bit == 0;
                        // En passant opens a second square and can expose a ray
                        // even when moving a pawn that is not pinned.
                        if (needs_probe or en_passant) {
                            const removed = if (en_passant) bit(from / 8 * 8 + to % 8) else to_bit;
                            const after = (vacant & ~removed) | to_bit;
                            if (threats.isAttacked(king_square, after, removed)) continue;
                        }
                        result.addPawn(from, to);
                    }
                    continue;
                },
                .knight => destinations = knightMask(from),
                .king => destinations = kingMask(from),
                .rook => {
                    inline for (0..4) |dir| destinations |= ray(from, dir, occupied_mask);
                },
                .bishop => {
                    inline for (4..8) |dir| destinations |= ray(from, dir, occupied_mask);
                },
                .queen => {
                    inline for (0..8) |dir| destinations |= ray(from, dir, occupied_mask);
                },
            }
            destinations &= ~forbidden;
            while (destinations != 0) {
                const to = pop(&destinations);
                const to_bit = bit(to);
                if (needs_probe and threats.isAttacked(if (king_move) to else king_square, vacant | to_bit, to_bit))
                    continue;
                result.add(.{ .from = from, .to = to });
            }
        }
        if (self.castling != 0 and tactics.checkers == 0) {
            for (castles) |castle| {
                if (self.castling & castle.flag == 0 or king_square != castle.king) continue;
                if (occupied_mask & (bit(castle.destination) | bit(castle.transit) | castle.extra) != 0) continue;
                if (threats.isAttacked(castle.transit, occupied_mask & ~bit(king_square), 0)) continue;
                const move: Move = .{ .from = king_square, .to = castle.destination };
                // The rook relocation can change attacks on the destination.
                var copy = self;
                _ = copy.applyLegal(move);
                if (copy.checking(self.turn) == 0) result.add(move);
            }
        }
        return result;
    }

    pub fn captured(self: Position, move: Move) ?Piece {
        return self.board[self.captureSquare(move)];
    }
    fn captureSquare(self: Position, move: Move) Square {
        if (self.board[move.from]) |piece| {
            if (piece.kind == .pawn and self.ep == move.to and self.board[move.to] == null) {
                return move.from / 8 * 8 + move.to % 8;
            }
        }
        return move.to;
    }
    pub fn legalCaptures(self: Position) Moves {
        const moves = self.legalMoves();
        var result: Moves = .{};
        for (moves.slice()) |move| if (self.captured(move) != null) {
            result.add(move);
        };
        return result;
    }
    pub fn make(self: *Position, move: Move) !Undo {
        const moves = self.legalMoves();
        for (moves.slice()) |candidate| {
            if (std.meta.eql(move, candidate)) return self.applyLegal(move);
        }
        return error.IllegalMove;
    }

    /// Requires a move enumerated by legalMoves for this exact position.
    pub fn applyLegal(self: *Position, move: Move) Undo {
        const piece = self.board[move.from].?;
        const capture_square = self.captureSquare(move);
        const undo: Undo = .{
            .moved = piece,
            .captured = self.board[capture_square],
            .capture_square = capture_square,
            .castling = self.castling,
            .ep = self.ep,
            .halfmove = self.halfmove,
            .fullmove = self.fullmove,
        };
        self.set(move.from, null);
        self.set(capture_square, null);
        self.set(move.to, .{ .kind = move.promote orelse piece.kind, .color = piece.color });
        for (castles) |castle| {
            if (move.from == castle.king and piece.kind == .king) {
                self.castling &= ~castle.flag;
                if (move.to == castle.destination) {
                    self.set(castle.transit, self.board[castle.rook]);
                    self.set(castle.rook, null);
                }
            }
            if (move.from == castle.rook or capture_square == castle.rook) self.castling &= ~castle.flag;
        }
        self.ep = if (piece.kind == .pawn and @abs(@as(i8, move.from) - @as(i8, move.to)) == 16)
            @intCast((@as(u8, move.from) + @as(u8, move.to)) / 2)
        else
            null;
        self.halfmove = if (piece.kind == .pawn or undo.captured != null) 0 else self.halfmove +| 1;
        if (self.turn == .black) self.fullmove +|= 1;
        self.turn = self.turn.other();
        return undo;
    }
    pub fn unmake(self: *Position, move: Move, undo: Undo) void {
        for (castles) |castle| {
            if (undo.moved.kind == .king and move.from == castle.king and move.to == castle.destination) {
                self.set(castle.rook, self.board[castle.transit]);
                self.set(castle.transit, null);
            }
        }
        self.set(move.to, null);
        self.set(move.from, undo.moved);
        self.set(undo.capture_square, undo.captured);
        self.turn = undo.moved.color;
        self.castling = undo.castling;
        self.ep = undo.ep;
        self.halfmove = undo.halfmove;
        self.fullmove = undo.fullmove;
    }

    pub fn canonicalEp(self: Position) ?Square {
        const ep = self.ep orelse return null;
        var origins = pawnMask(ep, self.turn.other()) & self.of(self.turn, .pawn);
        var copy = self;
        while (origins != 0) {
            const move: Move = .{ .from = pop(&origins), .to = ep };
            const undo = copy.applyLegal(move);
            if (copy.checking(self.turn) == 0) return ep;
            copy.unmake(move, undo);
        }
        return null;
    }

    const fen_pieces: [256]?Piece = blk: {
        var table: [256]?Piece = @splat(null);
        for ("pnbrqk", 0..) |symbol, kind| {
            table[symbol] = .{ .color = .black, .kind = @fromBackingInt(@intCast(kind)) };
            table[std.ascii.toUpper(symbol)] = .{ .color = .white, .kind = @fromBackingInt(@intCast(kind)) };
        }
        break :blk table;
    };

    pub fn fromFen(input: []const u8) !Position {
        if (input.len > 128) return error.InvalidFen;
        var fields = std.mem.tokenizeAny(u8, input, " \t\r\n");
        var position: Position = .{};
        const arrangement = fields.next() orelse return error.InvalidFen;
        var rank: u8 = 7;
        var file: u8 = 0;
        var last_digit = false;
        for (arrangement) |byte| {
            switch (byte) {
                '/' => {
                    if (file != 8 or rank == 0) return error.InvalidFen;
                    file = 0;
                    rank -= 1;
                },
                '1'...'8' => {
                    if (last_digit) return error.InvalidFen;
                    file += byte - '0';
                    if (file > 8) return error.InvalidFen;
                },
                else => {
                    if (file >= 8) return error.InvalidFen;
                    const piece = fen_pieces[byte] orelse return error.InvalidFen;
                    if (piece.kind == .pawn and (rank == 0 or rank == 7)) return error.InvalidFen;
                    // The square is initially empty, so no old piece masks need clearing.
                    const square: Square = @intCast(rank * 8 + file);
                    position.board[square] = piece;
                    position.colors[@backingInt(piece.color)] |= bit(square);
                    position.kinds[@backingInt(piece.kind)] |= bit(square);
                    file += 1;
                },
            }
            last_digit = std.ascii.isDigit(byte);
        }
        if (file != 8 or rank != 0) return error.InvalidFen;
        for ([_]Color{ .white, .black }) |color| {
            if (@popCount(position.of(color, .king)) != 1 or
                @popCount(position.of(color, .pawn)) > 8 or
                @popCount(position.colors[@backingInt(color)]) > 16) return error.InvalidPosition;
        }
        const side = fields.next() orelse return error.InvalidFen;
        if (side.len != 1) return error.InvalidFen;
        position.turn = switch (side[0]) {
            'w' => .white,
            'b' => .black,
            else => return error.InvalidFen,
        };
        if (position.checking(position.turn.other()) != 0) return error.InvalidPosition;
        const rights = fields.next() orelse return error.InvalidFen;
        if (!std.mem.eql(u8, rights, "-")) {
            for (rights) |byte| {
                const index = std.mem.indexOfScalar(u8, "KQkq", byte) orelse return error.InvalidFen;
                const castle = castles[index];
                const color: Color = if (index < 2) .white else .black;
                if (position.castling & castle.flag != 0) return error.InvalidFen;
                if (position.of(color, .king) & bit(castle.king) == 0 or
                    position.of(color, .rook) & bit(castle.rook) == 0) return error.InvalidPosition;
                position.castling |= castle.flag;
            }
        }
        const ep_text = fields.next() orelse return error.InvalidFen;
        if (!std.mem.eql(u8, ep_text, "-")) {
            const ep = parseSquare(ep_text) catch return error.InvalidFen;
            if (ep / 8 != (if (position.turn == .white) @as(Square, 5) else 2) or position.board[ep] != null)
                return error.InvalidPosition;
            const forward: i8 = if (position.turn == .white) 1 else -1;
            if (position.of(position.turn.other(), .pawn) & bit(step(ep, 0, -forward).?) == 0 or
                position.board[step(ep, 0, forward).?] != null) return error.InvalidPosition;
            position.ep = ep;
        }
        if (fields.next()) |half| {
            const full = fields.next() orelse return error.InvalidFen;
            position.halfmove = try counter(half);
            position.fullmove = try counter(full);
            if (position.fullmove == 0 or fields.next() != null) return error.InvalidFen;
        }
        return position;
    }
    fn counter(value: []const u8) !u32 {
        for (value) |digit| if (!std.ascii.isDigit(digit)) return error.InvalidFen;
        return std.fmt.parseInt(u32, value, 10) catch return error.InvalidFen;
    }
    fn writeFen(self: Position, out: *Text(128), ep: ?Square) void {
        for (0..8) |row| {
            var empty: u8 = 0;
            for (0..8) |file| {
                if (self.board[(7 - row) * 8 + file]) |piece| {
                    if (empty > 0) out.push('0' + empty);
                    empty = 0;
                    const symbol = "pnbrqk"[@backingInt(piece.kind)];
                    out.push(if (piece.color == .white) std.ascii.toUpper(symbol) else symbol);
                } else empty += 1;
            }
            if (empty > 0) out.push('0' + empty);
            if (row < 7) out.push('/');
        }
        out.append(if (self.turn == .white) " w " else " b ");
        if (self.castling == 0) out.push('-');
        for (castles, "KQkq") |castle, letter| {
            if (self.castling & castle.flag != 0) out.push(letter);
        }
        out.push(' ');
        if (ep) |square| out.append(&coordinate(square)) else out.push('-');
    }
    pub fn key(self: Position) Text(128) {
        var out: Text(128) = .{};
        self.writeFen(&out, self.canonicalEp());
        return out;
    }
    pub fn fen(self: Position) Text(128) {
        var out: Text(128) = .{};
        self.writeFen(&out, self.ep);
        out.len += (std.fmt.bufPrint(out.bytes[out.len..], " {d} {d}", .{ self.halfmove, self.fullmove }) catch unreachable).len;
        return out;
    }
    fn hashCanonicalKey(key_text: []const u8) u64 {
        return std.hash.Wyhash.hash(0, key_text);
    }
    pub fn hash(self: Position) u64 {
        const normal = self.key();
        return hashCanonicalKey(normal.slice());
    }
};

pub fn perft(position: *Position, depth: u8) u64 {
    if (depth == 0) return 1;
    const moves = position.legalMoves();
    if (depth == 1) return moves.len;
    var total: u64 = 0;
    for (moves.slice()) |move| {
        const undo = position.applyLegal(move);
        total += perft(position, depth - 1);
        position.unmake(move, undo);
    }
    return total;
}

test "initial position, FEN piece decoding, and history keys preserve public semantics" {
    const initial = Position.start();
    try std.testing.expectEqualDeep(try Position.fromFen(START), initial);
    for ([_]u8{ 0, 'X', 'x', 0x80, 0xff }) |invalid| {
        const prefix = "7k/8/8/8/8/8/8/3K";
        var malformed = (prefix ++ "R3 w - -").*;
        malformed[prefix.len] = invalid;
        try std.testing.expectError(error.InvalidFen, Position.fromFen(&malformed));
    }
    const allocator = std.testing.allocator;
    var history = try History.init(allocator, initial);
    defer history.deinit(allocator);
    const mv = try Move.parse("e2e4");
    try history.push(allocator, mv);
    const key = history.position.key();
    try std.testing.expectEqualStrings(key.slice(), history.keyAt(1).?);
    try std.testing.expectEqual(history.position.hash(), history.entries.items[1].hash);
    history.position = try Position.fromFen("7k/8/8/8/8/8/8/K7 w - -");
    try std.testing.expectEqual(@as(usize, 0), history.repetitions());
}

test "coordinates, pieces and geometry" {
    const position = Position.start();
    try std.testing.expectEqual(16, @popCount(position.colors[0]));
    try std.testing.expectEqual(16, @popCount(position.colors[1]));
    try std.testing.expectEqual(0, position.colors[0] & position.colors[1]);
    try std.testing.expectEqual(bit(10) | bit(17), knightMask(0));
    try std.testing.expectEqual(bit(17), pawnMask(8, .white));
    try std.testing.expectEqual(bit(14), pawnMask(23, .black));
    try std.testing.expectEqual(6, @popCount(between(0, 63)));
    var random = std.Random.DefaultPrng.init(1234);
    for (0..64) |i| {
        const square: Square = @intCast(i);
        try std.testing.expectEqual(square, try parseSquare(&coordinate(square)));
        for (0..16) |_| {
            const occupied_mask = random.random().int(u64);
            for (directions, 0..) |delta, j| {
                try std.testing.expectEqual(walk(square, delta, occupied_mask), ray(square, @intCast(j), occupied_mask));
            }
        }
    }
}

const kiwipete = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq -";

test "canonical keys and en passant legality" {
    const forbidden = [_][]const u8{
        "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
        "k3r3/8/8/3pP3/8/8/8/4K3 w - d6 7 12",
    };
    for (forbidden) |fen_text| {
        var position = try Position.fromFen(fen_text);
        const key = position.key();
        try std.testing.expect(std.mem.endsWith(u8, key.slice(), " -"));
        const again = (try Position.fromFen(key.slice())).key();
        try std.testing.expectEqualStrings(key.slice(), again.slice());
        const original = position;
        try std.testing.expectError(error.IllegalMove, position.make(try Move.parse("e5d6")));
        try std.testing.expectEqualDeep(original, position);
    }
    var legal = try Position.fromFen("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 5");
    try std.testing.expectEqual(43, legal.canonicalEp().?);
    const move = try Move.parse("e5d6");
    try std.testing.expectEqual(Piece{ .kind = .pawn, .color = .black }, legal.captured(move).?);
    _ = try legal.make(move);
    try std.testing.expectError(error.InvalidPosition, Position.fromFen("8/8/8/8/8/8/8/8 w - -"));
    const start = Position.start();
    const same = try Position.fromFen(START ++ " 19 25");
    try std.testing.expectEqual(start.hash(), same.hash());
}

test "perft and reversible moves" {
    const positions = [_][]const u8{ START, kiwipete };
    const counts = [_][4]u64{ .{ 20, 400, 8902, 197281 }, .{ 48, 2039, 97862, 4085603 } };
    for (positions, counts) |fen_text, expected| {
        var position = try Position.fromFen(fen_text);
        const original = position;
        const before_hash = position.hash();
        const moves = position.legalMoves();
        for (moves.slice()) |move| {
            const undo = try position.make(move);
            position.unmake(move, undo);
            try std.testing.expectEqualDeep(original, position);
            try std.testing.expectEqual(before_hash, position.hash());
        }
        const max_depth = if (@import("builtin").mode == .debug) @as(usize, 3) else 4;
        for (expected[0..max_depth], 1..) |count, depth| {
            try std.testing.expectEqual(count, perft(&position, @intCast(depth)));
            try std.testing.expectEqualDeep(original, position);
        }
    }
}

pub const San = Text(12);

fn sanWithMoves(position: Position, move: Move, moves: []const Move) San {
    const piece = position.board[move.from].?;
    var out: San = .{};
    const castle = piece.kind == .king and @abs(@as(i8, move.to) - @as(i8, move.from)) == 2;
    if (castle) {
        out.append(if (move.to > move.from) "O-O" else "O-O-O");
    } else {
        const capture = position.captured(move) != null;
        const origin = coordinate(move.from);
        if (piece.kind == .pawn) {
            if (capture) out.push(origin[0]);
        } else {
            out.push("PNBRQK"[@backingInt(piece.kind)]);
            var disambiguate = false;
            var same_file = false;
            var same_rank = false;
            const peers = position.of(piece.color, piece.kind) & ~bit(move.from);
            const possible = switch (piece.kind) {
                .knight => peers & knightMask(move.to),
                .king => peers & kingMask(move.to),
                else => peers,
            };
            if (possible != 0) for (moves) |other| {
                if (other.from == move.from or other.to != move.to or position.board[other.from].?.kind != piece.kind) continue;
                disambiguate = true;
                same_file = same_file or other.from % 8 == move.from % 8;
                same_rank = same_rank or other.from / 8 == move.from / 8;
            };
            if (disambiguate) {
                if (!same_file or same_rank) out.push(origin[0]);
                if (same_file) out.push(origin[1]);
            }
        }
        if (capture) out.push('x');
        out.append(&coordinate(move.to));
        if (move.promote) |kind| {
            out.push('=');
            out.push("PNBRQK"[@backingInt(kind)]);
        }
    }
    var next = position;
    _ = next.applyLegal(move);
    if (next.inCheck()) out.push(if (next.legalMoves().len == 0) '#' else '+');
    return out;
}

pub fn formatSan(position: Position, move: Move) !San {
    const moves = position.legalMoves();
    for (moves.slice()) |legal| if (std.meta.eql(move, legal)) {
        return sanWithMoves(position, move, moves.slice());
    };
    return error.IllegalMove;
}

pub fn parseSan(position: Position, text: []const u8) !Move {
    if (text.len < 2 or text.len > 9) return error.InvalidSan;
    // The destination and piece only narrow candidates; the final canonical match decides.
    var body = text;
    if (body[body.len - 1] == '+' or body[body.len - 1] == '#') body = body[0 .. body.len - 1];
    const castle = body[0] == 'O';
    const kind: Kind = switch (body[0]) {
        'a'...'h' => .pawn,
        'N' => .knight,
        'B' => .bishop,
        'R' => .rook,
        'Q' => .queen,
        'K', 'O' => .king,
        else => return error.InvalidSan,
    };
    var promotion: ?Kind = null;
    const dest: ?Square = if (castle) blk: {
        if (!std.mem.eql(u8, body, "O-O") and !std.mem.eql(u8, body, "O-O-O")) return error.InvalidSan;
        break :blk null;
    } else blk: {
        if (body.len >= 4 and body[body.len - 2] == '=') {
            promotion = switch (body[body.len - 1]) {
                'N' => .knight,
                'B' => .bishop,
                'R' => .rook,
                'Q' => .queen,
                else => return error.InvalidSan,
            };
            body = body[0 .. body.len - 2];
        }
        if (body.len < 2) return error.InvalidSan;
        break :blk parseSquare(body[body.len - 2 ..]) catch return error.InvalidSan;
    };
    const pieces = position.of(position.turn, kind);
    const moves = position.legalMoves();
    for (moves.slice()) |move| {
        if (dest) |square| {
            if (move.to != square) continue;
        } else if (@abs(@as(i8, move.to) - @as(i8, move.from)) != 2) continue;
        if (move.promote != promotion or pieces & bit(move.from) == 0) continue;
        const san = sanWithMoves(position, move, moves.slice());
        if (std.mem.eql(u8, san.slice(), text)) return move;
    }
    return error.InvalidSan;
}

test "strict SAN candidate filtering retains full disambiguation and exact suffixes" {
    const triple = try Position.fromFen("8/7k/8/8/8/Q7/8/Q1Q1K3 w - -");
    try std.testing.expectEqualDeep(try Move.parse("a1c3"), try parseSan(triple, "Qa1c3"));
    for ([_][]const u8{ "Qc3", "Qac3", "Q1c3", "Qa1xc3" }) |token|
        try std.testing.expectError(error.InvalidSan, parseSan(triple, token));

    const capture = try Position.fromFen("1n5k/P7/8/8/8/8/8/4K3 w - -");
    try std.testing.expectEqualDeep(try Move.parse("a7b8q"), try parseSan(capture, "axb8=Q+"));
    try std.testing.expectEqualDeep(try Move.parse("a7b8n"), try parseSan(capture, "axb8=N"));
    for ([_][]const u8{ "axb8=Q", "b8=Q+", "axb8=q+", "axb8=N+" }) |token|
        try std.testing.expectError(error.InvalidSan, parseSan(capture, token));

    const mate = try Position.fromFen("7k/8/6K1/8/8/8/8/4Q3 w - -");
    try std.testing.expectEqualDeep(try Move.parse("e1e8"), try parseSan(mate, "Qe8#"));
    try std.testing.expectError(error.InvalidSan, parseSan(mate, "Qe8+"));
    try std.testing.expectError(error.InvalidSan, parseSan(mate, "Qe8"));

    const castles_pos = try Position.fromFen("4k2r/8/8/8/8/8/8/R3K2R w KQk -");
    try std.testing.expectEqualDeep(try Move.parse("e1c1"), try parseSan(castles_pos, "O-O-O"));
    try std.testing.expectError(error.InvalidSan, parseSan(castles_pos, "0-0-0"));
    try std.testing.expectError(error.InvalidSan, parseSan(castles_pos, "O-O#"));
}

/// Returns one SAN per input move. On error the caller can inspect failure_ply.
pub fn uciSequence(
    allocator: std.mem.Allocator,
    root: Position,
    tokens: []const []const u8,
    failure_ply: *?usize,
) ![]San {
    failure_ply.* = null;
    const result = try allocator.alloc(San, tokens.len);
    errdefer allocator.free(result);
    var position = root;
    for (tokens, result, 0..) |token, *san, ply| {
        errdefer failure_ply.* = ply;
        const move = try Move.parse(token);
        san.* = try formatSan(position, move);
        _ = position.applyLegal(move);
    }
    return result;
}

pub const NullUndo = struct {
    ep: ?Square,
    halfmove: u32,
    fullmove: u32,
};

pub fn passForAnalysis(position: *Position) !NullUndo {
    if (position.inCheck()) return error.InCheck;
    const undo: NullUndo = .{ .ep = position.ep, .halfmove = position.halfmove, .fullmove = position.fullmove };
    position.ep = null;
    position.halfmove +|= 1;
    if (position.turn == .black) position.fullmove +|= 1;
    position.turn = position.turn.other();
    return undo;
}

pub fn unpass(position: *Position, undo: NullUndo) void {
    position.turn = position.turn.other();
    position.ep = undo.ep;
    position.halfmove = undo.halfmove;
    position.fullmove = undo.fullmove;
}

pub fn insufficientMaterial(position: Position) bool {
    if (position.kinds[@backingInt(Kind.pawn)] | position.kinds[@backingInt(Kind.rook)] |
        position.kinds[@backingInt(Kind.queen)] != 0) return false;
    const bishops = position.kinds[@backingInt(Kind.bishop)];
    const all_knights = position.kinds[@backingInt(Kind.knight)];
    if (@popCount(bishops | all_knights) <= 1) return true;
    const dark: u64 = 0xaa55aa55aa55aa55;
    return all_knights == 0 and (bishops & dark == 0 or bishops & ~dark == 0);
}

pub const GameStatus = struct {
    end: enum { playing, checkmate, stalemate, dead_position, fivefold, seventy_five_moves },
    claim_threefold: bool = false,
    claim_fifty_moves: bool = false,
};

const HistoryEntry = struct { key: Text(128), hash: u64, step: ?struct { move: Move, undo: Undo } };
pub const History = struct {
    position: Position,
    entries: std.ArrayList(HistoryEntry) = .empty,

    pub fn init(allocator: std.mem.Allocator, position: Position) !History {
        var self: History = .{ .position = position };
        const key = position.key();
        try self.entries.append(allocator, .{ .key = key, .hash = Position.hashCanonicalKey(key.slice()), .step = null });
        return self;
    }
    pub fn deinit(self: *History, allocator: std.mem.Allocator) void {
        self.entries.deinit(allocator);
        self.* = undefined;
    }
    pub fn push(self: *History, allocator: std.mem.Allocator, move: Move) !void {
        const undo = try self.position.make(move);
        errdefer self.position.unmake(move, undo);
        const key = self.position.key();
        try self.entries.append(allocator, .{
            .key = key,
            .hash = Position.hashCanonicalKey(key.slice()),
            .step = .{ .move = move, .undo = undo },
        });
    }
    pub fn popMove(self: *History) ?Move {
        if (self.entries.items.len < 2) return null;
        const entry = self.entries.pop().?.step.?;
        self.position.unmake(entry.move, entry.undo);
        return entry.move;
    }
    pub fn repetitions(self: History) usize {
        const key = self.position.key();
        const hash = Position.hashCanonicalKey(key.slice());
        var count: usize = 0;
        for (self.entries.items) |*entry| {
            if (entry.hash == hash and std.mem.eql(u8, entry.key.slice(), key.slice())) count += 1;
        }
        return count;
    }
    pub fn keyAt(self: History, ply: usize) ?[]const u8 {
        if (ply >= self.entries.items.len) return null;
        return self.entries.items[ply].key.slice();
    }
    pub fn status(self: History) GameStatus {
        if (self.position.legalMoves().len == 0)
            return .{ .end = if (self.position.inCheck()) .checkmate else .stalemate };
        if (insufficientMaterial(self.position)) return .{ .end = .dead_position };
        const repetitions_count = self.repetitions();
        if (repetitions_count >= 5) return .{ .end = .fivefold };
        if (self.position.halfmove >= 150) return .{ .end = .seventy_five_moves };
        return .{
            .end = .playing,
            .claim_threefold = repetitions_count >= 3,
            .claim_fifty_moves = self.position.halfmove >= 100,
        };
    }
};

test "strict SAN, rollover and repetition history" {
    const allocator = std.testing.allocator;
    var failure: ?usize = undefined;
    const sequence = try uciSequence(allocator, Position.start(), &.{ "f2f3", "e7e5", "g2g4", "d8h4" }, &failure);
    defer allocator.free(sequence);
    for (sequence, [_][]const u8{ "f3", "e5", "g4", "Qh4#" }) |*actual, expected|
        try std.testing.expectEqualStrings(expected, actual.slice());
    try std.testing.expectError(error.IllegalMove, uciSequence(allocator, Position.start(), &.{ "e2e4", "e7e4" }, &failure));
    try std.testing.expectEqual(1, failure.?);
    const ambiguous = try Position.fromFen("7k/8/8/8/8/8/8/1N2KN2 w - -");
    try std.testing.expectError(error.InvalidSan, parseSan(ambiguous, "Nd2"));
    try std.testing.expectEqual(1, (try parseSan(ambiguous, "Nbd2")).from);
    try std.testing.expectEqual(5, (try parseSan(ambiguous, "Nfd2")).from);
    const promotion = try Position.fromFen("7k/P7/8/8/8/8/8/4K3 w - -");
    try std.testing.expectEqual(.queen, (try parseSan(promotion, "a8=Q+")).promote.?);
    try std.testing.expectEqual(.knight, (try parseSan(promotion, "a8=N")).promote.?);
    try std.testing.expectError(error.InvalidSan, parseSan(promotion, "a8=Q"));
    var history = try History.init(allocator, Position.start());
    defer history.deinit(allocator);
    for (0..4) |cycle| {
        for ([_][]const u8{ "Nf3", "Nf6", "Ng1", "Ng8" }) |token| {
            try history.push(allocator, try parseSan(history.position, token));
        }
        try std.testing.expectEqual(cycle + 2, history.repetitions());
        if (cycle == 1) {
            try std.testing.expect(history.status().claim_threefold);
            try std.testing.expectEqual(.playing, history.status().end);
        }
    }
    try std.testing.expectEqual(.fivefold, history.status().end);
    _ = history.popMove();
    try std.testing.expectEqual(.playing, history.status().end);
    for ([_]Position{ Position.start(), try Position.fromFen(kiwipete), ambiguous, promotion }) |position| {
        const moves = position.legalMoves();
        for (moves.slice()) |move| {
            const san = try formatSan(position, move);
            const uci = move.uci();
            try std.testing.expectEqualDeep(move, try parseSan(position, san.slice()));
            try std.testing.expectEqualDeep(move, try Move.parse(uci.slice()));
        }
    }
    var position = try Position.fromFen("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 5");
    const original = position;
    const undo = try passForAnalysis(&position);
    try std.testing.expectEqual(null, position.ep);
    unpass(&position, undo);
    try std.testing.expectEqualDeep(original, position);
    var checked = try Position.fromFen("4k3/8/8/1B6/8/8/8/4K3 b - -");
    try std.testing.expectError(error.InCheck, passForAnalysis(&checked));
}
