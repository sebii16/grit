const std = @import("std");
const builtin = @import("builtin");
const colors = @import("colors.zig");
const config = @import("config.zig");
const globals = @import("globals.zig");

var io: std.Io = undefined;

pub fn init(cfg: *config.Config, io_: std.Io, env: *std.process.Environ.Map) void {
    io = io_;

    const stdout = std.Io.File.stdout();
    const is_tty = stdout.isTty(io) catch false;

    const dumb = if (env.get("TERM")) |t| std.mem.eql(u8, t, "dumb") else true;
    const no_color_env = if (env.get("NO_COLOR")) |nc| nc.len > 0 else false;

    cfg.no_colors = if (no_color_env) true else if (comptime globals.os == .windows) br: {
        if (!is_tty) break :br true;
        stdout.enableAnsiEscapeCodes(io) catch {};
        break :br !(stdout.supportsAnsiEscapeCodes(io) catch false);
    } else br: {
        if (!is_tty) break :br true;
        break :br dumb;
    };
}

const LogLevel = enum {
    none,
    info,
    debug,
    warning,
    err,
    syntax,
};

pub fn info(comptime fmt: []const u8, args: anytype) void {
    out(true, .info, null, fmt, args);
}

pub fn debug(comptime fmt: []const u8, args: anytype) void {
    if (comptime builtin.mode == .debug)
        out(true, .debug, null, fmt, args);
}

pub fn warning(comptime fmt: []const u8, args: anytype) void {
    out(true, .warning, null, fmt, args);
}

pub fn err(comptime fmt: []const u8, args: anytype) void {
    out(true, .err, null, fmt, args);
}

pub fn syntax(line: ?u32, comptime fmt: []const u8, args: anytype) void {
    out(true, .syntax, line, fmt, args);
}

pub var log_mutex: std.Io.Mutex = .init;

pub fn outLocked(level: LogLevel, lock: bool, comptime fmt: []const u8, args: anytype) void {
    if (lock)
        log_mutex.lock(io) catch return;

    defer if (lock)
        log_mutex.unlock(io);

    out(true, level, null, fmt, args);
}

pub fn out(nl: bool, level: LogLevel, line: ?u32, comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test or (level != .err and globals.cfg.quiet)) return;
    
    var stdout_writer = std.Io.File.stdout().writer(io, &.{});
    var stderr_writer = std.Io.File.stderr().writer(io, &.{});
    
    var output = switch (level) {
        .err, .warning => &stderr_writer.interface,
        else => &stdout_writer.interface,
    };

    const prefix = switch (level) {
        .none, .info => "",
        .debug => "[debug] ",
        .warning => "warning: ",
        .err => "error: ",
        .syntax => "syntax error: ",
    };

    const color_code = switch (level) {
        .none, .info => "",
        .warning => colors.get(.yellow_bold),
        .err, .syntax => colors.get(.red_bold),
        .debug => colors.get(.magenta_bold)
    };

    if (line != null)
        output.print(
            "{s}:{d}: {s}{s}{s}" ++ fmt ++ "{s}",
            .{
                globals.cfg.file_name,
                line.?,
                color_code,
                prefix,
                colors.get(.reset)
            } ++ args ++ .{
                if (nl) "\n" else "" 
            },
        ) catch return
    else
        output.print(
            "{s}{s}{s}" ++ fmt ++ "{s}",
            .{
                color_code,
                prefix,
                colors.get(.reset)
            } ++ args ++ .{
                if (nl) "\n" else "" 
            },
        ) catch return;
}
