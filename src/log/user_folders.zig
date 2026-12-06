//! Keeps the user's home and Documents folders out of the log, since their paths hold the account name.
const std = @import("std");
const documents_folder = @import("../platform/documents_folder.zig");
const log = @import("../log.zig");

const slog = log.Scoped("log");

/// Call before anything logs a path.
pub fn hide(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) void {
    if (environ_map.get("USERPROFILE")) |home| log.hideFolder(home, "%USERPROFILE%");
    if (environ_map.get("HOME")) |home| log.hideFolder(home, "~");
    const documents = documents_folder.find(allocator, environ_map) catch |err| {
        slog.warn("Failed to find the Documents folder to hide in the log: {}", .{err});
        return;
    } orelse return;
    defer allocator.free(documents);
    log.hideFolder(documents, "%DOCUMENTS%");
}
