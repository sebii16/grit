const builtin = @import("builtin");
const std = @import("std");
const runner = @import("runner.zig");
const logger = @import("logger.zig");
const colors = @import("colors.zig");
const config = @import("config.zig");

pub var had_work = false;

pub fn scheduleCommands(io: std.Io, gpa: std.mem.Allocator, items: []const []const u8, cfg: *const config.Config) !void {
    if (items.len == 0) return;

    if (!had_work)
        had_work = true;

    const thread_count = switch (cfg.threads) {
        .auto => std.Thread.getCpuCount() catch 1,
        .count => |n| n,
    };
    const worker_count = @min(thread_count, items.len);

    logger.debug("worker_count = {}", .{ worker_count });

    const worker_type = std.Io.Future(@typeInfo(@TypeOf(worker)).@"fn".return_type.?);
    const workers = try gpa.alloc(worker_type, worker_count);
    
    var spawned: usize = 0;

    defer {
        for (workers[0..spawned]) |*w| {
            _ = w.cancel(io) catch {};
        }
        defer gpa.free(workers);
        logger.debug("all async workers cleaned up", .{});
    }

    var index: usize = 0;

    while (index < items.len) {
        const batch_size = @min(worker_count, items.len - index);
        const batch = items[index..][0..batch_size];

        spawned = 0;

        for (batch, 0..) |cmd, i| {
            workers[i] = io.async(worker, .{
                gpa, io, cfg, cmd, batch.len > 1,
            });
        }

        spawned += batch.len;

        for (workers[0..spawned], 0..) |*w, i| {
            var err: ?anyerror = null;
            w.await(io) catch |e| { err = e; };

            logger.info("{s}: {s}{s}{s}{s}", .{
                batch[i],
                if (err) |_| colors.get(.red_bold) else colors.get(.green_bold),
                if (err) |_| "failed" else "done",
                colors.get(.reset),
                if (cfg.dry_run) " (dry_run)" else "",
            });

            if (err != null and !cfg.ignore_errors) return err.?;
        } 

        spawned = 0;
        index += batch.len;
    }
}

fn worker(gpa: std.mem.Allocator, io: std.Io, cfg: *const config.Config, cmd: []const u8, parallel: bool) !void {
    if (cfg.dry_run) return;

    const argv = try gpa.alloc([]const u8, cfg.shell.len + 1);
    defer gpa.free(argv);

    // copy the bytes from cfg.shell into argv and append the cmd
    @memcpy(argv[0..cfg.shell.len], cfg.shell);
    argv[cfg.shell.len] = cmd;

    if (comptime builtin.mode == .debug) {
        const argv_joined = try std.mem.join(gpa, " ", argv);
        defer gpa.free(argv_joined);
        logger.outLocked(.debug, parallel, "child process argv: {s}", .{argv_joined});
    }

    // if file_dir is set execute all commands from that path
    const res = (if (cfg.file_dir) |cwd| 
        std.process.run(gpa, io, .{ .argv = argv, .cwd = .{ .path = cwd } })
    else
        std.process.run(gpa, io, .{ .argv = argv })) catch |e| return e;

    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    
    if (!cfg.quiet) {
        const output = try std.mem.concat(gpa, u8, &.{res.stdout, res.stderr});
        defer gpa.free(output);

        if (parallel)
            try logger.log_mutex.lock(io);

        defer if (parallel) logger.log_mutex.unlock(io);

        try std.Io.File.stdout().writeStreamingAll(io, output);
    }

    return switch (res.term) {
        .exited => |code| if (code != 0) error.CommandFailed,
        else => error.CommandFailed,
    };
}
