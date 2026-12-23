//! The characters and EVE settings profiles found on disk, as the EVE Settings tab names and lists them; main thread only.
const std = @import("std");
const config = @import("../../../config.zig");
const copy_pass = @import("../../../eve_settings/copy_pass.zig");
const copy_plan = @import("../../../eve_settings/copy_plan.zig");
const running_clients = @import("../../../eve_settings/running_clients.zig");
const settings_file = @import("../../../eve_settings/settings_file.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const CharacterId = running_clients.CharacterId;
const Folder = copy_plan.Folder;
const Owner = settings_file.Owner;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

pub const Scan = struct {
    arena: std.heap.ArenaAllocator,
    /// Owned by `arena`.
    folders: []const Folder,
    /// Everyone with settings in any of `folders`, sorted by name; owned by `arena`.
    characters: []const CharacterId,

    /// Null, once logged, if it failed.
    pub fn read(window: *Window) ?Scan {
        const environ_map = config.environMap() orelse {
            slog.err("Failed to scan EVE settings profiles: the environment isn't loaded yet", .{});
            return null;
        };
        var arena: std.heap.ArenaAllocator = .init(window.allocator);
        return readInto(window, &arena, environ_map) catch |err| {
            arena.deinit();
            slog.err("Failed to scan EVE settings profiles: {}", .{err});
            return null;
        };
    }

    fn readInto(window: *Window, arena_state: *std.heap.ArenaAllocator, environ_map: *const std.process.Environ.Map) !Scan {
        const arena = arena_state.allocator();
        const folders = try copy_pass.findFolders(arena, window.session.appContext().io, environ_map);
        var characters: std.array_hash_map.Auto(CharacterId, void) = .empty;
        for (folders) |folder| {
            for (folder.characters) |file| try characters.put(arena, file.character, {});
        }
        try sortByName(window, characters.keys());
        return .{ .folders = folders, .characters = characters.keys(), .arena = arena_state.* };
    }

    pub fn deinit(self: *Scan) void {
        self.arena.deinit();
    }

    /// Those whose name isn't known, in `arena`.
    pub fn unnamed(self: *const Scan, window: *Window, arena: std.mem.Allocator) ![]const CharacterId {
        var characters: std.ArrayList(CharacterId) = .empty;
        for (self.characters) |character| {
            if (try nameOf(window, arena, character) == null) try characters.append(arena, character);
        }
        return characters.items;
    }
};

/// Its name, or its ID until that's known, in `arena`.
pub fn labelOf(window: *Window, arena: std.mem.Allocator, character: CharacterId) ![]const u8 {
    return try nameOf(window, arena, character) orelse try arena.print("{d}", .{@backingInt(character)});
}

/// "Pilot One, Pilot Two", in `arena`.
pub fn labelsOf(window: *Window, arena: std.mem.Allocator, characters: []const CharacterId) ![]const u8 {
    const labels = try arena.alloc([]const u8, characters.len);
    for (characters, labels) |character, *label| label.* = try labelOf(window, arena, character);
    return std.mem.join(arena, ", ", labels);
}

/// Whom the files in `owners` belong to, in `arena`: every character known to be on an account.
pub fn ownerLabels(window: *Window, arena: std.mem.Allocator, owners: []const Owner) ![]const u8 {
    var labels: std.array_hash_map.String(void) = .empty;
    for (owners) |owner| {
        switch (owner) {
            .character => |character| try labels.put(arena, try labelOf(window, arena, character), {}),
            .account => |account| {
                const accounts = &window.session.appContext().character_accounts.accounts;
                var is_known = false;
                for (accounts.keys(), accounts.values()) |character, character_account| {
                    if (character_account != account) continue;
                    is_known = true;
                    try labels.put(arena, try labelOf(window, arena, character), {});
                }
                if (!is_known) try labels.put(arena, try arena.print("{d}", .{@backingInt(account)}), {});
            },
        }
    }
    return std.mem.join(arena, ", ", labels.keys());
}

/// The characters logged in on `process_ids`, or EVE for a client at the login screen or still closing; in `arena`.
pub fn clientLabels(window: *Window, arena: std.mem.Allocator, process_ids: []const u32) ![]const u8 {
    var labels: std.array_hash_map.String(void) = .empty;
    for (process_ids) |process_id| {
        const label = for (window.session.appContext().scout.eveWindows()) |client| {
            if (client.process_id == process_id) break client.character_name;
        } else "EVE";
        try labels.put(arena, label, {});
    }
    return std.mem.join(arena, ", ", labels.keys());
}

fn nameOf(window: *Window, arena: std.mem.Allocator, character: CharacterId) !?[]const u8 {
    return window.session.appContext().character_ids.nameOf(arena, try arena.print("{d}", .{@backingInt(character)}));
}

/// Those known only by ID first, as digits sort before letters.
fn sortByName(window: *Window, characters: []CharacterId) !void {
    var arena_state: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Named = struct {
        character: CharacterId,
        label: []const u8,

        fn isBefore(_: void, first: @This(), second: @This()) bool {
            return std.ascii.lessThanIgnoreCase(first.label, second.label);
        }
    };
    const named = try arena.alloc(Named, characters.len);
    for (characters, named) |character, *entry| entry.* = .{ .character = character, .label = try labelOf(window, arena, character) };
    std.mem.sort(Named, named, {}, Named.isBefore);
    for (named, characters) |entry, *character| character.* = entry.character;
}
