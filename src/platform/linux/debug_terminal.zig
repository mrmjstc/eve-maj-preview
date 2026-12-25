//! The debug console on Linux when the app wasn't started from a terminal: a terminal window showing what the app writes down a named pipe.
const std = @import("std");
const detached_process = @import("detached_process.zig");

const PIPE_NAME = "eve-maj-preview-console";
/// Tried in order after $TERMINAL: Debian's chosen terminal, then each desktop's own.
const LAUNCHES = [_]Launch{
    .{ .program = "x-terminal-emulator", .command_flag = "-e" },
    .{ .program = "konsole", .command_flag = "-e" },
    .{ .program = "gnome-terminal", .command_flag = "--" },
    .{ .program = "ptyxis", .command_flag = "--" },
    .{ .program = "kgx", .command_flag = "--" },
    .{ .program = "xfce4-terminal", .command_flag = "-x" },
    .{ .program = "kitty", .command_flag = null },
    .{ .program = "foot", .command_flag = null },
    .{ .program = "alacritty", .command_flag = "-e" },
    .{ .program = "xterm", .command_flag = "-e" },
};

// std.c doesn't declare it.
extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

/// One way to start a terminal running a command.
const Launch = struct {
    program: [:0]const u8,
    /// What comes before the command; null for a terminal that takes it bare.
    command_flag: ?[:0]const u8,
};

/// The pipe's write end, which the app also holds open for reading, so lines written before the terminal starts wait for it; guarded by the log's mutex.
var g_pipe: std.c.fd_t = -1;
/// Guarded by the log's mutex.
var g_path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
/// Borrows from g_path_buffer; guarded by the log's mutex.
var g_path: [:0]const u8 = "";

/// True if the app's standard error is a terminal, which needs no window of its own.
pub fn hasOwnTerminal() bool {
    return std.c.isatty(2) != 0;
}

/// Opens the pipe and a terminal reading it; caller holds the log's mutex, and logs.
pub fn open() !void {
    if (g_pipe >= 0) return;
    const runtime_dir = std.c.getenv("XDG_RUNTIME_DIR") orelse return error.MissingRuntimeDir;
    g_path = try std.mem.printSentinel(&g_path_buffer, "{s}/" ++ PIPE_NAME, .{std.mem.span(runtime_dir)}, 0);
    // A pipe left by a copy that crashed is reused.
    if (mkfifo(g_path.ptr, 0o600) != 0 and std.c._errno().* != @backingInt(std.c.E.EXIST)) return error.MakePipeFailed;
    errdefer _ = std.c.unlink(g_path.ptr);
    const pipe = std.c.open(g_path.ptr, .{ .ACCMODE = .RDWR, .NONBLOCK = true, .CLOEXEC = true });
    if (pipe < 0) return error.OpenFailed;
    errdefer _ = std.c.close(pipe);
    try startTerminal(g_path);
    g_pipe = pipe;
}

/// Drops what doesn't fit, so a closed or stalled terminal never holds up a logging thread; caller holds the log's mutex.
pub fn write(bytes: []const u8) void {
    if (g_pipe < 0) return;
    _ = std.c.write(g_pipe, bytes.ptr, bytes.len);
}

/// The terminal reads to the end of the pipe and closes; caller holds the log's mutex.
pub fn close() void {
    if (g_pipe < 0) return;
    _ = std.c.close(g_pipe);
    g_pipe = -1;
    _ = std.c.unlink(g_path.ptr);
}

/// Caller holds the log's mutex.
pub fn isOpen() bool {
    return g_pipe >= 0;
}

fn startTerminal(pipe_path: [:0]const u8) !void {
    if (std.c.getenv("TERMINAL")) |chosen| {
        if (launch(.{ .program = std.mem.span(chosen), .command_flag = "-e" }, pipe_path)) return else |err| if (err != error.ExecFailed) return err;
    }
    for (LAUNCHES) |candidate| {
        if (launch(candidate, pipe_path)) return else |err| switch (err) {
            error.ExecFailed => continue,
            else => return err,
        }
    }
    return error.MissingTerminal;
}

fn launch(candidate: Launch, pipe_path: [:0]const u8) !void {
    var argv: [5:null]?[*:0]const u8 = @splat(null);
    var argument_count: usize = 0;
    for ([_]?[:0]const u8{ candidate.program, candidate.command_flag, "cat", pipe_path }) |argument| {
        argv[argument_count] = (argument orelse continue).ptr;
        argument_count += 1;
    }
    try detached_process.start(&argv, null);
}
