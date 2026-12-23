//! Writes one part of a character's settings into another's file, backing up the file first, and lists, restores and deletes those backups.
const std = @import("std");
const read_only_file = @import("../platform/read_only_file.zig");
const atomic_file = @import("../platform/atomic_file.zig");
const dated_backup = @import("dated_backup.zig");
const layout = @import("layout.zig");
const marshal = @import("marshal.zig");
const settings_file = @import("settings_file.zig");
const log = @import("../log.zig");

const Owner = settings_file.Owner;
const Stamp = dated_backup.Stamp;
const slog = log.Scoped("layout_copy");

/// Automatic copies kept in each EVE settings profile.
const MAX_AUTOMATIC_COUNT = 20;

/// The backups of everything one copy changed in an EVE settings profile.
pub const BackupSet = struct {
    taken_at: Stamp,
    kind: dated_backup.Kind,

    pub fn eql(self: BackupSet, other: BackupSet) bool {
        return self.kind == other.kind and self.taken_at.order() == other.taken_at.order();
    }

    fn isNewer(_: void, self: BackupSet, other: BackupSet) bool {
        return self.taken_at.order() > other.taken_at.order();
    }
};

/// One file's backup.
pub const Backup = struct {
    /// Borrows from the parsed name.
    file_name: []const u8,
    owner: Owner,
    set: BackupSet,
};

pub const Outcome = enum {
    written,
    /// It already held the same.
    unchanged,
    /// Read-only, as Lock EVE Settings makes it.
    locked,
    missing,
};

/// Replaces `part` of the file at `path` with `source`'s, keeping the file as it was in `backup_set`; `allocator` is for scratch.
pub fn copyInto(allocator: std.mem.Allocator, io: std.Io, part: layout.Part, source: marshal.Dict, path: []const u8, backup_set: BackupSet) !Outcome {
    if (try unwritable(allocator, io, path)) |outcome| return outcome;
    var scratch_state: std.heap.ArenaAllocator = .init(allocator);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    const before = try settings_file.read(scratch, io, path);
    const after = try layout.copy(scratch, part, source, before);
    const content = try marshal.encode(scratch, .{ .dict = after });
    // Encoded alike, since EVE's own files hold a table this app leaves out.
    if (std.mem.eql(u8, content, try marshal.encode(scratch, .{ .dict = before }))) return .unchanged;
    _ = try dated_backup.make(scratch, io, path, backup_set.taken_at, backup_set.kind);
    try atomic_file.write(scratch, io, path, content);
    return .written;
}

/// Every copy backed up in the profile, in `arena`, newest first.
pub fn listBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8) ![]const BackupSet {
    return setsOf(arena, try readBackups(arena, io, profile_dir));
}

/// The backups `set` holds, in `arena`; logs its own failure.
pub fn backupsIn(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, set: BackupSet) ![]const Backup {
    const all = readBackups(arena, io, profile_dir) catch |err| {
        slog.err("Failed to list the backups in '{s}': {}", .{ profile_dir, err });
        return err;
    };
    var backups: std.ArrayList(Backup) = .empty;
    for (all) |backup| {
        if (backup.set.eql(set)) try backups.append(arena, backup);
    }
    return backups.items;
}

/// Puts `backup` back over the file at `path`, or where it was if it's gone since; `arena` is for scratch.
pub fn restoreFile(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, backup: *const Backup, path: []const u8) !Outcome {
    if (try unwritable(arena, io, path)) |outcome| {
        if (outcome != .missing) return outcome;
    }
    const backup_path = try std.Io.Dir.path.join(arena, &.{ profile_dir, backup.file_name });
    const content = try std.Io.Dir.cwd().readFileAlloc(io, backup_path, arena, .limited(settings_file.MAX_SIZE));
    try atomic_file.write(arena, io, path, content);
    return .written;
}

/// Logs its own failures.
pub fn deleteBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, set: BackupSet) !void {
    for (try backupsIn(arena, io, profile_dir, set)) |backup| try deleteBackup(arena, io, profile_dir, &backup);
}

/// Deletes all but the newest MAX_AUTOMATIC_COUNT automatic copies' backups; logs its own failures.
pub fn pruneBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8) void {
    const backups = readBackups(arena, io, profile_dir) catch |err| {
        slog.err("Failed to list the backups in '{s}': {}", .{ profile_dir, err });
        return;
    };
    const surplus = surplusBackups(arena, backups) catch |err| {
        slog.err("Failed to pick the old backups in '{s}': {}", .{ profile_dir, err });
        return;
    };
    // The rest go with the next copy.
    for (surplus) |*backup| deleteBackup(arena, io, profile_dir, backup) catch return;
    if (surplus.len > 0) slog.info("Deleted {d} old automatic backup(s) in '{s}'", .{ surplus.len, profile_dir });
}

/// Logs its own failure.
fn deleteBackup(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8, backup: *const Backup) !void {
    const path = try std.Io.Dir.path.join(arena, &.{ profile_dir, backup.file_name });
    std.Io.Dir.cwd().deleteFile(io, path) catch |err| {
        slog.err("Failed to delete backup '{s}': {}", .{ path, err });
        return err;
    };
}

/// Those of the automatic copies past the newest MAX_AUTOMATIC_COUNT, in `arena`.
fn surplusBackups(arena: std.mem.Allocator, backups: []const Backup) ![]const Backup {
    var surplus: std.ArrayList(Backup) = .empty;
    var kept_count: usize = 0;
    for (try setsOf(arena, backups)) |set| {
        if (set.kind != .automatic) continue;
        if (kept_count < MAX_AUTOMATIC_COUNT) {
            kept_count += 1;
            continue;
        }
        for (backups) |backup| {
            if (backup.set.eql(set)) try surplus.append(arena, backup);
        }
    }
    return surplus.items;
}

/// Each set once, in `arena`, newest first.
fn setsOf(arena: std.mem.Allocator, backups: []const Backup) ![]const BackupSet {
    var sets: std.array_hash_map.Auto(BackupSet, void) = .empty;
    for (backups) |backup| try sets.put(arena, backup.set, {});
    const newest_first = sets.keys();
    std.mem.sort(BackupSet, newest_first, {}, BackupSet.isNewer);
    return newest_first;
}

/// In `arena`.
fn readBackups(arena: std.mem.Allocator, io: std.Io, profile_dir: []const u8) ![]const Backup {
    var backups: std.ArrayList(Backup) = .empty;
    var dir = try std.Io.Dir.cwd().openDir(io, profile_dir, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        var backup = parseBackup(entry.name) orelse continue;
        backup.file_name = try arena.dupe(u8, backup.file_name);
        try backups.append(arena, backup);
    }
    return backups.items;
}

/// Null for any other file, among them Ultra Potato Mode's backups.
fn parseBackup(file_name: []const u8) ?Backup {
    const name = dated_backup.parseName(file_name) orelse return null;
    return .{
        .file_name = file_name,
        .owner = Owner.parse(name.file_name) orelse return null,
        .set = .{ .taken_at = name.taken_at orelse return null, .kind = name.kind },
    };
}

/// Why `path` can't be written, or null if it can.
fn unwritable(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !?Outcome {
    std.Io.Dir.cwd().access(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return .missing,
        else => return err,
    };
    return if (try read_only_file.isReadOnly(allocator, io, path)) .locked else null;
}

const testing = std.testing;

test "parseBackup takes only a copy's own backups" {
    const backup = parseBackup("core_char_90000001.dat.20261201-143005.bak").?;
    try testing.expectEqual(90000001, @backingInt(backup.owner.character));
    try testing.expectEqual(20261201143005, backup.set.taken_at.order());
    try testing.expectEqual(.user, backup.set.kind);
    try testing.expectEqual(.automatic, parseBackup("core_user_7812345.dat.20261201-143005.auto.bak").?.set.kind);
    try testing.expectEqual(null, parseBackup("core_public__.yaml.20261201-143005.bak"));
    try testing.expectEqual(null, parseBackup("core_char_90000001.dat.bak"));
    try testing.expectEqual(null, parseBackup("core_char_90000001.dat"));
}

test "only automatic copies past the newest twenty are surplus" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var backups: std.ArrayList(Backup) = .empty;
    for (0..MAX_AUTOMATIC_COUNT + 2) |minute| {
        for ([_][]const u8{ "", ".auto" }) |mark| {
            for ([_][]const u8{ "core_char_1.dat", "core_char_2.dat" }) |file_name| {
                try backups.append(arena, parseBackup(try arena.print("{s}.20261201-14{d:0>2}00{s}.bak", .{ file_name, minute, mark })).?);
            }
        }
    }
    const surplus = try surplusBackups(arena, backups.items);
    try testing.expectEqual(4, surplus.len);
    for (surplus) |backup| {
        try testing.expectEqual(.automatic, backup.set.kind);
        try testing.expect(backup.set.taken_at.minute < 2);
    }
    try testing.expectEqual(2 * (MAX_AUTOMATIC_COUNT + 2), (try setsOf(arena, backups.items)).len);
}
