const std = @import("std");
const parser = @import("parser.zig");
const logger = @import("logger.zig");
const scheduler = @import("scheduler.zig");
const variables = @import("variables.zig");
const colors = @import("colors.zig");
const config = @import("config.zig");

pub fn runTask(
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    ast: []const parser.Ast,
    cfg: *config.Config,
    prs: *const parser.Parser,
    vars: *const variables.Vars) !void {
    _ = prs;

    if (cfg.task == null) {
        logger.err("no task selected", .{});
        return error.MissingTask;
    }

    const resolved_task = &cfg.task.?;

    for (ast) |node| {
        switch (node) {
            .TaskDecl => |task| {
                const has_alias = task.alias != null;

                if (!std.mem.eql(u8, task.name, resolved_task.name) and (!has_alias or !std.mem.eql(u8, task.alias.?, resolved_task.name))) continue;

                var parallel_batch: std.ArrayList([]const u8) = .empty;

                logger.info(
                    "running task: {s}{s}{s}{s}",
                    .{
                        colors.get(.bold),
                        task.name,
                        colors.get(.reset),
                        if (resolved_task.is_default) " (default)" else "",
                    });

                try processSteps(arena, gpa, io, task.steps, cfg, vars, &parallel_batch, task.name);

                if (parallel_batch.items.len > 0)
                    try scheduler.scheduleCommands(io, gpa, parallel_batch.items, cfg);

                if (!scheduler.had_work)
                    logger.info("nothing to do for task {s}{s}{s}", .{ colors.get(.bold), task.name, colors.get(.reset) });

                return;
            },
            else => {},
        }
    }

    logger.err("task {s}'{s}'{s} doesn't exist.", .{colors.get(.bold), resolved_task.name, colors.get(.reset)});
    return error.InvalidTask;
}

fn processSteps(
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    steps: []const parser.Step,
    cfg: *config.Config,
    vars: *const variables.Vars,
    parallel_batch: *std.ArrayList([]const u8),
    task: []const u8) !void {

    for (steps) |step| {
        switch (step) {
            .directive => |d| {
                switch (d) {
                    .sequential => {
                        if (cfg.parallel and parallel_batch.items.len > 0) {
                            // execute all commands that are already in parallel_batch before changing to sequential mode
                            try scheduler.scheduleCommands(io, gpa, parallel_batch.items, cfg);
                            parallel_batch.clearRetainingCapacity();
                        }
                        cfg.parallel = false;
                    },
                    .parallel => cfg.parallel = true,
                    else => unreachable,
                }
                logger.debug("parallel = {}", .{ cfg.parallel });
            },
            .cmd => |cmd| {
                const expanded = 
                    if (cfg.no_expand)
                        cmd.str
                    else
                        try vars.expand(gpa, cmd.str, cmd.line) orelse cmd.str;

                if (cfg.parallel)
                    try parallel_batch.append(arena, expanded)
                else 
                    try scheduler.scheduleCommands(io, gpa, &.{expanded}, cfg);
            },
            .if_block => |block| {
                if (try block.selectBlock(vars)) |selected_steps|
                    try processSteps(arena, gpa, io, selected_steps, cfg, vars, parallel_batch, task);
            },
        }
    }
}
