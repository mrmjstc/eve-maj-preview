//! Saving and removing the app's desktop entries in the user's XDG folders, each written for wherever this executable now is.
const std = @import("std");
const xdg_dirs = @import("xdg_dirs.zig");
const atomic_file = @import("../../util/atomic_file.zig");
const log = @import("../../log.zig");

const Dir = std.Io.Dir;
const slog = log.Scoped("desktop_files");

/// Room for an entry's fixed lines and its escaped Exec path.
pub const MAX_ENTRY_LENGTH = 4 * Dir.max_path_bytes;

/// `sub_path` in the folder `base` names, in `buffer`; null without HOME.
pub fn path(buffer: []u8, base: xdg_dirs.Base, sub_path: []const u8) !?[]const u8 {
    const variable_name = switch (base) {
        .config => "XDG_CONFIG_HOME",
        .data => "XDG_DATA_HOME",
    };
    return xdg_dirs.path(buffer, base, environmentVariable(variable_name), environmentVariable("HOME"), sub_path);
}

/// This executable's absolute path, in `buffer`.
pub fn programPath(io: std.Io, buffer: *[Dir.max_path_bytes]u8) ![]const u8 {
    return buffer[0..try std.process.executablePath(io, buffer)];
}

/// Whether the file changed, as one already holding `content` is left alone.
pub fn saveIfChanged(allocator: std.mem.Allocator, io: std.Io, file_path: []const u8, content: []const u8) !bool {
    if (holds(io, file_path, content)) return false;
    if (Dir.path.dirname(file_path)) |folder| try Dir.cwd().createDirPath(io, folder);
    try atomic_file.write(allocator, io, file_path, content);
    return true;
}

/// Whether there was one to remove.
pub fn remove(io: std.Io, file_path: []const u8) !bool {
    Dir.cwd().deleteFile(io, file_path) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

/// False for a missing or unreadable file, which saveIfChanged then writes whole.
fn holds(io: std.Io, file_path: []const u8, content: []const u8) bool {
    var existing_buffer: [MAX_ENTRY_LENGTH]u8 = undefined;
    const existing = Dir.cwd().readFile(io, file_path, &existing_buffer) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => {
            slog.debug("Failed to read '{s}', so it's written again: {}", .{ file_path, err });
            return false;
        },
    };
    return std.mem.eql(u8, existing, content);
}

/// Null when unset.
fn environmentVariable(name: [*:0]const u8) ?[]const u8 {
    return std.mem.span(std.c.getenv(name) orelse return null);
}
