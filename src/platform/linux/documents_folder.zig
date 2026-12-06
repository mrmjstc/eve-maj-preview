//! The Documents folder of the Wine or Proton prefix EVE runs in.
const std = @import("std");
const wine_documents = @import("wine_documents.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("documents_folder");

pub const FINDS_CLIENT_FOLDERS = true;

pub fn find(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) !?[]u8 {
    const home = environ_map.get("HOME") orelse {
        slog.warn("Failed to find EVE's log folders: HOME isn't set", .{});
        return null;
    };
    return try wine_documents.find(allocator, .{ .home = home, .wine_prefix = environ_map.get("WINEPREFIX"), .user = environ_map.get("USER") });
}

pub fn findForProcess(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map, process_id: u32) !?[]u8 {
    const home = environ_map.get("HOME") orelse {
        slog.warn("Failed to follow a client's log folders: HOME isn't set", .{});
        return null;
    };
    return wine_documents.findForProcess(allocator, process_id, home);
}
