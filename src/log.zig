//! The app's log file, rotated at 20MB, with a scoped logger per module, hidden names and an optional debug console.
const std = @import("std");
const builtin = @import("builtin");
const clock = @import("platform/clock.zig");
const debug_console = @import("platform/debug_console.zig");
const redact = @import("log/redact.zig");

const slog = Scoped("log");

pub const NameKey = redact.Key;

pub const LOG_DIR = "logs";
pub const LOG_FILE_NAME = LOG_DIR ++ "/eve-maj.log";
pub const LOG_FILE_NAME_OLD = LOG_DIR ++ "/eve-maj.log.old";
pub const MINIDUMP_FILE_NAME = LOG_DIR ++ "/eve-maj-crash.dmp";
/// Rotated to .old at this size rather than trimmed, so a write never costs more than a size check plus (rarely) a rename.
const MAX_LOG_FILE_BYTES: u64 = 20 * 1024 * 1024;

const TRUNCATED_MARKER = "...[truncated]\n";
const UNKNOWN_TIMESTAMP = "????-??-?? ??:??:??.???";
const LINE_SIZE = 2048;
/// A held line's level byte and two-byte length, before the line itself.
const HELD_HEADER_SIZE = 3;
/// Room for a line once its names are swapped for codes, which can be longer than the names.
const HIDDEN_LINE_SIZE = 2 * LINE_SIZE;

pub const Level = enum(u8) {
    debug,
    info,
    warn,
    err,

    /// Saved in the global settings as these lowercase names.
    pub const saves_tags_verbatim = true;

    fn asString(self: Level) []const u8 {
        return switch (self) {
            .debug => "DEBUG",
            .info => "INFO",
            .warn => "WARN",
            .err => "ERROR",
        };
    }
};

/// Game text names other players, who can't be known in advance, so while names are hidden only its length is shown.
pub const GameText = struct {
    /// Borrows from the caller's text.
    text: []const u8,

    pub fn format(self: GameText, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (g_hides_names.load(.monotonic)) return writer.print("[game text, {d} bytes]", .{self.text.len});
        try writer.writeAll(self.text);
    }
};

/// Set by the main thread, read by every logging thread.
var g_level: std.atomic.Value(Level) = .init(.err);
/// Until the first setLevel, lines below err are held rather than filtered, since the level they'd be judged by isn't known yet.
var g_is_level_set: std.atomic.Value(bool) = .init(false);
/// Main thread writes it under g_log_mutex; printing before Windows allocates the console would cache a dead stderr handle.
var g_is_console_shown = false;

/// Set once by setIo before any thread logs, then only read.
var g_io: std.Io = undefined;
/// Held to write a line, by any thread.
var g_log_mutex: std.Io.Mutex = .init;
/// Guarded by g_log_mutex.
var g_log_file: ?std.Io.File = null;
/// Buffers debug/info lines, so the frequent debug-level scan tick costs a memcpy rather than a write syscall; guarded by g_log_mutex.
var g_log_buffer: [16 * 1024]u8 = undefined;
/// Guarded by g_log_mutex.
var g_log_buffer_length: usize = 0;
/// The console's copy of the lines, written out together by flushConsole: each console write costs far more than a file write; guarded by g_log_mutex.
var g_console_buffer: [16 * 1024]u8 = undefined;
/// Guarded by g_log_mutex.
var g_console_buffer_length: usize = 0;
/// Set by the main thread, read by every logging thread; on until the settings say otherwise, so startup lines are hidden too.
var g_hides_names: std.atomic.Value(bool) = .init(true);
/// Names and folders kept out of the log; guarded by g_log_mutex.
var g_hidden: redact.List = .{};
/// Makes the hidden names' codes; guarded by g_log_mutex.
var g_name_key: NameKey = @splat(0);
/// Lines logged before the first setLevel, each after its HELD_HEADER_SIZE header; guarded by g_log_mutex.
var g_held_buffer: [16 * 1024]u8 = undefined;
/// Guarded by g_log_mutex.
var g_held_length: usize = 0;
/// Held lines that didn't fit; guarded by g_log_mutex.
var g_held_dropped_count: usize = 0;

/// The first call writes out the lines held until then that `level` lets through.
pub fn setLevel(level: Level) void {
    g_level.store(level, .monotonic);
    if (g_is_level_set.swap(true, .acq_rel)) return;
    const dropped_count = releaseHeld(level);
    if (dropped_count > 0) slog.warn("Failed to keep {d} line(s) logged before the log level was set: the startup buffer was full", .{dropped_count});
}

/// Main thread; lines written from now on show hidden names as codes, or as they are.
pub fn setHidesNames(hides_names: bool) void {
    g_hides_names.store(hides_names, .monotonic);
}

/// Main thread, before the first setLevel, so held lines get the saved key's codes.
pub fn setNameKey(key: NameKey) void {
    if (builtin.is_test) return;
    g_log_mutex.lock(g_io) catch return;
    defer g_log_mutex.unlock(g_io);
    g_name_key = key;
}

/// Any thread; from now on, while names are hidden, lines show `name` as a code such as Pilot-3FA9C1.
pub fn hideName(kind: redact.Kind, name: []const u8) void {
    hide(name, .{ .coded = kind });
}

/// Any thread; from now on, while names are hidden, lines show `folder` as `replacement`, such as "%USERPROFILE%", also as JSON escapes it.
pub fn hideFolder(folder: []const u8, replacement: []const u8) void {
    hide(folder, .{ .replaced = replacement });
    var escaped_buffer: [1024]u8 = undefined;
    const escaped = redact.jsonEscaped(&escaped_buffer, folder) catch {
        slog.warn("Failed to hide a folder in the log as JSON writes it: its path is over {d} bytes escaped", .{escaped_buffer.len});
        return;
    };
    hide(escaped, .{ .replaced = replacement });
}

pub fn gameText(text: []const u8) GameText {
    return .{ .text = text };
}

/// Must be called once before any logging happens.
pub fn setIo(io: std.Io) void {
    g_io = io;
}

/// Mirrors the log to debug_console from now on, showing it.
pub fn openDebugConsole() void {
    if (g_is_console_shown) return;
    const shown = showConsole() catch |err| {
        slog.warn("Failed to open the debug console, so the debug log is only in the log file: {}", .{err});
        return;
    };
    if (shown.is_quick_edit_on) slog.warn("Failed to disable console QuickEdit; clicking the debug console can pause the app", .{});
    if (shown.close_watch_error) |code| slog.warn("Failed to watch for the debug console closing, so closing it can lose the last log lines: error {d}", .{code});
}

/// Stops mirroring to the console and hides it; openDebugConsole shows it again.
pub fn closeDebugConsole() void {
    if (!g_is_console_shown) return;
    hideConsole();
}

/// From the app's tick, so console lines show within one tick of being logged.
pub fn flushConsole() void {
    g_log_mutex.lock(g_io) catch return;
    defer g_log_mutex.unlock(g_io);
    flushConsoleLocked();
}

/// Writes buffered lines out now, for when the process may end without reaching deinitFile.
pub fn flush() void {
    g_log_mutex.lock(g_io) catch return;
    defer g_log_mutex.unlock(g_io);
    flushLocked();
    flushConsoleLocked();
}

pub fn deinitFile() void {
    g_log_mutex.lock(g_io) catch return;
    defer g_log_mutex.unlock(g_io);
    flushLocked();
    flushConsoleLocked();
    debug_console.close();
    if (g_log_file) |f| {
        f.close(g_io);
        g_log_file = null;
    }
}

/// Retries tryLock briefly rather than locking, so a crash inside the logger can't deadlock.
pub fn writeCrashLine(comptime text_format: []const u8, args: anytype) void {
    const max_attempt_count = 20;
    var attempt_count: u32 = 0;
    while (!g_log_mutex.tryLock()) {
        attempt_count += 1;
        if (attempt_count >= max_attempt_count) return;
        std.Io.sleep(g_io, .fromMilliseconds(1), .awake) catch {};
    }
    defer g_log_mutex.unlock(g_io);

    flushLocked();
    flushConsoleLocked();
    var timestamp_buffer: [UNKNOWN_TIMESTAMP.len]u8 = undefined;
    var line_buffer: [512]u8 = undefined;
    var hidden_buffer: [HIDDEN_LINE_SIZE]u8 = undefined;
    appendLocked(hideNamesLocked(&hidden_buffer, formatLine(&line_buffer, "[{s}][CRASH] " ++ text_format ++ "\n", .{formatTimestamp(&timestamp_buffer)} ++ args)));
}

pub fn Scoped(comptime scope: []const u8) type {
    return struct {
        pub fn debug(comptime text_format: []const u8, args: anytype) void {
            logImpl(.debug, text_format, args);
        }

        pub fn info(comptime text_format: []const u8, args: anytype) void {
            logImpl(.info, text_format, args);
        }

        pub fn warn(comptime text_format: []const u8, args: anytype) void {
            logImpl(.warn, text_format, args);
        }

        pub fn err(comptime text_format: []const u8, args: anytype) void {
            logImpl(.err, text_format, args);
        }

        fn logImpl(comptime level: Level, comptime text_format: []const u8, args: anytype) void {
            if (shouldLog(level)) {
                var timestamp_buffer: [UNKNOWN_TIMESTAMP.len]u8 = undefined;
                writeLine(level, formatTimestamp(&timestamp_buffer), scope, text_format, args);
            }
        }
    };
}

/// The roots' `std_options.logFn`, so std's and dependencies' std.log lines reach the log file too, under their std.log scope.
pub fn stdLogFn(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime text_format: []const u8, args: anytype) void {
    const log_level: Level = comptime switch (level) {
        .debug => .debug,
        .info => .info,
        .warn => .warn,
        .err => .err,
    };
    Scoped(@tagName(scope)).logImpl(log_level, text_format, args);
}

fn hide(text: []const u8, hidden: redact.Hidden) void {
    // Tests never call setIo, so locking would go through an undefined Io.
    if (builtin.is_test) return;
    const is_full = blk: {
        g_log_mutex.lock(g_io) catch return;
        defer g_log_mutex.unlock(g_io);
        g_hidden.add(text, hidden) catch break :blk true;
        break :blk false;
    };
    // Logged without the text, which this failed to hide.
    if (is_full) slog.warn("Failed to hide a name in the log: the list of hidden names is full", .{});
}

fn showConsole() !debug_console.Shown {
    try g_log_mutex.lock(g_io);
    defer g_log_mutex.unlock(g_io);
    const shown = try debug_console.show(flush);
    g_is_console_shown = true;
    return shown;
}

/// Opened lazily, so a session that never logs never touches disk; caller holds g_log_mutex.
fn logFile() ?std.Io.File {
    if (g_log_file) |file| return file;
    const cwd = std.Io.Dir.cwd();
    cwd.createDir(g_io, LOG_DIR, .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return null,
    };
    // On Windows, length() fails without read access.
    g_log_file = cwd.createFile(g_io, LOG_FILE_NAME, .{ .read = true, .truncate = false }) catch return null;
    return g_log_file;
}

/// Main thread only; writes out what the console has buffered first.
fn hideConsole() void {
    g_log_mutex.lock(g_io) catch return;
    defer g_log_mutex.unlock(g_io);
    flushConsoleLocked();
    g_is_console_shown = false;
    debug_console.hide();
}

fn shouldLog(level: Level) bool {
    // Tests never call setIo, so a write would go through an undefined Io.
    if (builtin.is_test) return false;
    return !g_is_level_set.load(.monotonic) or @backingInt(level) >= @backingInt(g_level.load(.monotonic));
}

/// Returns how many lines didn't fit while held.
fn releaseHeld(level: Level) usize {
    if (builtin.is_test) return 0;
    g_log_mutex.lock(g_io) catch return 0;
    defer g_log_mutex.unlock(g_io);
    var hidden_buffer: [HIDDEN_LINE_SIZE]u8 = undefined;
    var index: usize = 0;
    while (index < g_held_length) {
        const line_level: Level = @fromBackingInt(g_held_buffer[index]);
        const line_length = std.mem.readInt(u16, g_held_buffer[index + 1 ..][0..2], .little);
        const line = g_held_buffer[index + HELD_HEADER_SIZE ..][0..line_length];
        index += HELD_HEADER_SIZE + line_length;
        if (@backingInt(line_level) >= @backingInt(level)) bufferLocked(hideNamesLocked(&hidden_buffer, line));
    }
    g_held_length = 0;
    flushLocked();
    const dropped_count = g_held_dropped_count;
    g_held_dropped_count = 0;
    return dropped_count;
}

fn formatTimestamp(buffer: *[UNKNOWN_TIMESTAMP.len]u8) []const u8 {
    const now = clock.localNow() orelse return UNKNOWN_TIMESTAMP;
    return std.mem.print(buffer, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}", .{
        now.year, now.month, now.day, now.hour, now.minute, now.second, now.millisecond,
    }) catch UNKNOWN_TIMESTAMP;
}

/// Caller holds g_log_mutex; leaves the line's "[time][LEVEL][scope] " alone, so a name can't turn a scope into a code.
fn hideNamesLocked(buffer: *[HIDDEN_LINE_SIZE]u8, line: []const u8) []const u8 {
    if (!g_hides_names.load(.monotonic)) return line;
    const message_start = if (std.mem.find(u8, line, "] ")) |index| index + "] ".len else 0;
    @memcpy(buffer[0..message_start], line[0..message_start]);
    const message = g_hidden.redact(&g_name_key, line[message_start..], buffer[message_start..]) catch {
        @memcpy(buffer[buffer.len - TRUNCATED_MARKER.len ..], TRUNCATED_MARKER);
        return buffer;
    };
    return buffer[0 .. message_start + message.len];
}

/// Keeps what fits of an overlong line, marked as cut, rather than losing it.
fn formatLine(buffer: []u8, comptime text_format: []const u8, args: anytype) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    writer.print(text_format, args) catch {
        @memcpy(buffer[buffer.len - TRUNCATED_MARKER.len ..], TRUNCATED_MARKER);
        return buffer;
    };
    return writer.buffered();
}

/// Caller holds g_log_mutex; replaces any .old, and while another program holds the log open, keeps appending and tries again next flush.
fn rotate() void {
    if (g_log_file) |f| f.close(g_io);
    g_log_file = null;

    const cwd = std.Io.Dir.cwd();
    const renamed = blk: {
        cwd.rename(LOG_FILE_NAME, cwd, LOG_FILE_NAME_OLD, g_io) catch break :blk false;
        break :blk true;
    };
    g_log_file = cwd.createFile(g_io, LOG_FILE_NAME, .{ .read = true, .truncate = renamed }) catch null;
}

/// Caller holds g_log_mutex; rotates first if the file is full, reading its end rather than tracking it, since a second instance may have appended.
fn appendLocked(bytes: []const u8) void {
    var file = logFile() orelse return;
    var end = file.length(g_io) catch return;
    if (end >= MAX_LOG_FILE_BYTES) {
        rotate();
        file = g_log_file orelse return;
        end = file.length(g_io) catch return;
    }
    file.writePositionalAll(g_io, bytes, end) catch return;
}

/// Caller holds g_log_mutex.
fn flushLocked() void {
    if (g_log_buffer_length == 0) return;
    defer g_log_buffer_length = 0;
    appendLocked(g_log_buffer[0..g_log_buffer_length]);
}

/// Caller holds g_log_mutex.
fn bufferLocked(line: []const u8) void {
    if (line.len > g_log_buffer.len - g_log_buffer_length) flushLocked();
    @memcpy(g_log_buffer[g_log_buffer_length..][0..line.len], line);
    g_log_buffer_length += line.len;
}

/// Caller holds g_log_mutex.
fn holdLocked(level: Level, line: []const u8) void {
    if (HELD_HEADER_SIZE + line.len > g_held_buffer.len - g_held_length) {
        g_held_dropped_count += 1;
        return;
    }
    g_held_buffer[g_held_length] = @backingInt(level);
    std.mem.writeInt(u16, g_held_buffer[g_held_length + 1 ..][0..2], @intCast(line.len), .little);
    @memcpy(g_held_buffer[g_held_length + HELD_HEADER_SIZE ..][0..line.len], line);
    g_held_length += HELD_HEADER_SIZE + line.len;
}

/// Caller holds g_log_mutex.
fn flushConsoleLocked() void {
    if (g_console_buffer_length == 0) return;
    defer g_console_buffer_length = 0;
    if (!g_is_console_shown) return;
    const lines = g_console_buffer[0..g_console_buffer_length];
    if (!debug_console.write(lines)) std.debug.print("{s}", .{lines});
}

/// Buffers the line for the file, and the console while it's shown; warnings and errors flush at once, so they survive a crash right after.
fn writeLine(comptime level: Level, timestamp: []const u8, comptime scope: []const u8, comptime text_format: []const u8, args: anytype) void {
    g_log_mutex.lock(g_io) catch return;
    defer g_log_mutex.unlock(g_io);

    var line_buffer: [LINE_SIZE]u8 = undefined;
    const formatted = formatLine(&line_buffer, "[{s}][{s}][{s}] " ++ text_format ++ "\n", .{ timestamp, comptime level.asString(), scope } ++ args);

    // An error passes any level, so it's written at once, in case startup crashes before the level is set.
    if (comptime level != .err) {
        // Held as it is, so names learnt before the release are hidden too.
        if (!g_is_level_set.load(.monotonic)) return holdLocked(level, formatted);
    }
    var hidden_buffer: [HIDDEN_LINE_SIZE]u8 = undefined;
    const line = hideNamesLocked(&hidden_buffer, formatted);
    bufferLocked(line);

    if (g_is_console_shown) {
        if (line.len > g_console_buffer.len - g_console_buffer_length) flushConsoleLocked();
        @memcpy(g_console_buffer[g_console_buffer_length..][0..line.len], line);
        g_console_buffer_length += line.len;
    }

    if (comptime @backingInt(level) >= @backingInt(Level.warn)) {
        flushLocked();
        flushConsoleLocked();
    }
}
