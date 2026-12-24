//! The local app data folders of the Wine and Proton prefixes EVE has run in.
const std = @import("std");
const local_app_data = @import("../local_app_data.zig");
const wine_documents = @import("wine_documents.zig");
const log = @import("../../log.zig");

const Folder = local_app_data.Folder;
const slog = log.Scoped("local_app_data");

pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const Folder {
    const home = environ_map.get("HOME") orelse {
        slog.warn("Failed to find EVE's settings: HOME isn't set", .{});
        return &.{};
    };
    return wine_documents.findLocalAppData(arena, .{ .home = home, .wine_prefix = environ_map.get("WINEPREFIX") });
}
