const std = @import("std");
const lexer = @import("lexer.zig");
const cli = @import("cli.zig");
const p = @import("parser.zig");
const runner = @import("runner.zig");
const logger = @import("logger.zig");
const globals = @import("globals.zig");
const config = @import("config.zig");
const colors = @import("colors.zig");
const util = @import("util.zig");
const variables = @import("variables.zig");

// disable automatic error message by zig (thx claude)
pub const std_options: std.Options = .{
    .logFn = noopLog,
};

fn noopLog(
    comptime level: std.log.Level,
    comptime scope: @TypeOf(.enum_literal),
    comptime format: []const u8,
    args: anytype,
)void {
    _ = level;
    _ = scope;
    _ = format;
    _ = args;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const gpa = init.gpa;
    const io = init.io;

    const cfg = &globals.cfg;
    logger.init(cfg, io, init.environ_map);

    const args = try init.minimal.args.toSlice(arena);
    const mode = try cli.parseArgs(arena, args, cfg);
    
    defer logger.debug("arena: {} bytes allocated", .{init.arena.queryCapacity()});

    switch (mode) {
        .help => {
            logger.out(false, .none, null, "{s}", .{ cli.help_msg });
        },
        .version => {
            logger.out(true, .none, null, "{s}", .{ globals.ver_msg });
        },
        .run, .dump_vars, .list_tasks => {
            const src = blk: {
                if (cfg.src) |src| {
                    cfg.file_name = "<eval>";
                    break :blk src;
                }
                cfg.file_dir = try util.findFile(gpa, arena, io, cfg.file_name, cfg.no_discovery);
                break :blk try util.readFile(arena, gpa, io, cfg.file_dir.?, cfg.file_name);
            };

            var parser = p.Parser.init(arena, gpa, src, cfg);
            const ast = try parser.parseAll();
            
            var vars = try variables.Vars.buildMap(arena, gpa, io, ast, cfg);
            if (!cfg.no_builtin_vars) 
                try vars.addBuiltinVariables(cfg);

            switch (mode) {
                .run => try runner.runTask(arena, gpa, io, ast, cfg, &parser, &vars),
                .dump_vars => try vars.dump(gpa),
                .list_tasks => p.listTasks(ast),
                else => unreachable,
            }
        },
    }
}
