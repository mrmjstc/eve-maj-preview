//! Locks an EVE settings profile by marking its settings files read-only, so a client can't save over them.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("../../platform/win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("settings_lock");

/// Linux's write permission for the owner, group and everyone, which a Wine client needs to save.
const WRITE_BITS = 0o222;
/// What unlocking gives back: the owner's write permission.
const OWNER_WRITE = 0o200;

/// Followed by a character ID, or by nothing for the account-wide file.
const SETTINGS_PREFIXES = [_][]const u8{ "core_user_", "core_char_" };
const SETTINGS_EXTENSION = ".dat";
const GRAPHICS_FILE_NAME = "core_public__.yaml";

pub const LockState = enum { unlocked, locked, mixed };

/// `unlocked` for a folder with no settings files.
pub fn lockState(allocator: std.mem.Allocator, io: std.Io, profile_dir: []const u8) !LockState {
    var locked_count: usize = 0;
    var unlocked_count: usize = 0;
    var dir = try std.Io.Dir.cwd().openDir(io, profile_dir, .{ .iterate = true });
    defer dir.close(io);
    var iter = dir.iterate();
    while (try iter.next(io)) |entry| {
        if (entry.kind != .file or !isSettingsFile(entry.name)) continue;
        const path = try std.Io.Dir.path.join(allocator, &[_][]const u8{ profile_dir, entry.name });
        defer allocator.free(path);
        if (try isReadOnly(allocator, io, path)) locked_count += 1 else unlocked_count += 1;
    }
    return combinedState(locked_count, unlocked_count);
}

/// Logs its own failures.
pub fn setLocked(allocator: std.mem.Allocator, io: std.Io, profile_dir: []const u8, should_lock: bool) !void {
    var dir = std.Io.Dir.cwd().openDir(io, profile_dir, .{ .iterate = true }) catch |err| {
        slog.err("Failed to open '{s}' to lock it: {}", .{ profile_dir, err });
        return err;
    };
    defer dir.close(io);
    var iter = dir.iterate();
    while (true) {
        const entry = iter.next(io) catch |err| {
            slog.err("Failed to list '{s}' to lock it: {}", .{ profile_dir, err });
            return err;
        } orelse break;
        if (entry.kind != .file or !isSettingsFile(entry.name)) continue;
        const path = try std.Io.Dir.path.join(allocator, &[_][]const u8{ profile_dir, entry.name });
        defer allocator.free(path);
        setReadOnly(allocator, io, path, should_lock) catch |err| {
            slog.err("Failed to {s} '{s}': {}", .{ if (should_lock) "lock" else "unlock", path, err });
            return err;
        };
    }
    slog.info("{s} EVE settings in '{s}'", .{ if (should_lock) "Locked" else "Unlocked", profile_dir });
}

pub fn isReadOnly(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !bool {
    if (builtin.os.tag != .windows) return try fileMode(io, path) & WRITE_BITS == 0;
    const terminated_path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(terminated_path);
    const attributes = win32.GetFileAttributesW(terminated_path.ptr);
    if (attributes == win32.INVALID_FILE_ATTRIBUTES) return error.GetFileAttributesFailed;
    return attributes & win32.FILE_ATTRIBUTE_READONLY != 0;
}

pub fn setReadOnly(allocator: std.mem.Allocator, io: std.Io, path: []const u8, is_read_only: bool) !void {
    if (builtin.os.tag != .windows) return setWritable(io, path, !is_read_only);
    const terminated_path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(terminated_path);
    const attributes = win32.GetFileAttributesW(terminated_path.ptr);
    if (attributes == win32.INVALID_FILE_ATTRIBUTES) return error.GetFileAttributesFailed;
    const cleared = attributes & ~@as(win32.DWORD, win32.FILE_ATTRIBUTE_READONLY);
    const updated = if (is_read_only) attributes | win32.FILE_ATTRIBUTE_READONLY else if (cleared == 0) win32.FILE_ATTRIBUTE_NORMAL else cleared;
    if (updated == attributes) return;
    if (win32.SetFileAttributesW(terminated_path.ptr, updated) == 0) return error.SetFileAttributesFailed;
}

fn fileMode(io: std.Io, path: []const u8) !std.posix.mode_t {
    const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
    return stat.permissions.toMode();
}

fn setWritable(io: std.Io, path: []const u8, is_writable: bool) !void {
    const mode = try fileMode(io, path);
    const updated = if (is_writable) mode | OWNER_WRITE else mode & ~@as(std.posix.mode_t, WRITE_BITS);
    if (updated == mode) return;
    try std.Io.Dir.cwd().setFilePermissions(io, path, @fromBackingInt(updated), .{});
}

/// EVE's own settings files, not other tools' numbered copies of them.
fn isSettingsFile(name: []const u8) bool {
    if (std.mem.eql(u8, name, GRAPHICS_FILE_NAME)) return true;
    if (!std.mem.endsWith(u8, name, SETTINGS_EXTENSION)) return false;
    for (SETTINGS_PREFIXES) |prefix| {
        if (!std.mem.startsWith(u8, name, prefix)) continue;
        const id = name[prefix.len .. name.len - SETTINGS_EXTENSION.len];
        if (std.mem.eql(u8, id, "_")) return true;
        if (id.len == 0) return false;
        for (id) |character| {
            if (!std.ascii.isDigit(character)) return false;
        }
        return true;
    }
    return false;
}

fn combinedState(locked_count: usize, unlocked_count: usize) LockState {
    if (locked_count == 0) return .unlocked;
    if (unlocked_count == 0) return .locked;
    return .mixed;
}

const testing = std.testing;

test "isSettingsFile takes EVE's settings files" {
    try testing.expect(isSettingsFile("core_public__.yaml"));
    try testing.expect(isSettingsFile("core_char_1223173650.dat"));
    try testing.expect(isSettingsFile("core_user_7812345.dat"));
    try testing.expect(isSettingsFile("core_char__.dat"));
    try testing.expect(isSettingsFile("core_user__.dat"));
}

test "isSettingsFile skips other tools' copies and stray files" {
    try testing.expect(!isSettingsFile("core_char_1223173650_rift_backup_1.dat"));
    try testing.expect(!isSettingsFile("core_char_('char', None, 'dat').dat"));
    try testing.expect(!isSettingsFile("core_public__.yaml.20261201-143005.bak"));
    try testing.expect(!isSettingsFile("prefs.ini"));
    try testing.expect(!isSettingsFile("core_char_.dat"));
}

test "combinedState is mixed only when some files are locked and some aren't" {
    try testing.expectEqual(LockState.unlocked, combinedState(0, 4));
    try testing.expectEqual(LockState.unlocked, combinedState(0, 0));
    try testing.expectEqual(LockState.locked, combinedState(4, 0));
    try testing.expectEqual(LockState.mixed, combinedState(3, 1));
}
