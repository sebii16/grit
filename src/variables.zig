const std = @import("std");
const builtin = @import("builtin");
const parser = @import("parser.zig");
const globals = @import("globals.zig");
const logger = @import("logger.zig");
const colors = @import("colors.zig");
const config = @import("config.zig");

const Value = union(enum) {
    string: []const u8,
    version: std.SemanticVersion,
    boolean: bool,
};

pub const Variable = struct {
    value: Value,
    line: ?u32 = null,

    const AsStringResult = struct {
        str: []const u8 = &.{},
        allocated: bool = false
    };

    pub fn asString(self: @This(), gpa: std.mem.Allocator) !AsStringResult {
        var res = AsStringResult{};

        switch (self.value) {
            .string => |s| {
                // no need to allocate here because all string variables are already allocated or comptime known
                res.str = s;
            },
            .version => |v| {
                res.str = try std.fmt.allocPrint(gpa, "{d}.{d}.{d}", .{v.major, v.minor, v.patch});
                res.allocated = true;
            },
            .boolean => |b| {
                res.str = try std.fmt.allocPrint(gpa, "{}", .{b});
                res.allocated = true;
            }
        }

        return res;
    }
};

pub const VarMap = std.StringHashMap(Variable);

pub const builtin_variables = [_][]const u8 {
    "OS",
    "ARCH",
    "CWD",
    "GRIT_VER",
    "ROOT_DIR",
};

pub const Vars = struct {
    map: VarMap,
    arena: std.mem.Allocator,
    io: std.Io,

    pub fn dump(self: *const @This(), gpa: std.mem.Allocator) !void {
        if (self.map.count() == 0) return;

        var iter = self.map.iterator();

        while (iter.next()) |entry| {
            const value = entry.value_ptr.*.asString(gpa) catch continue;
            defer if (value.allocated) gpa.free(value.str);

            const is_string = std.meta.activeTag(entry.value_ptr.*.value) == .string;

            logger.out(true, .none, null, "{s} = {s}{s}{s}", .{
                entry.key_ptr.*, if (is_string) "\"" else "", value.str, if (is_string) "\"" else "",
            });
        }
    }

    pub fn addBuiltinVariables(self: *@This(), cfg: *const config.Config) !void {
        const cwd = try std.process.currentPathAlloc(self.io, self.arena);
        const root_dir = cfg.file_dir orelse cwd;

        try self.map.put("OS", .{ .value = .{ .string = @tagName(globals.os) } });
        try self.map.put("ARCH", .{ .value = .{ .string = @tagName(globals.arch) } });
        try self.map.put("CWD", .{ .value = .{ .string = cwd } });
        try self.map.put("GRIT_VER", .{ .value = .{ .version = globals.ver } });
        try self.map.put("ROOT_DIR", .{ .value = .{ .string = root_dir } });

        logger.debug("builtin variables added", .{});
    }

    pub fn buildMap(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, ast: []const parser.Ast, cfg: *const config.Config) !@This() {
        var self = @This(){
            .map = VarMap.init(arena),
            .arena = arena, 
            .io = io,
        };

        //try self.addBuiltinVariables(cfg);

        for (ast) |node| {
            switch (node) {
                .VarDecl => |v| {
                    const expanded = if (cfg.no_expand) v.value else try self.expand(gpa, v.value, v.line) orelse v.value;
                    try self.map.put(v.name, .{ .line = v.line, .value = .{ .string = expanded } });
                },
                else => {},
            }
        }

        logger.debug("all variables initialized", .{});

        return self;
    }

    pub fn expand(self: *const @This(), gpa: std.mem.Allocator, input: []const u8, line: ?u32) !?[]u8 {
        // return null if there is nothing to expand
        _ = std.mem.findScalar(u8, input, '$') orelse {
            logger.debug("nothing to expand for {s}", .{input});
            return null;
        };

        var expanded: std.ArrayList(u8) = .empty;

        const len = input.len;
        var i: usize = 0;

        while (i < len) : (i += 1) {
            const char = input[i];

            // literal '$' when we encounter '$$'
            if (char == '$' and i + 1 < input.len and input[i + 1] == '$') {
                try expanded.append(self.arena, '$');
                i += 1;
                continue;
            }

            if (char == '$') {
                const start = i + 1;
                var end = start;

                // increment end as long as character is valid [A-Z/a-z/0-9/_]
                while (end < input.len and (std.ascii.isAlphanumeric(input[end]) or input[end] == '_')) : (end += 1) {}

                // literal $ if not followed by valid character
                if (start == end) {
                    try expanded.append(self.arena, '$');
                    continue;
                }

                const var_name = input[start..end];
                const value = self.getVariable(var_name) catch |err| 
                    return reportBadVariable(input, line, start, end, err);

                const value_string = try value.asString(gpa);
                defer if (value_string.allocated) gpa.free(value_string.str);

                try expanded.appendSlice(self.arena, value_string.str);

                i = end - 1;
                continue;
            }
            try expanded.append(self.arena, char);
        }

        return expanded.items;
    }

    pub fn getVariable(self: *const @This(), name: []const u8) !Variable {
        return self.map.get(name) orelse error.InvalidVariable;
    }
};

fn reportBadVariable(input: []const u8, line: ?u32, start: usize, end: usize, err: anyerror) anyerror {
    logger.syntax(line, "undefined or invalid variable: ", .{});

    const start_input = input[0..start - 1];
    const variable = input[start - 1..end];
    const rest_input = input[end..];

    logger.out(true, .none, null, "{s}{s}{s}{s}{s}", .{start_input, colors.get(.red_bold), variable, colors.get(.reset), rest_input});

    if (start > 1)
        logger.out(false, .none, null, "\x1b[{d}C", .{ start - 1});

    var tildes: [globals.max_name_length]u8 = undefined;
    @memset(&tildes, '~');

    logger.out(true, .none, null, "{s}^{s}{s}", .{
        colors.get(.red_bold),
        tildes[0..@min(end -| start, tildes.len)],
        colors.get(.reset) 
    });

    return err;
}
