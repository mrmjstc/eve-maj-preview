//! Backups of a settings file kept beside it, each named after the file and when it was taken.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const log = @import("../log.zig");

const slog = log.Scoped("dated_backup");

const EXTENSION = ".bak";
/// Before EXTENSION in an automatic backup's name.
const AUTOMATIC_MARK = ".auto";
/// Date and time, as in 20261201-143005, between the file's name and EXTENSION.
const STAMP_LENGTH = 15;

/// Who asked for the change a backup undoes.
pub const Kind = enum {
    user,
    /// The app by itself, so it also deletes the old ones.
    automatic,

    fn extension(self: Kind) []const u8 {
        return switch (self) {
            .user => EXTENSION,
            .automatic => AUTOMATIC_MARK ++ EXTENSION,
        };
    }
};

/// Local time, as a backup's file name carries it.
pub const Stamp = struct {
    year: u16,
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,

    pub fn now() !Stamp {
        const local = clock.localNow() orelse return error.LocalTimeFailed;
        return .{ .year = local.year, .month = local.month, .day = local.day, .hour = local.hour, .minute = local.minute, .second = local.second };
    }

    /// A later stamp's is greater.
    pub fn order(self: Stamp) u64 {
        return ((((@as(u64, self.year) * 100 + self.month) * 100 + self.day) * 100 + self.hour) * 100 + self.minute) * 100 + self.second;
    }

    /// The stamp `order` was made from.
    pub fn fromOrder(number: u64) Stamp {
        return .{
            .year = @truncate(number / 10_000_000_000),
            .month = @truncate(number / 100_000_000 % 100),
            .day = @truncate(number / 1_000_000 % 100),
            .hour = @truncate(number / 10_000 % 100),
            .minute = @truncate(number / 100 % 100),
            .second = @truncate(number % 100),
        };
    }

    /// As the backup dropdowns show it; caller owns the result.
    pub fn text(self: Stamp, allocator: std.mem.Allocator) ![]u8 {
        return allocator.print("{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}", .{ self.year, self.month, self.day, self.hour, self.minute, self.second });
    }
};

pub const Name = struct {
    /// Of the file backed up; borrows from the parsed name.
    file_name: []const u8,
    /// Null for an undated `.bak`.
    taken_at: ?Stamp,
    kind: Kind = .user,
};

/// False if `path` already has a backup from this second, which is kept; logs its own failures.
pub fn make(allocator: std.mem.Allocator, io: std.Io, path: []const u8, stamp: Stamp, kind: Kind) !bool {
    const backup_path = allocator.print("{s}.{d:0>4}{d:0>2}{d:0>2}-{d:0>2}{d:0>2}{d:0>2}{s}", .{ path, stamp.year, stamp.month, stamp.day, stamp.hour, stamp.minute, stamp.second, kind.extension() }) catch |err| {
        slog.err("Failed to build the backup path for '{s}': {}", .{ path, err });
        return err;
    };
    defer allocator.free(backup_path);

    const cwd = std.Io.Dir.cwd();
    if (cwd.access(io, backup_path, .{})) |_| return false else |err| switch (err) {
        error.FileNotFound => {},
        else => {
            slog.err("Failed to check for backup '{s}': {}", .{ backup_path, err });
            return err;
        },
    }
    // Not read-only like a locked source, so the backup can be deleted.
    cwd.copyFile(path, cwd, backup_path, io, .{ .permissions = .default_file }) catch |err| {
        slog.err("Failed to back up '{s}' to '{s}': {}", .{ path, backup_path, err });
        return err;
    };
    return true;
}

/// Null unless `entry_name` is a backup's; a malformed stamp is taken for part of the file's name.
pub fn parseName(entry_name: []const u8) ?Name {
    const unextended = std.mem.cutSuffix(u8, entry_name, EXTENSION) orelse return null;
    const automatic_stem = std.mem.cutSuffix(u8, unextended, AUTOMATIC_MARK);
    const stem = automatic_stem orelse unextended;
    const undated: Name = .{ .file_name = unextended, .taken_at = null };
    if (stem.len <= STAMP_LENGTH + 1) return undated;
    const stamp_index = stem.len - STAMP_LENGTH;
    if (stem[stamp_index - 1] != '.') return undated;
    const stamp = parseStamp(stem[stamp_index..][0..STAMP_LENGTH]) orelse return undated;
    return .{ .file_name = stem[0 .. stamp_index - 1], .taken_at = stamp, .kind = if (automatic_stem == null) .user else .automatic };
}

fn parseStamp(stamp_text: *const [STAMP_LENGTH]u8) ?Stamp {
    if (stamp_text[8] != '-') return null;
    return .{
        .year = std.fmt.parseInt(u16, stamp_text[0..4], 10) catch return null,
        .month = std.fmt.parseInt(u8, stamp_text[4..6], 10) catch return null,
        .day = std.fmt.parseInt(u8, stamp_text[6..8], 10) catch return null,
        .hour = std.fmt.parseInt(u8, stamp_text[9..11], 10) catch return null,
        .minute = std.fmt.parseInt(u8, stamp_text[11..13], 10) catch return null,
        .second = std.fmt.parseInt(u8, stamp_text[13..15], 10) catch return null,
    };
}

const testing = std.testing;

test "parseName reads a dated backup and accepts an undated one" {
    const dated = parseName("core_public__.yaml.20261201-143005.bak").?;
    try testing.expectEqualStrings("core_public__.yaml", dated.file_name);
    try testing.expectEqual(2026, dated.taken_at.?.year);
    try testing.expectEqual(14, dated.taken_at.?.hour);
    try testing.expectEqual(5, dated.taken_at.?.second);
    const undated = parseName("core_public__.yaml.bak").?;
    try testing.expectEqualStrings("core_public__.yaml", undated.file_name);
    try testing.expectEqual(null, undated.taken_at);
}

test "parseName tells an automatic backup from the user's own" {
    const automatic = parseName("core_char_90000001.dat.20261201-143005.auto.bak").?;
    try testing.expectEqualStrings("core_char_90000001.dat", automatic.file_name);
    try testing.expectEqual(20261201143005, automatic.taken_at.?.order());
    try testing.expectEqual(.automatic, automatic.kind);
    try testing.expectEqual(.user, parseName("core_char_90000001.dat.20261201-143005.bak").?.kind);
    const undated = parseName("core_char_90000001.dat.auto.bak").?;
    try testing.expectEqualStrings("core_char_90000001.dat.auto", undated.file_name);
    try testing.expectEqual(null, undated.taken_at);
}

test "parseName takes a malformed stamp for the file's name, and no other files" {
    try testing.expectEqual(null, parseName("core_public__.yaml"));
    try testing.expectEqualStrings("core_public__.yaml.2026120x-143005", parseName("core_public__.yaml.2026120x-143005.bak").?.file_name);
    try testing.expectEqualStrings("core_public__.yaml.a1b2.tmp", parseName("core_public__.yaml.a1b2.tmp.bak").?.file_name);
}

test "a later stamp orders after an earlier one, and reads as a date and time" {
    const earlier: Stamp = .{ .year = 2026, .month = 11, .day = 30, .hour = 23, .minute = 59, .second = 59 };
    const later: Stamp = .{ .year = 2026, .month = 12, .day = 1, .hour = 0, .minute = 0, .second = 0 };
    try testing.expect(later.order() > earlier.order());
    try testing.expectEqual(earlier, Stamp.fromOrder(earlier.order()));
    const text = try later.text(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("2026-12-01 00:00:00", text);
}
