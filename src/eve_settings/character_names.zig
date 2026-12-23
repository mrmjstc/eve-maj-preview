//! Asks ESI, when the user presses the button for it, for the names of characters known only by the ID in their settings file's name, on a background thread.
const std = @import("std");
const http_client = @import("../platform/http_client.zig");
const character_ids_mod = @import("../chatlog/character_ids.zig");
const running_clients = @import("running_clients.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const CharacterId = running_clients.CharacterId;
const CharacterIds = character_ids_mod.CharacterIds;
const slog = log.Scoped("eve_settings");

const NAMES_URL = "https://esi.evetech.net/latest/universe/names/?datasource=tranquility";
/// The most ESI takes in one request.
const MAX_IDS_REQUESTED = 1000;

const NamesJob = background.Job(Names, destroyNames);

/// What a lookup found; empty if ESI couldn't be reached, which is logged.
const Names = struct {
    allocator: std.mem.Allocator,
    /// Holds `characters`.
    arena: std.heap.ArenaAllocator,
    characters: std.ArrayList(Character) = .empty,
};

const Character = struct {
    id: u64,
    name: []const u8,
};

/// One of the rows ESI replies with.
const Row = struct {
    category: []const u8,
    id: u64,
    name: []const u8,
};

/// One at a time, for an owner on the main thread.
pub const Lookup = struct {
    job: NamesJob = .{},

    /// A lookup still going frees what it finds.
    pub fn deinit(self: *Lookup) void {
        self.job.deinit();
    }

    pub fn isBusy(self: *const Lookup) bool {
        return self.job.isBusy();
    }

    /// Whether finish has names, or their failure, to pass on.
    pub fn isFinished(self: *const Lookup) bool {
        return self.job.hasResult();
    }

    /// While not busy; asks for at most MAX_IDS_REQUESTED.
    pub fn start(self: *Lookup, allocator: std.mem.Allocator, characters: []const CharacterId) !void {
        const ids = try allocator.alloc(u64, @min(characters.len, MAX_IDS_REQUESTED));
        errdefer allocator.free(ids);
        for (ids, characters[0..ids.len]) |*id, character| id.* = @backingInt(character);
        try self.job.start(allocator, lookUp, .{ids});
    }

    /// Once finished: adds the names to `character_ids`, returning how many there were.
    pub fn finish(self: *Lookup, character_ids: *CharacterIds) !usize {
        const names = self.job.take() orelse return 0;
        defer destroyNames(names.allocator, names);
        for (names.characters.items) |character| {
            var id_buffer: [20]u8 = undefined;
            const id = std.mem.print(&id_buffer, "{d}", .{character.id}) catch unreachable;
            try character_ids.put(character.name, id);
        }
        return names.characters.items.len;
    }
};

/// Owns `ids`.
fn lookUp(run: NamesJob.Run, ids: []const u64) void {
    const allocator = run.allocator();
    defer allocator.free(ids);
    const names = allocator.create(Names) catch |err| {
        slog.err("Failed to look up character names: {}", .{err});
        run.fail();
        return;
    };
    names.* = .{ .allocator = allocator, .arena = .init(allocator) };
    fetchNames(names, ids) catch |err| slog.warn("Failed to look up character names: {}", .{err});
    run.deliver(names);
}

fn fetchNames(names: *Names, ids: []const u64) !void {
    var session: http_client.Session = try .init();
    defer session.deinit();
    try fetchSome(&session, names, ids);
}

/// ESI refuses a whole request for one ID it doesn't know, so the halves are asked for apart until it's found.
fn fetchSome(session: *const http_client.Session, names: *Names, ids: []const u64) !void {
    const arena = names.arena.allocator();
    const request = try std.json.Stringify.valueAlloc(arena, ids, .{});
    const response = try session.send(arena, NAMES_URL, .{ .content_type = "application/json", .payload = request });
    if (response.status == 404) {
        if (ids.len == 1) return;
        const middle = ids.len / 2;
        try fetchSome(session, names, ids[0..middle]);
        return fetchSome(session, names, ids[middle..]);
    }
    if (response.status != 200) {
        slog.warn("Failed to fetch character names: status {d}: {s}", .{ response.status, http_client.loggedBody(response.body) });
        return error.RequestFailed;
    }
    try addNames(names, response.body);
}

/// `body` is ESI's reply, in the names' arena.
fn addNames(names: *Names, body: []const u8) !void {
    const arena = names.arena.allocator();
    const rows = try std.json.parseFromSliceLeaky([]const Row, arena, body, .{ .ignore_unknown_fields = true });
    for (rows) |row| {
        if (!std.mem.eql(u8, row.category, "character")) continue;
        try names.characters.append(arena, .{ .id = row.id, .name = row.name });
    }
}

fn destroyNames(allocator: std.mem.Allocator, names: *Names) void {
    names.arena.deinit();
    allocator.destroy(names);
}

const testing = std.testing;

test "addNames takes the characters out of ESI's reply" {
    var names: Names = .{ .allocator = testing.allocator, .arena = .init(testing.allocator) };
    defer names.arena.deinit();
    try addNames(&names,
        \\[{"category":"character","id":90000001,"name":"Pilot One"},{"category":"corporation","id":98000001,"name":"Some Corp"}]
    );
    try testing.expectEqual(1, names.characters.items.len);
    try testing.expectEqual(90000001, names.characters.items[0].id);
    try testing.expectEqualStrings("Pilot One", names.characters.items[0].name);
}

test "a reply that isn't ESI's is an error" {
    var names: Names = .{ .allocator = testing.allocator, .arena = .init(testing.allocator) };
    defer names.arena.deinit();
    try testing.expectError(error.UnexpectedToken, addNames(&names, "{\"error\":\"down\"}"));
}
