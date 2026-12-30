//! Finds the Documents folder, which holds EVE's logs, and the local app data folder, which holds its settings, under Wine or Proton.
const std = @import("std");
const local_app_data = @import("../local_app_data.zig");
const proc = @import("proc.zig");
const log = @import("../../log.zig");

const Folder = local_app_data.Folder;
const slog = log.Scoped("wine_documents");

/// EVE Online's Steam app ID, which names its Proton prefix.
const EVE_STEAM_APP_ID = "8500";
/// Steam's folder, from the home folder: the usual install, its older link, and the Flatpak.
const STEAM_ROOTS = [_][]const u8{ ".local/share/Steam", ".steam/steam", ".var/app/com.valvesoftware.Steam/.local/share/Steam" };
/// Folders, from the home folder, holding a Wine prefix per game or bottle: Lutris's default, then Bottles' and its Flatpak's.
const PREFIX_COLLECTIONS = [_][]const u8{ "Games", ".local/share/bottles/bottles", ".var/app/com.usebottles.bottles/data/bottles/bottles" };
/// Wine's default prefix, from the home folder.
const DEFAULT_PREFIX = ".wine";
/// Proton's name for the prefix inside each game's folder.
const PROTON_PREFIX = "pfx";
/// Proton's Windows user, the same on every machine.
const PROTON_USER = "steamuser";
/// Far past a libraryfolders.vdf listing every drive's library.
const MAX_LIBRARY_LIST_SIZE = 256 * 1024;

pub const Environment = struct {
    /// Borrowed.
    home: []const u8,
    /// Borrowed.
    wine_prefix: ?[]const u8 = null,
    /// Borrowed; names the Windows user of a plain Wine prefix.
    user: ?[]const u8 = null,
};

/// The Documents holding EVE's logs in the first prefix that has them, else where EVE would log in the likeliest one; caller owns it.
pub fn find(allocator: std.mem.Allocator, environment: Environment) ![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (try searchedPrefixes(arena, environment)) |prefix| {
        if (try documentsWithLogs(arena, prefix)) |documents_dir| return allocator.dupe(u8, documents_dir);
    }
    return allocator.dupe(u8, try likeliestDocuments(arena, environment));
}

/// Caller owns the Documents holding EVE's logs in process `process_id`'s Wine prefix; null until EVE has logged there, or if it can't be read.
pub fn findForProcess(allocator: std.mem.Allocator, process_id: u32, home: []const u8) !?[]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try proc.environment(arena, process_id) orelse return null;
    const documents_dir = try documentsWithLogs(arena, try processPrefix(arena, entries, home)) orelse return null;
    return try allocator.dupe(u8, documents_dir);
}

/// Every prefix's local app data that holds EVE's settings, once each, in `arena`.
pub fn findLocalAppData(arena: std.mem.Allocator, environment: Environment) ![]const Folder {
    var prefix_names: std.array_hash_map.String([]const u8) = .empty;
    for (try searchedPrefixes(arena, environment)) |prefix| {
        const users_dir = try usersDir(arena, prefix);
        for (try entryNames(arena, users_dir)) |user| {
            const path = try arena.printSentinel("{s}/{s}/AppData/Local", .{ users_dir, user }, 0);
            const settings_dir = try arena.printSentinel("{s}/CCP/EVE", .{path}, 0);
            if (std.c.access(settings_dir.ptr, std.c.F_OK) != 0) continue;
            // Steam's folder is reached through its older link too.
            var resolved_buffer: [std.c.PATH_MAX]u8 = undefined;
            const resolved = std.c.realpath(path.ptr, &resolved_buffer) orelse {
                slog.warn("Failed to resolve '{s}', leaving out its EVE settings: error {d}", .{ path, std.c.errno(-1) });
                continue;
            };
            const entry = try prefix_names.getOrPut(arena, try arena.dupe(u8, std.mem.span(resolved)));
            if (!entry.found_existing) entry.value_ptr.* = prefixName(prefix);
        }
    }
    const folders = try arena.alloc(Folder, prefix_names.count());
    for (prefix_names.keys(), prefix_names.values(), folders) |path, name, *folder| folder.* = .{ .path = path, .prefix_name = name };
    return folders;
}

/// In find's order: WINEPREFIX, each Steam library's Proton prefix, each Lutris or Bottles prefix, then Wine's default.
pub fn searchedPrefixes(arena: std.mem.Allocator, environment: Environment) ![]const []const u8 {
    var prefixes: std.ArrayList([]const u8) = .empty;
    if (environment.wine_prefix) |prefix| try prefixes.append(arena, prefix);
    for (STEAM_ROOTS) |root| {
        const steam_dir = try arena.print("{s}/{s}", .{ environment.home, root });
        try prefixes.append(arena, try protonPrefix(arena, steam_dir));
        const library_list_path = try arena.printSentinel("{s}/steamapps/libraryfolders.vdf", .{steam_dir}, 0);
        const library_list = proc.readAll(library_list_path, try arena.alloc(u8, MAX_LIBRARY_LIST_SIZE)) orelse continue;
        for (try libraryPaths(arena, library_list)) |library_dir| try prefixes.append(arena, try protonPrefix(arena, library_dir));
    }
    for (PREFIX_COLLECTIONS) |collection| {
        const collection_dir = try arena.print("{s}/{s}", .{ environment.home, collection });
        for (try entryNames(arena, collection_dir)) |name| try prefixes.append(arena, try arena.print("{s}/{s}", .{ collection_dir, name }));
    }
    try prefixes.append(arena, try arena.print("{s}/" ++ DEFAULT_PREFIX, .{environment.home}));
    return prefixes.items;
}

/// Where EVE would log before it has: the chosen WINEPREFIX's, else Proton's in the usual Steam folder.
fn likeliestDocuments(arena: std.mem.Allocator, environment: Environment) ![]const u8 {
    if (environment.wine_prefix) |prefix| {
        if (environment.user) |user| return arena.print("{s}/drive_c/users/{s}/Documents", .{ prefix, user });
    }
    const prefix = try protonPrefix(arena, try arena.print("{s}/{s}", .{ environment.home, STEAM_ROOTS[0] }));
    return arena.print("{s}/drive_c/users/" ++ PROTON_USER ++ "/Documents", .{prefix});
}

/// Wine's own rule, WINEPREFIX else ~/.wine; Proton sets WINEPREFIX, and STEAM_COMPAT_DATA_PATH names its folder too.
fn processPrefix(arena: std.mem.Allocator, entries: []const u8, home: []const u8) ![]const u8 {
    if (proc.environmentValue(entries, "WINEPREFIX")) |prefix| {
        if (prefix.len > 0) return prefix;
    }
    if (proc.environmentValue(entries, "STEAM_COMPAT_DATA_PATH")) |data_dir| {
        if (data_dir.len > 0) return arena.print("{s}/" ++ PROTON_PREFIX, .{data_dir});
    }
    return arena.print("{s}/" ++ DEFAULT_PREFIX, .{home});
}

fn protonPrefix(arena: std.mem.Allocator, library_dir: []const u8) ![]const u8 {
    return arena.print("{s}/steamapps/compatdata/" ++ EVE_STEAM_APP_ID ++ "/" ++ PROTON_PREFIX, .{library_dir});
}

/// Steam for Proton's, else its folder's name, which Lutris and Bottles take from the game or bottle; borrows from `prefix`.
fn prefixName(prefix: []const u8) []const u8 {
    const name = std.Io.Dir.path.basename(prefix);
    return if (std.mem.eql(u8, name, PROTON_PREFIX)) "Steam" else name;
}

/// Holds a folder per Windows user.
fn usersDir(arena: std.mem.Allocator, prefix: []const u8) ![]const u8 {
    return arena.print("{s}/drive_c/users", .{prefix});
}

/// The Documents of whichever Windows user in `prefix` has EVE's logs: Proton's steamuser, or the Linux user in a plain Wine prefix.
fn documentsWithLogs(arena: std.mem.Allocator, prefix: []const u8) !?[]const u8 {
    const users_dir = try usersDir(arena, prefix);
    for (try entryNames(arena, users_dir)) |user| {
        const documents_dir = try arena.print("{s}/{s}/Documents", .{ users_dir, user });
        const logs_dir = try arena.printSentinel("{s}/EVE/logs", .{documents_dir}, 0);
        if (std.c.access(logs_dir.ptr, std.c.F_OK) == 0) return documents_dir;
    }
    return null;
}

/// Every entry but `.` and `..`, in `arena`; empty if `dir_path` can't be listed, e.g. when it doesn't exist.
fn entryNames(arena: std.mem.Allocator, dir_path: []const u8) ![]const []const u8 {
    const terminated_path = try arena.dupeSentinel(u8, dir_path, 0);
    const dir = std.c.opendir(terminated_path.ptr) orelse return &.{};
    defer _ = std.c.closedir(dir);
    var names: std.ArrayList([]const u8) = .empty;
    while (std.c.readdir(dir)) |entry| {
        const name = std.mem.sliceTo(&entry.name, 0);
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        try names.append(arena, try arena.dupe(u8, name));
    }
    return names.items;
}

/// Each library folder in Steam's libraryfolders.vdf, from its `"path"` lines.
fn libraryPaths(arena: std.mem.Allocator, library_list: []const u8) ![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.tokenizeScalar(u8, library_list, '\n');
    while (lines.next()) |line| {
        const rest = std.mem.cutPrefix(u8, std.mem.trim(u8, line, " \t\r"), "\"path\"") orelse continue;
        const quoted = std.mem.trim(u8, rest, " \t");
        if (quoted.len < 2 or quoted[0] != '"' or quoted[quoted.len - 1] != '"') continue;
        try paths.append(arena, quoted[1 .. quoted.len - 1]);
    }
    return paths.items;
}

const testing = std.testing;

test "libraryPaths reads every library's folder from libraryfolders.vdf" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const library_list =
        \\"libraryfolders"
        \\{
        \\    "0"
        \\    {
        \\        "path"        "/home/pilot/.local/share/Steam"
        \\        "label"        ""
        \\    }
        \\    "1"
        \\    {
        \\        "path"        "/mnt/games/SteamLibrary"
        \\        "apps"
        \\        {
        \\            "8500"        "1234"
        \\        }
        \\    }
        \\}
    ;
    const paths = try libraryPaths(arena_state.allocator(), library_list);
    try testing.expectEqual(2, paths.len);
    try testing.expectEqualStrings("/home/pilot/.local/share/Steam", paths[0]);
    try testing.expectEqualStrings("/mnt/games/SteamLibrary", paths[1]);
}

test "a client's prefix is its WINEPREFIX, else Proton's data folder, else Wine's default" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("/games/eve", try processPrefix(arena, "STEAM_COMPAT_DATA_PATH=/steam/8500\x00WINEPREFIX=/games/eve\x00", "/home/pilot"));
    try testing.expectEqualStrings("/steam/8500/pfx", try processPrefix(arena, "STEAM_COMPAT_DATA_PATH=/steam/8500\x00", "/home/pilot"));
    try testing.expectEqualStrings("/home/pilot/.wine", try processPrefix(arena, "WINEPREFIX=\x00HOME=/home/pilot\x00", "/home/pilot"));
}

test "before EVE has logged, the chosen WINEPREFIX is likeliest, else Proton's usual prefix" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("/games/eve/drive_c/users/pilot/Documents", try likeliestDocuments(arena, .{ .home = "/home/pilot", .wine_prefix = "/games/eve", .user = "pilot" }));
    try testing.expectEqualStrings("/home/pilot/.local/share/Steam/steamapps/compatdata/8500/pfx/drive_c/users/steamuser/Documents", try likeliestDocuments(arena, .{ .home = "/home/pilot", .wine_prefix = "/games/eve" }));
}

test "a prefix goes by Steam for Proton's, else by its folder" {
    try testing.expectEqualStrings("Steam", prefixName("/home/pilot/.local/share/Steam/steamapps/compatdata/8500/pfx"));
    try testing.expectEqualStrings("eve-online", prefixName("/home/pilot/Games/eve-online/"));
    try testing.expectEqualStrings(".wine", prefixName("/home/pilot/.wine"));
}
