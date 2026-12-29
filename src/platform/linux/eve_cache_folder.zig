//! EVE's resource folder in each Wine and Proton prefix, from the registry value its launcher sets there.
const std = @import("std");
const wine_documents = @import("wine_documents.zig");
const wine_registry = @import("wine_registry.zig");
const proc = @import("proc.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("eve_cache_folder");

/// As Wine writes a key's name in user.reg.
const EVE_KEY = "Software\\\\CCP\\\\EVEONLINE";
const FOLDER_VALUE = "CACHEFOLDER";

pub fn find(arena: std.mem.Allocator) ![]const []const u8 {
    const home = std.mem.span(std.c.getenv("HOME") orelse {
        slog.warn("Failed to find EVE's folder: HOME isn't set", .{});
        return &.{};
    });
    const wine_prefix: ?[]const u8 = if (std.c.getenv("WINEPREFIX")) |prefix| std.mem.span(prefix) else null;
    var folders: std.ArrayList([]const u8) = .empty;
    for (try wine_documents.searchedPrefixes(arena, .{ .home = home, .wine_prefix = wine_prefix })) |prefix| {
        var registry: std.ArrayList(u8) = .empty;
        const registry_path = try arena.printSentinel("{s}/user.reg", .{prefix}, 0);
        proc.readGrowing(arena, registry_path, &registry) catch |err| switch (err) {
            // Most of the folders searched hold no prefix.
            error.OpenFailed => continue,
            else => return err,
        };
        const windows_path = try wine_registry.stringValue(arena, registry.items, EVE_KEY, FOLDER_VALUE) orelse continue;
        const folder = try wine_registry.unixPath(arena, prefix, windows_path) orelse continue;
        try folders.append(arena, folder);
    }
    return folders.items;
}
