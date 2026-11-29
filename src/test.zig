const std = @import("std");
const p = @import("parser.zig");
const config = @import("config.zig");

// Parser tests:
const Parser = p.Parser;

fn initTestParser( arena: *std.heap.ArenaAllocator, src: []const u8) Parser {
    return Parser.init(arena.allocator(), std.testing.allocator, src, @constCast(&config.Config{}));
}

fn expectParseError(src: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var parser = initTestParser(&arena, src);
    try std.testing.expectError(error.SyntaxError, parser.parseAll());
}

fn expectParseError1(src: []const u8, err: anyerror) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var parser = initTestParser(&arena, src);
    try std.testing.expectError(err, parser.parseAll());
}

test "empty file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var parser = initTestParser(&arena, "");
    const ast = try parser.parseAll();

    try std.testing.expectEqual(@as(usize, 0), ast.len);
}

test "tasks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // valid case:
    var parser = initTestParser(&arena, "_test { 'echo test' }");
    const ast = try parser.parseAll();

    try std.testing.expectEqual(@as(usize, 1), ast.len);
    try std.testing.expectEqualStrings("_test", ast[0].TaskDecl.name);
    try std.testing.expectEqualStrings("echo test", ast[0].TaskDecl.steps[0].cmd.str);

    // duplicate
    try expectParseError("TEST {} TEST {}");

    // invalid name (cannot start with 1)
    try expectParseError1("1TEST = {}", error.InvalidIdentifierName);
}

test "variables" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // valid case:
    var parser = initTestParser(&arena, "_test = 'test'");
    const ast = try parser.parseAll();

    try std.testing.expectEqual(@as(usize, 1), ast.len);
    try std.testing.expectEqualStrings("_test", ast[0].VarDecl.name);
    try std.testing.expectEqualStrings("test", ast[0].VarDecl.value);

    // no value
    try expectParseError("TEST =");

    // duplicate
    try expectParseError("TEST = '' TEST = ''");

    // invalid name (cannot start with 1)
    try expectParseError1("1TEST = ''", error.InvalidIdentifierName);
}

test "@alias" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // valid case:
    var parser = initTestParser(&arena, "@alias=a test{}");
    const ast = try parser.parseAll();

    try std.testing.expectEqualStrings("a", ast[0].TaskDecl.alias.?);

    // no value
    try expectParseError("@alias test {}");

    // empty alias
    try expectParseError("@alias= test {}");

    // duplicate alias
    try expectParseError("@alias=a test {} @alias=a test1 {}");
}

test "@desc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // valid case:
    var parser = initTestParser(&arena, "@desc=\"a\" test{}");
    const ast = try parser.parseAll();

    try std.testing.expectEqualStrings("a", ast[0].TaskDecl.desc.?);

    // no value
    try expectParseError("@desc test {}");
}

test "default task" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // valid case:
    var parser = initTestParser(&arena, "@default test{}");
    _ = try parser.parseAll();

    try std.testing.expectEqualStrings("test", parser.cfg.task.?.name);
    try std.testing.expectEqual(true, parser.cfg.task.?.is_default);
    try std.testing.expectEqual(false, parser.pending_default);

    // default without task
    try expectParseError("@default");

    // default inside of task
    try expectParseError("test { @default}");

    // default called twice
    try expectParseError("@default test { } @default test1");
}

test "unknown directive" {
    try expectParseError("@edawdwa test{}");
}

test "if statements" {
    // else and elif without if
    try expectParseError("@else {}");
    try expectParseError("@elif {}");

    // double else
    try expectParseError("@if OS == 'windows' {} @else {} @else {}");

    // if without condition
    try expectParseError("@if {}");

    // elif without condition
    try expectParseError("@if OS == 'windows' @elif");
}
