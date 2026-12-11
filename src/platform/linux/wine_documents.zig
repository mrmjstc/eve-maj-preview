//! Where EVE running under Wine or Proton keeps Documents, the folder its logs go in.
const std = @import("std");

/// EVE Online's Steam app ID, which names its Proton prefix.
const EVE_STEAM_APP_ID = "8500";
/// Steam's folder, from the home folder: the usual install, its older link, and the Flatpak.
const STEAM_ROOTS = [_][]const u8{ ".local/share/Steam", ".steam/steam", ".var/app/com.valvesoftware.Steam/.local/share/Steam" };
/// Proton's Windows user, the same on every machine.
const PROTON_USER = "steamuser";

/// Each field borrowed from the caller's environment.
pub const Environment = struct {
    home: []const u8,
    wine_prefix: ?[]const u8 = null,
    /// Names the Windows user of a plain Wine prefix.
    user: ?[]const u8 = null,
};

/// The first candidate holding EVE's logs, else the first candidate, which a later install may create; caller owns it.
pub fn find(allocator: std.mem.Allocator, environment: Environment) ![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const found = try candidates(arena, environment);
    for (found) |documents_dir| {
        const logs_dir = try arena.printSentinel("{s}/EVE/logs", .{documents_dir}, 0);
        if (std.c.access(logs_dir.ptr, std.c.F_OK) == 0) return allocator.dupe(u8, documents_dir);
    }
    return allocator.dupe(u8, found[0]);
}

/// In the order `find` tries them: WINEPREFIX, as the user chose it, then Steam's Proton prefixes, then Wine's default prefix.
fn candidates(arena: std.mem.Allocator, environment: Environment) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    if (environment.wine_prefix) |prefix| {
        if (environment.user) |user| try list.append(arena, try wineDocuments(arena, prefix, user));
    }
    for (STEAM_ROOTS) |root| {
        const prefix = try arena.print("{s}/{s}/steamapps/compatdata/{s}/pfx", .{ environment.home, root, EVE_STEAM_APP_ID });
        try list.append(arena, try wineDocuments(arena, prefix, PROTON_USER));
    }
    if (environment.user) |user| {
        const prefix = try arena.print("{s}/.wine", .{environment.home});
        try list.append(arena, try wineDocuments(arena, prefix, user));
    }
    return list.items;
}

fn wineDocuments(arena: std.mem.Allocator, prefix: []const u8, user: []const u8) ![]const u8 {
    return arena.print("{s}/drive_c/users/{s}/Documents", .{ prefix, user });
}

const testing = std.testing;

test "WINEPREFIX comes first, then Steam's Proton prefixes, then the default Wine prefix" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const found = try candidates(arena_state.allocator(), .{ .home = "/home/pilot", .wine_prefix = "/games/eve", .user = "pilot" });
    try testing.expectEqual(STEAM_ROOTS.len + 2, found.len);
    try testing.expectEqualStrings("/games/eve/drive_c/users/pilot/Documents", found[0]);
    try testing.expectEqualStrings("/home/pilot/.local/share/Steam/steamapps/compatdata/8500/pfx/drive_c/users/steamuser/Documents", found[1]);
    try testing.expectEqualStrings("/home/pilot/.wine/drive_c/users/pilot/Documents", found[found.len - 1]);
}

test "without a user, only Proton's prefixes are tried" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const found = try candidates(arena_state.allocator(), .{ .home = "/home/pilot", .wine_prefix = "/games/eve" });
    try testing.expectEqual(STEAM_ROOTS.len, found.len);
}
