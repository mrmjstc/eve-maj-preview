//! The EVE settings files that hold a character's window layout or an account's overview: whose each is, whether a running client may write it, and reading it.
const std = @import("std");
const character_accounts = @import("character_accounts.zig");
const layout = @import("layout.zig");
const marshal = @import("marshal.zig");
const running_clients = @import("running_clients.zig");
const log = @import("../log.zig");

const AccountId = running_clients.AccountId;
const AccountMap = character_accounts.AccountMap;
const CharacterId = running_clients.CharacterId;
const RunningClient = running_clients.RunningClient;

const CHARACTER_PREFIX = "core_char_";
const ACCOUNT_PREFIX = "core_user_";
const EXTENSION = ".dat";
/// EVE's run to a few hundred KB.
pub const MAX_SIZE = 16 * 1024 * 1024;

/// Whose settings a file holds.
pub const Owner = union(enum) {
    /// core_char_<id>.dat
    character: CharacterId,
    /// core_user_<id>.dat
    account: AccountId,

    /// Whose file holds `part` for `character`; null while its account isn't known.
    pub fn holding(part: layout.Part, character: CharacterId, accounts: *const AccountMap) ?Owner {
        return switch (part) {
            .windows => .{ .character = character },
            .overview => .{ .account = accounts.get(character) orelse return null },
        };
    }

    pub fn fileName(self: Owner, buffer: *[64]u8) []const u8 {
        return switch (self) {
            .character => |character| std.mem.print(buffer, CHARACTER_PREFIX ++ "{d}" ++ EXTENSION, .{@backingInt(character)}) catch unreachable,
            .account => |account| std.mem.print(buffer, ACCOUNT_PREFIX ++ "{d}" ++ EXTENSION, .{@backingInt(account)}) catch unreachable,
        };
    }

    /// Null for any other file, among them a client's nobody has logged in to, and other tools' copies.
    pub fn parse(file_name: []const u8) ?Owner {
        const stem = std.mem.cutSuffix(u8, file_name, EXTENSION) orelse return null;
        if (std.mem.cutPrefix(u8, stem, CHARACTER_PREFIX)) |id| return .{ .character = running_clients.parseId(CharacterId, id) orelse return null };
        if (std.mem.cutPrefix(u8, stem, ACCOUNT_PREFIX)) |id| return .{ .account = running_clients.parseId(AccountId, id) orelse return null };
        return null;
    }

    /// In `arena`; its ID is shown as a code in a log that hides names.
    pub fn path(self: Owner, arena: std.mem.Allocator, profile_dir: []const u8) ![]const u8 {
        const id = switch (self) {
            .character => |character| @backingInt(character),
            .account => |account| @backingInt(account),
        };
        log.hideName(.character_id, try arena.print("{d}", .{id}));
        var name_buffer: [64]u8 = undefined;
        return std.Io.Dir.path.join(arena, &.{ profile_dir, self.fileName(&name_buffer) });
    }

    /// Whether `client` may write the file as it closes; true whenever that can't be ruled out.
    pub fn mayBeWrittenBy(self: Owner, client: *const RunningClient, accounts: *const AccountMap) bool {
        return switch (self) {
            .character => |character| client.mayWriteCharacter(character, accounts.get(character)),
            .account => |account| client.mayWriteAccount(account),
        };
    }
};

/// In `arena`.
pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !marshal.Dict {
    return parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(MAX_SIZE)));
}

/// In `arena`, borrowing from `content`.
pub fn parse(arena: std.mem.Allocator, content: []const u8) !marshal.Dict {
    return switch (try marshal.decode(arena, content)) {
        .dict => |dict| dict,
        else => error.InvalidSettings,
    };
}

const testing = std.testing;

test "Owner reads the names EVE gives its settings files, and writes them back" {
    var buffer: [64]u8 = undefined;
    for ([_][]const u8{ "core_char_90000001.dat", "core_user_7812345.dat" }) |file_name| {
        try testing.expectEqualStrings(file_name, Owner.parse(file_name).?.fileName(&buffer));
    }
    try testing.expectEqual(90000001, @backingInt(Owner.parse("core_char_90000001.dat").?.character));
    try testing.expectEqual(7812345, @backingInt(Owner.parse("core_user_7812345.dat").?.account));
}

test "Owner skips the files of no character, other tools' copies and backups" {
    for ([_][]const u8{ "core_char__.dat", "core_user__.dat", "core_char_.dat", "core_char_('char', None, 'dat').dat", "core_char_90000001_rift_backup_1.dat", "core_char_90000001.dat.bak", "core_char_90000001.dat.1a2b.tmp", "core_public__.yaml", "prefs.ini" }) |file_name| {
        try testing.expectEqual(null, Owner.parse(file_name));
    }
}

test "a file may be written by its account's client, or by one whose account isn't known" {
    var accounts: AccountMap = .empty;
    defer accounts.deinit(testing.allocator);
    try accounts.put(testing.allocator, @fromBackingInt(42), @fromBackingInt(77));
    try accounts.put(testing.allocator, @fromBackingInt(50), @fromBackingInt(88));
    const known: RunningClient = .{ .process_id = 9, .account = @fromBackingInt(77) };
    try testing.expect(!(Owner{ .character = @fromBackingInt(50) }).mayBeWrittenBy(&known, &accounts));
    try testing.expect(!(Owner{ .account = @fromBackingInt(88) }).mayBeWrittenBy(&known, &accounts));
    try testing.expect((Owner{ .character = @fromBackingInt(42) }).mayBeWrittenBy(&known, &accounts));
    try testing.expect((Owner{ .character = @fromBackingInt(43) }).mayBeWrittenBy(&known, &accounts));
    try testing.expect((Owner{ .account = @fromBackingInt(77) }).mayBeWrittenBy(&known, &accounts));
    const unknown: RunningClient = .{ .process_id = 10 };
    try testing.expect((Owner{ .account = @fromBackingInt(88) }).mayBeWrittenBy(&unknown, &accounts));
}
