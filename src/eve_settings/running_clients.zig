//! Which account and character each running EVE client was started for, from its launcher's arguments, and which settings files it may write as it closes.
const std = @import("std");
const process_arguments = @import("../platform/process_arguments.zig");
const log = @import("../log.zig");

const slog = log.Scoped("eve_settings");

/// The client itself, which outlives its window by a few seconds.
const EXECUTABLE_NAME = "exefile.exe";
/// Base64 of text ending in `:<account>:<character>`, the character left out if the launcher didn't choose one.
const LAUNCHER_DATA_ARGUMENT = "/LauncherData=";
/// Far past the launcher's, which is under 100 bytes.
const MAX_LAUNCHER_DATA_LENGTH = 1024;

/// As in core_char_<id>.dat, and as ESI knows it.
pub const CharacterId = enum(u64) { _ };
/// As in core_user_<id>.dat.
pub const AccountId = enum(u64) { _ };

pub const RunningClient = struct {
    process_id: u32,
    /// Null for a client started without the launcher, or whose arguments can't be read.
    account: ?AccountId = null,
    /// The one the launcher chose; another may have logged in since.
    character: ?CharacterId = null,

    /// Whether it may write `character`'s file as it closes; true whenever that can't be ruled out, as with a null `account`, not known.
    pub fn mayWriteCharacter(self: *const RunningClient, character: CharacterId, account: ?AccountId) bool {
        // Any of the account's characters may be logged in by now.
        return self.character == character or self.mayWriteAccount(account orelse return true);
    }

    /// Whether it may write `account`'s file as it closes; true whenever that can't be ruled out.
    pub fn mayWriteAccount(self: *const RunningClient, account: AccountId) bool {
        const own_account = self.account orelse return true;
        return own_account == account;
    }
};

/// The clients running when first asked for, so a pass with nothing to copy never lists them.
pub const Snapshot = struct {
    /// Holds the list.
    arena: std.mem.Allocator,
    clients: ?[]const RunningClient = null,

    /// Logs its own failure.
    pub fn get(self: *Snapshot) ![]const RunningClient {
        if (self.clients) |clients| return clients;
        const clients = try list(self.arena);
        self.clients = clients;
        return clients;
    }
};

/// Every client still running, with or without a window (it outlives its window by a few seconds), in `arena`; logs its own failure.
pub fn list(arena: std.mem.Allocator) ![]const RunningClient {
    const process_ids = process_arguments.findProcesses(arena, EXECUTABLE_NAME) catch |err| {
        slog.err("Failed to list the running EVE clients: {}", .{err});
        return err;
    };
    const clients = try arena.alloc(RunningClient, process_ids.len);
    for (process_ids, clients) |process_id, *client| client.* = read(arena, process_id);
    return clients;
}

/// Without an account if its arguments can't be read; logs its own failure.
pub fn read(allocator: std.mem.Allocator, process_id: u32) RunningClient {
    var arguments = process_arguments.read(allocator, process_id) catch |err| {
        slog.warn("Failed to read which account pid {d} is on: {}", .{ process_id, err });
        return .{ .process_id = process_id };
    };
    defer arguments.deinit(allocator);
    var it = arguments.iterate();
    // The rest, a login token among them, isn't looked at.
    while (it.next()) |argument| {
        if (std.ascii.startsWithIgnoreCase(argument, LAUNCHER_DATA_ARGUMENT)) return parseLauncherData(process_id, argument[LAUNCHER_DATA_ARGUMENT.len..]);
    }
    return .{ .process_id = process_id };
}

/// Null unless `text` is a whole number above zero.
pub fn parseId(comptime Id: type, text: []const u8) ?Id {
    if (text.len == 0) return null;
    // parseInt also takes a sign and underscores.
    for (text) |char| {
        if (!std.ascii.isDigit(char)) return null;
    }
    const number = std.fmt.parseInt(u64, text, 10) catch return null;
    return if (number == 0) null else @fromBackingInt(number);
}

fn parseLauncherData(process_id: u32, encoded: []const u8) RunningClient {
    var client: RunningClient = .{ .process_id = process_id };
    const decoder = std.base64.standard.Decoder;
    var buffer: [MAX_LAUNCHER_DATA_LENGTH]u8 = undefined;
    const length = decoder.calcSizeForSlice(encoded) catch return client;
    if (length > buffer.len) return client;
    decoder.decode(buffer[0..length], encoded) catch return client;
    var fields = std.mem.splitBackwardsScalar(u8, buffer[0..length], ':');
    const character = fields.first();
    const account = fields.next() orelse return client;
    client.account = parseId(AccountId, account);
    client.character = parseId(CharacterId, character);
    return client;
}

const testing = std.testing;

fn testLauncherData(comptime text: []const u8) RunningClient {
    var buffer: [std.base64.standard.Encoder.calcSize(text.len)]u8 = undefined;
    return parseLauncherData(9, std.base64.standard.Encoder.encode(&buffer, text));
}

test "the launcher's data names the account, and the character it chose" {
    const chosen = testLauncherData("eve-online:tranquility::77:42");
    try testing.expectEqual(@as(AccountId, @fromBackingInt(77)), chosen.account.?);
    try testing.expectEqual(@as(CharacterId, @fromBackingInt(42)), chosen.character.?);
    const unchosen = testLauncherData("eve-online:tranquility::77:");
    try testing.expectEqual(@as(AccountId, @fromBackingInt(77)), unchosen.account.?);
    try testing.expectEqual(null, unchosen.character);
}

test "data that isn't the launcher's names no account" {
    try testing.expectEqual(null, testLauncherData("42").account);
    try testing.expectEqual(null, testLauncherData("a:b").account);
    try testing.expectEqual(null, parseLauncherData(9, "not base64!").account);
    try testing.expectEqual(null, parseLauncherData(9, &@as([4000]u8, @splat('A'))).account);
}

test "parseId takes only whole numbers above zero" {
    try testing.expectEqual(@as(CharacterId, @fromBackingInt(42)), parseId(CharacterId, "42").?);
    for ([_][]const u8{ "", "0", "_", "+4", "4_2", "-1", "42a", "99999999999999999999" }) |text| {
        try testing.expectEqual(null, parseId(CharacterId, text));
    }
}

test "a client may write its account's files, and any it can't be told apart from" {
    const character: CharacterId = @fromBackingInt(42);
    const own: AccountId = @fromBackingInt(77);
    const other: AccountId = @fromBackingInt(88);
    const client: RunningClient = .{ .process_id = 9, .account = own, .character = @fromBackingInt(43) };
    try testing.expect(client.mayWriteAccount(own));
    try testing.expect(!client.mayWriteAccount(other));
    try testing.expect(client.mayWriteCharacter(character, own));
    try testing.expect(client.mayWriteCharacter(character, null));
    try testing.expect(!client.mayWriteCharacter(character, other));
    try testing.expect(client.mayWriteCharacter(@fromBackingInt(43), other));
}

test "a client whose account isn't known may write every file" {
    const unknown: RunningClient = .{ .process_id = 9 };
    try testing.expect(unknown.mayWriteAccount(@fromBackingInt(88)));
    try testing.expect(unknown.mayWriteCharacter(@fromBackingInt(42), @fromBackingInt(88)));
}
