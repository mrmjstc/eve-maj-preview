//! The user's Documents folder, which EVE's Mac client logs into.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("documents_folder");

pub const FINDS_CLIENT_FOLDERS = false;

pub fn find(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) !?[]u8 {
    const home = environ_map.get("HOME") orelse {
        slog.warn("Failed to find EVE's log folders: HOME isn't set", .{});
        return null;
    };
    return try std.Io.Dir.path.join(allocator, &.{ home, "Documents" });
}

pub fn findForProcess(_: std.mem.Allocator, _: *const std.process.Environ.Map, _: u32) !?[]u8 {
    return null;
}
