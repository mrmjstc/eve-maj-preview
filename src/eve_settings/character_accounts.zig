//! Which account each character is on, learned from running clients and kept in character_accounts.json, since EVE's settings files don't say; main thread only.
const std = @import("std");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("../config/files.zig");
const scout = @import("../clients/scout.zig");
const character_ids_mod = @import("../chatlog/character_ids.zig");
const running_clients = @import("running_clients.zig");
const log = @import("../log.zig");

const AccountId = running_clients.AccountId;
const CharacterId = running_clients.CharacterId;
const CharacterIds = character_ids_mod.CharacterIds;
const slog = log.Scoped("eve_settings");

pub const AccountMap = std.array_hash_map.Auto(CharacterId, AccountId);

/// Written only by this module.
const FILE_NAME = files.CHARACTER_ACCOUNTS_FILE;

pub const CharacterAccounts = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    accounts: AccountMap = .empty,
    /// Each open client's account by process ID, null if it can't be told, so its arguments are read only once.
    clients: std.array_hash_map.Auto(u32, ?AccountId) = .empty,

    /// Starts empty if the file is missing or unreadable; the accounts are learned again as the characters log in.
    pub fn load(allocator: std.mem.Allocator, io: std.Io) CharacterAccounts {
        var self: CharacterAccounts = .{ .allocator = allocator, .io = io };
        const content = std.Io.Dir.cwd().readFileAlloc(io, FILE_NAME, allocator, .limited(files.MAX_CONFIG_FILE_SIZE)) catch |err| {
            if (err != error.FileNotFound) slog.warn("Failed to read '{s}': {}", .{ FILE_NAME, err });
            return self;
        };
        defer allocator.free(content);
        self.parse(content) catch |err| slog.warn("Failed to parse '{s}': {}", .{ FILE_NAME, err });
        return self;
    }

    pub fn deinit(self: *CharacterAccounts) void {
        self.accounts.deinit(self.allocator);
        self.clients.deinit(self.allocator);
    }

    /// Null until the character has been seen running.
    pub fn get(self: *const CharacterAccounts, character: CharacterId) ?AccountId {
        return self.accounts.get(character);
    }

    /// Learns the account of each character logged in, and saves the file when one is new.
    pub fn follow(self: *CharacterAccounts, windows: []const scout.EveWindow, character_ids: *CharacterIds) void {
        self.forgetClosed(windows);
        var has_news = false;
        for (windows) |window| {
            if (!window.is_eve_client) continue;
            has_news = self.followClient(&window, character_ids) catch |err| blk: {
                slog.warn("Failed to learn which account '{s}' is on: {}", .{ window.character_name, err });
                break :blk false;
            } or has_news;
        }
        if (has_news) self.save();
    }

    /// Whether it taught anything new.
    fn followClient(self: *CharacterAccounts, window: *const scout.EveWindow, character_ids: *CharacterIds) !bool {
        const entry = try self.clients.getOrPut(self.allocator, window.process_id);
        var has_news = false;
        if (!entry.found_existing) {
            const client = running_clients.read(self.allocator, window.process_id);
            entry.value_ptr.* = client.account;
            if (client.character) |character| {
                if (client.account) |account| has_news = try self.learn(character, account);
            }
        }
        const account = entry.value_ptr.* orelse return has_news;
        if (scout.isGenericCharacterName(window.character_name)) return has_news;
        const id_text = try character_ids.get(self.allocator, window.character_name) orelse return has_news;
        defer self.allocator.free(id_text);
        const character = running_clients.parseId(CharacterId, id_text) orelse return has_news;
        return try self.learn(character, account) or has_news;
    }

    /// Their process IDs can be reused for new clients.
    fn forgetClosed(self: *CharacterAccounts, windows: []const scout.EveWindow) void {
        var index: usize = self.clients.count();
        while (index > 0) {
            index -= 1;
            const process_id = self.clients.keys()[index];
            const is_open = for (windows) |window| {
                if (window.process_id == process_id) break true;
            } else false;
            if (!is_open) self.clients.swapRemoveAt(index);
        }
    }

    /// Whether it's new; a character moved to another account takes the newer one.
    fn learn(self: *CharacterAccounts, character: CharacterId, account: AccountId) !bool {
        const entry = try self.accounts.getOrPut(self.allocator, character);
        if (entry.found_existing and entry.value_ptr.* == account) return false;
        entry.value_ptr.* = account;
        return true;
    }

    fn save(self: *const CharacterAccounts) void {
        const json = self.toJson(self.allocator) catch |err| {
            slog.err("Failed to save '{s}': {}", .{ FILE_NAME, err });
            return;
        };
        defer self.allocator.free(json);
        // Logs its own failure.
        atomic_file.write(self.allocator, self.io, FILE_NAME, json) catch return;
        slog.info("Saved which account each of {d} character(s) is on", .{self.accounts.count()});
    }

    fn parse(self: *CharacterAccounts, content: []const u8) !void {
        const parsed = try std.json.parseFromSlice(std.json.ArrayHashMap(u64), self.allocator, content, .{});
        defer parsed.deinit();
        var it = parsed.value.map.iterator();
        while (it.next()) |entry| {
            const character = running_clients.parseId(CharacterId, entry.key_ptr.*) orelse return error.InvalidCharacterId;
            _ = try self.learn(character, @fromBackingInt(entry.value_ptr.*));
        }
    }

    /// `{character ID: account ID}`; caller owns the result.
    fn toJson(self: *const CharacterAccounts, allocator: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        var json_writer: std.json.Stringify = .{ .writer = &out.writer, .options = .{ .whitespace = .indent_2 } };
        try json_writer.beginObject();
        for (self.accounts.keys(), self.accounts.values()) |character, account| {
            var key_buffer: [20]u8 = undefined;
            try json_writer.objectField(std.mem.print(&key_buffer, "{d}", .{@backingInt(character)}) catch unreachable);
            try json_writer.write(@backingInt(account));
        }
        try json_writer.endObject();
        return out.toOwnedSlice();
    }
};

const testing = std.testing;

fn testAccounts() CharacterAccounts {
    return .{ .allocator = testing.allocator, .io = testing.io };
}

test "what's learned is written and read back" {
    var accounts = testAccounts();
    defer accounts.deinit();
    try testing.expect(try accounts.learn(@fromBackingInt(42), @fromBackingInt(77)));
    try testing.expect(try accounts.learn(@fromBackingInt(43), @fromBackingInt(77)));
    const json = try accounts.toJson(testing.allocator);
    defer testing.allocator.free(json);
    try testing.expectEqualStrings("{\n  \"42\": 77,\n  \"43\": 77\n}", json);

    var read_back = testAccounts();
    defer read_back.deinit();
    try read_back.parse(json);
    try testing.expectEqual(2, read_back.accounts.count());
    try testing.expectEqual(77, @backingInt(read_back.get(@fromBackingInt(43)).?));
}

test "only news counts as learned, and the newer account wins" {
    var accounts = testAccounts();
    defer accounts.deinit();
    try testing.expect(try accounts.learn(@fromBackingInt(42), @fromBackingInt(77)));
    try testing.expect(!try accounts.learn(@fromBackingInt(42), @fromBackingInt(77)));
    try testing.expect(try accounts.learn(@fromBackingInt(42), @fromBackingInt(88)));
    try testing.expectEqual(88, @backingInt(accounts.get(@fromBackingInt(42)).?));
    try testing.expectEqual(null, accounts.get(@fromBackingInt(43)));
}

test "a client's account is remembered only while its window is open" {
    var accounts = testAccounts();
    defer accounts.deinit();
    try accounts.clients.put(testing.allocator, 9, @fromBackingInt(77));
    try accounts.clients.put(testing.allocator, 10, null);
    accounts.forgetClosed(&.{.{ .window = .fromInt(1), .character_name = "Pilot One", .process_id = 10, .is_eve_client = true }});
    try testing.expectEqual(1, accounts.clients.count());
    try testing.expect(accounts.clients.contains(10));
}

test "a damaged file is an error" {
    var accounts = testAccounts();
    defer accounts.deinit();
    try testing.expectError(error.InvalidCharacterId, accounts.parse("{\"Pilot One\": 77}"));
}
