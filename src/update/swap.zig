//! Putting a downloaded release archive in place of the running one, and clearing what an update leaves behind.
const std = @import("std");
const builtin = @import("builtin");
const os_release = @import("os_release.zig");
const log = @import("../log.zig");

const Dir = std.Io.Dir;
const slog = log.Scoped("update");

/// Appended to the running exe's name while the new one takes its place; deleted at the next start.
const OLD_EXECUTABLE_SUFFIX = ".old";
/// What the release's archive calls the app's exe.
const RELEASE_EXECUTABLE_NAME = "eve-maj-preview" ++ builtin.target.exeFileExt();
const UNPACKED_DIR = "unpacked";
const ARCHIVE_BUFFER_BYTES = 16 * 1024;

/// An empty os_release.STAGING_DIR in `parent_dir`, on the same volume so files can be moved into place rather than copied, which the caller closes.
pub fn openStaging(io: std.Io, parent_dir: Dir) !Dir {
    try parent_dir.deleteTree(io, os_release.STAGING_DIR);
    return parent_dir.createDirPathOpen(io, os_release.STAGING_DIR, .{});
}

/// Puts the release packed in `archive_name` over the running copy, whose os_release.stagingParent is `parent_dir`; fails only if its exe couldn't replace the running `executable_path`.
pub fn apply(io: std.Io, arena: std.mem.Allocator, parent_dir: Dir, staging: Dir, archive_name: []const u8, executable_path: []const u8) !void {
    var unpacked = try unpack(io, staging, archive_name);
    defer unpacked.close(io);
    if (os_release.IS_BUNDLE) return os_release.exchangeBundle(io, arena, unpacked, executable_path);
    unpacked.access(io, RELEASE_EXECUTABLE_NAME, .{}) catch |err| {
        slog.err("Failed to find '{s}' in the update: {}", .{ RELEASE_EXECUTABLE_NAME, err });
        return err;
    };
    // Listed before anything moves, since moving files out of a folder disturbs a walk through it.
    const other_paths = try otherFilePaths(io, arena, unpacked, parent_dir);
    try replaceExecutable(io, arena, parent_dir, unpacked, executable_path);
    for (other_paths) |path| moveOver(io, parent_dir, unpacked, path);
}

/// At startup, once this is the only instance: deletes what the last update left.
pub fn sweepLeftovers(io: std.Io) void {
    var executable_path_buffer: [Dir.max_path_bytes]u8 = undefined;
    const executable_path = selfExecutablePath(io, &executable_path_buffer) catch |err| {
        slog.warn("Failed to find the exe to clear an update's leftovers: {}", .{err});
        return;
    };
    // A copy outside a bundle can't have been updated.
    const parent_path = os_release.stagingParent(executable_path) orelse return;
    var parent_dir = Dir.openDirAbsolute(io, parent_path, .{}) catch |err| {
        slog.warn("Failed to open '{s}' to clear an update's leftovers: {}", .{ parent_path, err });
        return;
    };
    defer parent_dir.close(io);
    if (!os_release.IS_BUNDLE) deleteOldExecutable(io, parent_dir, executable_path);
    parent_dir.deleteTree(io, os_release.STAGING_DIR) catch |err| {
        slog.debug("Failed to delete the '{s}' folder, which an installer may still be running from: {}", .{ os_release.STAGING_DIR, err });
    };
}

/// The running exe's path, in `buffer`.
pub fn selfExecutablePath(io: std.Io, buffer: []u8) ![]const u8 {
    return buffer[0..try std.process.executablePath(io, buffer)];
}

fn deleteOldExecutable(io: std.Io, executable_dir: Dir, executable_path: []const u8) void {
    var old_name_buffer: [Dir.max_path_bytes]u8 = undefined;
    const old_name = std.mem.printSentinel(&old_name_buffer, "{s}" ++ OLD_EXECUTABLE_SUFFIX, .{Dir.path.basename(executable_path)}, 0) catch |err| {
        slog.warn("Failed to name the old exe to clear an update's leftovers: {}", .{err});
        return;
    };
    if (executable_dir.deleteFile(io, old_name)) {
        slog.info("Deleted '{s}', which the last update replaced", .{old_name});
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => slog.warn("Failed to delete '{s}', which the last update replaced: {}", .{ old_name, err }),
    }
}

/// The caller closes the result.
fn unpack(io: std.Io, staging: Dir, archive_name: []const u8) !Dir {
    const archive_file = try staging.openFile(io, archive_name, .{});
    defer archive_file.close(io);
    var buffer: [ARCHIVE_BUFFER_BYTES]u8 = undefined;
    var reader = archive_file.reader(io, &buffer);
    var unpacked = try staging.createDirPathOpen(io, UNPACKED_DIR, .{ .open_options = .{ .iterate = true } });
    errdefer unpacked.close(io);
    os_release.extract(io, unpacked, &reader) catch |err| {
        slog.err("Failed to unpack '{s}': {}", .{ archive_name, err });
        return err;
    };
    return unpacked;
}

/// Every file but the exe, relative to `unpacked`; allocated in `arena`.
fn otherFilePaths(io: std.Io, arena: std.mem.Allocator, unpacked: Dir, executable_dir: Dir) ![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    var walker = try unpacked.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or std.mem.eql(u8, entry.path, RELEASE_EXECUTABLE_NAME)) continue;
        if (os_release.LEAVES_OUT_NEW_ENTRIES and !hasTopLevelEntry(io, executable_dir, entry.path)) continue;
        try paths.append(arena, try arena.dupe(u8, entry.path));
    }
    return paths.items;
}

fn hasTopLevelEntry(io: std.Io, executable_dir: Dir, path: []const u8) bool {
    const top_level = path[0 .. std.mem.findScalar(u8, path, '/') orelse path.len];
    executable_dir.access(io, top_level, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => {
            slog.warn("Failed to check for '{s}', so the update leaves it out: {}", .{ top_level, err });
            return false;
        },
    };
    return true;
}

/// Renames the running exe aside, since Windows won't overwrite it, and puts it back if the new one can't take its name.
fn replaceExecutable(io: std.Io, arena: std.mem.Allocator, executable_dir: Dir, unpacked: Dir, executable_path: []const u8) !void {
    const executable_name = Dir.path.basename(executable_path);
    const terminated_path = try arena.dupeSentinel(u8, executable_path, 0);
    const old_path = try arena.printSentinel("{s}" ++ OLD_EXECUTABLE_SUFFIX, .{executable_path}, 0);
    executable_dir.deleteFile(io, Dir.path.basename(old_path)) catch |err| switch (err) {
        error.FileNotFound => {},
        else => {
            slog.err("Failed to delete '{s}', left by an earlier update: {}", .{ old_path, err });
            return err;
        },
    };
    os_release.moveFile(io, terminated_path, old_path) catch |err| {
        slog.err("Failed to move the running exe '{s}' aside: {}", .{ executable_path, err });
        return err;
    };
    Dir.rename(unpacked, RELEASE_EXECUTABLE_NAME, executable_dir, executable_name, io) catch |err| {
        slog.err("Failed to move the new exe into place as '{s}': {}", .{ executable_name, err });
        os_release.moveFile(io, old_path, terminated_path) catch |restore_err| {
            slog.err("Failed to put the running exe back as '{s}': {}", .{ executable_path, restore_err });
        };
        return err;
    };
}

/// A file that can't be replaced keeps its old version, which still works with the new exe.
fn moveOver(io: std.Io, executable_dir: Dir, unpacked: Dir, path: []const u8) void {
    if (Dir.path.dirname(path)) |parent| executable_dir.createDirPath(io, parent) catch |err| {
        slog.warn("Failed to create '{s}' for the update, keeping the old '{s}': {}", .{ parent, path, err });
        return;
    };
    Dir.rename(unpacked, path, executable_dir, path, io) catch |err| {
        slog.warn("Failed to update '{s}', keeping the old one: {}", .{ path, err });
    };
}
