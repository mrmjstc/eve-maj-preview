//! Copies one EVE character's window layout and overview to others in its settings profile, backing up each file first; skips files a running client would write over.
const std = @import("std");
const read_only_file = @import("../../platform/read_only_file.zig");
const atomic_file = @import("../../platform/atomic_file.zig");
const layout = @import("../../eve_settings/layout.zig");
const marshal = @import("../../eve_settings/marshal.zig");
const running_clients = @import("../../eve_settings/running_clients.zig");
const character_accounts = @import("../../eve_settings/character_accounts.zig");
const dated_backup = @import("dated_backup.zig");
const log = @import("../../log.zig");

const AccountId = running_clients.AccountId;
const CharacterAccounts = character_accounts.CharacterAccounts;
const CharacterId = running_clients.CharacterId;
const RunningClient = running_clients.RunningClient;
const Stamp = dated_backup.Stamp;
const slog = log.Scoped("layout_copy");

const CHARACTER_PREFIX = "core_char_";
const ACCOUNT_PREFIX = "core_user_";
const EXTENSION = ".dat";
/// EVE's run to a few hundred KB.
const MAX_FILE_SIZE = 16 * 1024 * 1024;

/// Whose settings a file holds.
pub const Owner = union(enum) {
    /// core_char_<id>.dat
    character: CharacterId,
    /// core_user_<id>.dat
    account: AccountId,

    fn fileName(self: Owner, buffer: *[64]u8) []const u8 {
        return switch (self) {
            .character => |character| std.mem.print(buffer, CHARACTER_PREFIX ++ "{d}" ++ EXTENSION, .{@backingInt(character)}) catch unreachable,
            .account => |account| std.mem.print(buffer, ACCOUNT_PREFIX ++ "{d}" ++ EXTENSION, .{@backingInt(account)}) catch unreachable,
        };
    }

    /// Null for any other file, among them a client's nobody has logged in to, and other tools' copies.
    fn parse(file_name: []const u8) ?Owner {
        const stem = std.mem.cutSuffix(u8, file_name, EXTENSION) orelse return null;
        if (std.mem.cutPrefix(u8, stem, CHARACTER_PREFIX)) |id| return .{ .character = running_clients.parseId(CharacterId, id) orelse return null };
        if (std.mem.cutPrefix(u8, stem, ACCOUNT_PREFIX)) |id| return .{ .account = running_clients.parseId(AccountId, id) orelse return null };
        return null;
    }
};

pub const Outcome = enum {
    written,
    /// It already held the same.
    unchanged,
    /// A running client would write over it; see Report.blocking_clients.
    in_use,
    /// Read-only, as Lock EVE Settings makes it.
    locked,
    /// The character has no settings in this profile yet.
    missing,
    /// Which account the character is on isn't known, so neither is its overview's file.
    unknown_account,
    /// Logged.
    failed,
};

pub const Result = struct {
    owner: Owner,
    outcome: Outcome,
};

/// What became of each file; in the arena of the call that made it.
pub const Report = struct {
    results: []const Result,
    /// Process IDs of the clients that kept a file from being written.
    blocking_clients: []const u32,
};

pub const Request = struct {
    /// Holds every file read and written.
    profile_dir: []const u8,
    source: CharacterId,
    targets: []const CharacterId,
    parts: std.enums.EnumSet(layout.Part),
};

/// What both a copy and a restore need to know.
pub const Context = struct {
    /// Holds the report, and everything read until the call's end.
    arena: std.mem.Allocator,
    io: std.Io,
    accounts: *const CharacterAccounts,
    /// Every client running, from running_clients.list.
    clients: []const RunningClient,
};

const Backup = struct {
    /// Borrows from the parsed name.
    file_name: []const u8,
    owner: Owner,
    stamp: Stamp,
};

/// Collects a Report.
const Reporter = struct {
    context: *const Context,
    results: std.ArrayList(Result) = .empty,
    blocking_clients: std.array_hash_map.Auto(u32, void) = .empty,

    fn add(self: *Reporter, owner: Owner, outcome: Outcome) !void {
        try self.results.append(self.context.arena, .{ .owner = owner, .outcome = outcome });
    }

    /// Whether any running client may write `owner`'s file, noting each that may.
    fn isInUse(self: *Reporter, owner: Owner) !bool {
        var is_in_use = false;
        for (self.context.clients) |*client| {
            const may_write = switch (owner) {
                .character => |character| client.mayWriteCharacter(character, self.context.accounts.get(character)),
                .account => |account| client.mayWriteAccount(account),
            };
            if (!may_write) continue;
            is_in_use = true;
            try self.blocking_clients.put(self.context.arena, client.process_id, {});
        }
        return is_in_use;
    }

    fn report(self: *const Reporter) Report {
        return .{ .results = self.results.items, .blocking_clients = self.blocking_clients.keys() };
    }
};

/// Every character with settings in the profile, in `arena`, lowest ID first.
pub fn listCharacters(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8) ![]CharacterId {
    var characters: std.ArrayList(CharacterId) = .empty;
    var dir = try std.Io.Dir.cwd().openDir(io, profile_dir, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const owner = Owner.parse(entry.name) orelse continue;
        switch (owner) {
            .character => |character| try characters.append(arena, character),
            .account => {},
        }
    }
    std.mem.sort(CharacterId, characters.items, {}, struct {
        fn lessThan(_: void, first: CharacterId, second: CharacterId) bool {
            return @backingInt(first) < @backingInt(second);
        }
    }.lessThan);
    return characters.items;
}

/// Fails before changing anything, which it logs; a target that fails is only reported.
pub fn copy(context: *const Context, request: *const Request) !Report {
    const stamp = Stamp.now() catch |err| {
        slog.err("Failed to date the backups: {}", .{err});
        return err;
    };
    var sources: std.enums.EnumArray(layout.Part, ?marshal.Dict) = .initFill(null);
    var it = request.parts.iterator();
    while (it.next()) |part| {
        const owner = ownerOf(context, part, request.source) orelse {
            slog.err("Failed to copy the overview: its character's account isn't known", .{});
            return error.UnknownAccount;
        };
        const path = try pathOf(context.arena, request.profile_dir, owner);
        sources.set(part, readSettings(context.arena, context.io, path) catch |err| {
            slog.err("Failed to read '{s}' to copy it: {}", .{ path, err });
            return err;
        });
    }

    var reporter: Reporter = .{ .context = context };
    for (std.enums.values(layout.Part)) |part| {
        const source = sources.get(part) orelse continue;
        var done: std.array_hash_map.Auto(Owner, void) = .empty;
        // The source's own file, which the other characters on its account share for the overview.
        try done.put(context.arena, ownerOf(context, part, request.source).?, {});
        for (request.targets) |target| {
            const owner = ownerOf(context, part, target) orelse {
                try reporter.add(.{ .character = target }, .unknown_account);
                continue;
            };
            if ((try done.getOrPut(context.arena, owner)).found_existing) continue;
            const path = try pathOf(context.arena, request.profile_dir, owner);
            const outcome: Outcome = if (try reporter.isInUse(owner)) .in_use else copyInto(context, part, source, path, stamp) catch |err| blk: {
                slog.err("Failed to copy to '{s}': {}", .{ path, err });
                break :blk .failed;
            };
            try reporter.add(owner, outcome);
        }
    }
    return reporter.report();
}

/// When each copy in the profile was backed up, in `arena`, newest first.
pub fn listBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8) ![]const Stamp {
    var stamps: std.array_hash_map.Auto(Stamp, void) = .empty;
    var dir = try std.Io.Dir.cwd().openDir(io, profile_dir, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const backup = parseBackup(entry.name) orelse continue;
        try stamps.put(arena, backup.stamp, {});
    }
    const newest_first = stamps.keys();
    std.mem.sort(Stamp, newest_first, {}, struct {
        fn lessThan(_: void, first: Stamp, second: Stamp) bool {
            return first.order() > second.order();
        }
    }.lessThan);
    return newest_first;
}

/// Puts back every file the copy at `stamp` changed; logs its own failures.
pub fn restore(context: *const Context, profile_dir: []const u8, stamp: Stamp) !Report {
    var reporter: Reporter = .{ .context = context };
    for (try backupsAt(context.arena, context.io, profile_dir, stamp)) |backup| {
        const path = try pathOf(context.arena, profile_dir, backup.owner);
        const backup_path = try std.Io.Dir.path.join(context.arena, &.{ profile_dir, backup.file_name });
        const outcome: Outcome = if (try reporter.isInUse(backup.owner)) .in_use else restoreFile(context, backup_path, path) catch |err| blk: {
            slog.err("Failed to restore '{s}': {}", .{ path, err });
            break :blk .failed;
        };
        try reporter.add(backup.owner, outcome);
    }
    return reporter.report();
}

/// Logs its own failures.
pub fn deleteBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, stamp: Stamp) !void {
    for (try backupsAt(arena, io, profile_dir, stamp)) |backup| {
        const backup_path = try std.Io.Dir.path.join(arena, &.{ profile_dir, backup.file_name });
        std.Io.Dir.cwd().deleteFile(io, backup_path) catch |err| {
            slog.err("Failed to delete backup '{s}': {}", .{ backup_path, err });
            return err;
        };
    }
}

/// Null for any other file, among them Ultra Potato Mode's backups.
fn parseBackup(file_name: []const u8) ?Backup {
    const name = dated_backup.parseName(file_name) orelse return null;
    return .{
        .file_name = file_name,
        .owner = Owner.parse(name.file_name) orelse return null,
        .stamp = name.taken_at orelse return null,
    };
}

/// In `arena`; logs its own failure.
fn backupsAt(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, stamp: Stamp) ![]const Backup {
    return findBackups(arena, io, profile_dir, stamp) catch |err| {
        slog.err("Failed to list the backups in '{s}': {}", .{ profile_dir, err });
        return err;
    };
}

fn findBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, stamp: Stamp) ![]const Backup {
    var backups: std.ArrayList(Backup) = .empty;
    var dir = try std.Io.Dir.cwd().openDir(io, profile_dir, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const backup = parseBackup(entry.name) orelse continue;
        if (backup.stamp.order() != stamp.order()) continue;
        try backups.append(arena, .{ .file_name = try arena.dupe(u8, backup.file_name), .owner = backup.owner, .stamp = stamp });
    }
    return backups.items;
}

/// Whose file holds `part` for `character`; null while its account isn't known.
fn ownerOf(context: *const Context, part: layout.Part, character: CharacterId) ?Owner {
    return switch (part) {
        .windows => .{ .character = character },
        .overview => .{ .account = context.accounts.get(character) orelse return null },
    };
}

/// In `arena`; its ID is shown as a code in a log that hides names.
fn pathOf(arena: std.mem.Allocator, profile_dir: []const u8, owner: Owner) ![]const u8 {
    const id = switch (owner) {
        .character => |character| @backingInt(character),
        .account => |account| @backingInt(account),
    };
    log.hideName(.character_id, try arena.print("{d}", .{id}));
    var name_buffer: [64]u8 = undefined;
    return std.Io.Dir.path.join(arena, &.{ profile_dir, owner.fileName(&name_buffer) });
}

fn readSettings(arena: std.mem.Allocator, io: std.Io, path: []const u8) !marshal.Dict {
    const content = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(MAX_FILE_SIZE));
    return switch (try marshal.decode(arena, content)) {
        .dict => |dict| dict,
        else => error.InvalidSettings,
    };
}

fn copyInto(context: *const Context, part: layout.Part, source: marshal.Dict, path: []const u8, stamp: Stamp) !Outcome {
    if (try unwritable(context, path)) |outcome| return outcome;
    var scratch_state: std.heap.ArenaAllocator = .init(context.arena);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    const before = try readSettings(scratch, context.io, path);
    const after = try layout.copy(scratch, part, source, before);
    const content = try marshal.encode(scratch, .{ .dict = after });
    // Encoded alike, since EVE's own files hold a table this app leaves out.
    if (std.mem.eql(u8, content, try marshal.encode(scratch, .{ .dict = before }))) return .unchanged;
    _ = try dated_backup.make(scratch, context.io, path, stamp);
    try atomic_file.write(scratch, context.io, path, content);
    return .written;
}

fn restoreFile(context: *const Context, backup_path: []const u8, path: []const u8) !Outcome {
    if (try unwritable(context, path)) |outcome| {
        // A file deleted since is put back.
        if (outcome != .missing) return outcome;
    }
    const content = try std.Io.Dir.cwd().readFileAlloc(context.io, backup_path, context.arena, .limited(MAX_FILE_SIZE));
    try atomic_file.write(context.arena, context.io, path, content);
    return .written;
}

/// Why `path` can't be written, or null if it can.
fn unwritable(context: *const Context, path: []const u8) !?Outcome {
    std.Io.Dir.cwd().access(context.io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return .missing,
        else => return err,
    };
    return if (try read_only_file.isReadOnly(context.arena, context.io, path)) .locked else null;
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

test "parseBackup takes only a copy's own backups" {
    const backup = parseBackup("core_char_90000001.dat.20261201-143005.bak").?;
    try testing.expectEqual(90000001, @backingInt(backup.owner.character));
    try testing.expectEqual(20261201143005, backup.stamp.order());
    try testing.expectEqual(null, parseBackup("core_public__.yaml.20261201-143005.bak"));
    try testing.expectEqual(null, parseBackup("core_char_90000001.dat.bak"));
    try testing.expectEqual(null, parseBackup("core_char_90000001.dat"));
}

test "a file is in use by its account's client, or by one whose account isn't known" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var accounts: CharacterAccounts = .{ .allocator = testing.allocator, .io = testing.io };
    defer accounts.deinit();
    try accounts.accounts.put(testing.allocator, @fromBackingInt(42), @fromBackingInt(77));
    try accounts.accounts.put(testing.allocator, @fromBackingInt(50), @fromBackingInt(88));
    const known: RunningClient = .{ .process_id = 9, .account = @fromBackingInt(77) };
    var context: Context = .{ .arena = arena.allocator(), .io = testing.io, .accounts = &accounts, .clients = &.{known} };
    var reporter: Reporter = .{ .context = &context };
    try testing.expect(!try reporter.isInUse(.{ .character = @fromBackingInt(50) }));
    try testing.expect(!try reporter.isInUse(.{ .account = @fromBackingInt(88) }));
    try testing.expectEqual(0, reporter.blocking_clients.count());
    try testing.expect(try reporter.isInUse(.{ .character = @fromBackingInt(42) }));
    try testing.expect(try reporter.isInUse(.{ .character = @fromBackingInt(43) }));
    try testing.expect(try reporter.isInUse(.{ .account = @fromBackingInt(77) }));
    try testing.expectEqualSlices(u32, &.{9}, reporter.report().blocking_clients);

    context.clients = &.{.{ .process_id = 10 }};
    try testing.expect(try reporter.isInUse(.{ .account = @fromBackingInt(88) }));
}
