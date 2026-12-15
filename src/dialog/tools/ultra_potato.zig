//! Ultra Potato Mode: forces EVE's graphics settings files to their lowest quality, and keeps dated backups of them to restore.
const std = @import("std");
const clock = @import("../../platform/clock.zig");
const read_only_file = @import("../../platform/read_only_file.zig");
const atomic_file = @import("../../platform/atomic_file.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("ultra_potato");

/// The client's lowest-quality sentinel value.
const LOWEST_QUALITY = "-300";
const MAX_SETTINGS_FILE_SIZE = 4 * 1024 * 1024;
const SETTINGS_FILE_NAME = "core_public__.yaml";
const SETTINGS_DIR_PREFIX = "settings_";
const BACKUP_EXTENSION = ".bak";
/// Date and time, as in 20261201-143005, between the settings file's name and BACKUP_EXTENSION.
const STAMP_LENGTH = 15;

/// Keys in EVE's core_public__.yaml `device:` section that Ultra Potato Mode forces to LOWEST_QUALITY.
const TARGET_KEYS = [_][]const u8{
    "aoQuality",
    "charClothSimulation",
    "charTextureQuality",
    "postProcessingQuality",
    "reflectionQuality",
    "shaderQuality",
    "shadowQuality",
    "textureQuality",
    "volumetricQuality",
};

pub const Profile = struct {
    /// From scanProfiles' allocator; the caller frees it.
    path: []const u8,
    /// From scanProfiles' allocator; the caller frees it.
    label: []const u8,
};

pub const ApplyResult = struct {
    /// From applyToFiles' allocator; the caller frees it.
    path: []const u8,
    succeeded: bool,
    changed: bool,
    /// A string literal, never freed.
    error_message: ?[:0]const u8,
};

/// Local time, as a backup's file name carries it.
pub const Stamp = struct {
    year: u16,
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,
};

pub const Backup = struct {
    /// From listBackups' allocator; the caller frees it.
    path: []const u8,
    /// Null for the undated `.bak` older versions kept from before their first apply.
    taken_at: ?Stamp,
};

const BackupName = union(enum) {
    undated,
    dated: Stamp,
};

const PatchOutcome = struct {
    text: []u8,
    changed: bool,
};

const PatchedLine = struct {
    text: []const u8,
    changed: bool,
};

/// One core_public__.yaml per install and settings profile; multiboxers keep several.
pub fn scanProfiles(allocator: std.mem.Allocator, io: std.Io, environ_map: *const std.process.Environ.Map) ![]Profile {
    var profiles: std.ArrayList(Profile) = .empty;
    errdefer {
        for (profiles.items) |profile| {
            allocator.free(profile.path);
            allocator.free(profile.label);
        }
        profiles.deinit(allocator);
    }
    var scratch: std.heap.ArenaAllocator = .init(allocator);
    defer scratch.deinit();
    var names: std.ArrayList([]const u8) = .empty;
    var servers: std.ArrayList([]const u8) = .empty;

    const local_app_data = environ_map.get("LOCALAPPDATA") orelse {
        slog.warn("Failed to read LOCALAPPDATA", .{});
        return try profiles.toOwnedSlice(allocator);
    };

    const eve_root = try std.Io.Dir.path.join(allocator, &[_][]const u8{ local_app_data, "CCP", "EVE" });
    defer allocator.free(eve_root);

    var eve_dir = std.Io.Dir.cwd().openDir(io, eve_root, .{ .iterate = true }) catch |err| {
        slog.info("No EVE settings directory found at '{s}': {}", .{ eve_root, err });
        return try profiles.toOwnedSlice(allocator);
    };
    defer eve_dir.close(io);

    var install_iter = eve_dir.iterate();
    while (true) {
        const install_entry = install_iter.next(io) catch |err| {
            slog.warn("Failed to enumerate EVE install directory: {}", .{err});
            break;
        } orelse break;
        if (install_entry.kind != .directory) continue;

        const install_path = try std.Io.Dir.path.join(allocator, &[_][]const u8{ eve_root, install_entry.name });
        defer allocator.free(install_path);

        var install_dir = std.Io.Dir.cwd().openDir(io, install_path, .{ .iterate = true }) catch |err| {
            slog.warn("Failed to open EVE install directory '{s}': {}", .{ install_path, err });
            continue;
        };
        defer install_dir.close(io);

        var settings_iter = install_dir.iterate();
        while (true) {
            const settings_entry = settings_iter.next(io) catch |err| {
                slog.warn("Failed to enumerate EVE settings directory: {}", .{err});
                break;
            } orelse break;
            if (settings_entry.kind != .directory) continue;
            if (!std.mem.startsWith(u8, settings_entry.name, "settings")) continue;

            const yaml_path = try std.Io.Dir.path.join(allocator, &[_][]const u8{ install_path, settings_entry.name, SETTINGS_FILE_NAME });
            errdefer allocator.free(yaml_path);

            // Not every settings folder has one.
            const probe = std.Io.Dir.cwd().openFile(io, yaml_path, .{}) catch |err| {
                if (err != error.FileNotFound) slog.warn("Failed to open '{s}': {}", .{ yaml_path, err });
                allocator.free(yaml_path);
                continue;
            };
            probe.close(io);

            try names.append(scratch.allocator(), try scratch.allocator().dupe(u8, profileName(settings_entry.name)));
            try servers.append(scratch.allocator(), try scratch.allocator().dupe(u8, serverName(install_entry.name)));
            try profiles.append(allocator, .{ .path = yaml_path, .label = "" });
        }
    }

    const labels = try profileLabels(allocator, names.items, servers.items);
    defer allocator.free(labels);
    for (profiles.items, labels) |*profile, label| profile.label = label;
    return try profiles.toOwnedSlice(allocator);
}

/// Caller frees the slice and each path.
pub fn applyToFiles(allocator: std.mem.Allocator, io: std.Io, paths: []const []const u8) ![]ApplyResult {
    const results = try allocator.alloc(ApplyResult, paths.len);
    errdefer allocator.free(results);
    var done_count: usize = 0;
    errdefer for (results[0..done_count]) |result| allocator.free(result.path);

    for (paths, results) |path, *result| {
        result.* = try applyToOneFile(allocator, io, path);
        done_count += 1;
    }

    return results;
}

/// False, making none, when `path` matches its newest backup or one was taken this second; logs its own failures.
pub fn backUp(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !bool {
    if (matchesNewestBackup(allocator, io, path) catch |err| {
        slog.err("Failed to compare '{s}' with its newest backup: {}", .{ path, err });
        return err;
    }) return false;
    const now = clock.localNow() orelse {
        slog.err("Failed to read the local time to date the backup of '{s}'", .{path});
        return error.LocalTimeFailed;
    };
    const stamp: Stamp = .{ .year = now.year, .month = now.month, .day = now.day, .hour = now.hour, .minute = now.minute, .second = now.second };
    const backup_path = allocator.print("{s}.{d:0>4}{d:0>2}{d:0>2}-{d:0>2}{d:0>2}{d:0>2}" ++ BACKUP_EXTENSION, .{ path, stamp.year, stamp.month, stamp.day, stamp.hour, stamp.minute, stamp.second }) catch |err| {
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

/// Keeps a locked file locked; logs its own failures.
pub fn restore(allocator: std.mem.Allocator, io: std.Io, backup_path: []const u8, path: []const u8) !void {
    const was_locked = try unlockForWrite(allocator, io, path);
    defer if (was_locked) relock(allocator, io, path);
    const cwd = std.Io.Dir.cwd();
    cwd.copyFile(backup_path, cwd, path, io, .{ .permissions = .default_file }) catch |err| {
        slog.err("Failed to restore '{s}' from '{s}': {}", .{ path, backup_path, err });
        return err;
    };
}

/// Logs its own failures.
pub fn deleteBackup(allocator: std.mem.Allocator, io: std.Io, backup_path: []const u8) !void {
    _ = try unlockForWrite(allocator, io, backup_path);
    std.Io.Dir.cwd().deleteFile(io, backup_path) catch |err| {
        slog.err("Failed to delete backup '{s}': {}", .{ backup_path, err });
        return err;
    };
}

/// `path`'s backups, newest first. Caller frees the slice and each path.
pub fn listBackups(allocator: std.mem.Allocator, io: std.Io, path: []const u8) ![]Backup {
    var backups: std.ArrayList(Backup) = .empty;
    errdefer {
        for (backups.items) |backup| allocator.free(backup.path);
        backups.deinit(allocator);
    }
    const dir_path = std.Io.Dir.path.dirname(path) orelse return error.InvalidPath;
    const file_name = std.Io.Dir.path.basename(path);

    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);

    var iter = dir.iterate();
    while (try iter.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const name = parseBackupName(file_name, entry.name) orelse continue;
        const backup_path = try std.Io.Dir.path.join(allocator, &[_][]const u8{ dir_path, entry.name });
        errdefer allocator.free(backup_path);
        const taken_at: ?Stamp = switch (name) {
            .undated => null,
            .dated => |stamp| stamp,
        };
        try backups.append(allocator, .{ .path = backup_path, .taken_at = taken_at });
    }

    std.mem.sort(Backup, backups.items, {}, isNewer);
    return try backups.toOwnedSlice(allocator);
}

fn matchesNewestBackup(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !bool {
    const backups = try listBackups(allocator, io, path);
    defer {
        for (backups) |backup| allocator.free(backup.path);
        allocator.free(backups);
    }
    if (backups.len == 0) return false;
    const cwd = std.Io.Dir.cwd();
    const current = try cwd.readFileAlloc(io, path, allocator, .limited(MAX_SETTINGS_FILE_SIZE));
    defer allocator.free(current);
    const newest = try cwd.readFileAlloc(io, backups[0].path, allocator, .limited(MAX_SETTINGS_FILE_SIZE));
    defer allocator.free(newest);
    return std.mem.eql(u8, current, newest);
}

/// Clears `path`'s read-only flag, returning whether it was set; logs its own failures.
fn unlockForWrite(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !bool {
    const is_locked = read_only_file.isReadOnly(allocator, io, path) catch |err| {
        slog.err("Failed to check whether '{s}' is locked: {}", .{ path, err });
        return err;
    };
    if (!is_locked) return false;
    read_only_file.setReadOnly(allocator, io, path, false) catch |err| {
        slog.err("Failed to unlock '{s}' to write it: {}", .{ path, err });
        return err;
    };
    return true;
}

fn relock(allocator: std.mem.Allocator, io: std.Io, path: []const u8) void {
    read_only_file.setReadOnly(allocator, io, path, true) catch |err| {
        slog.err("Failed to lock '{s}' again: {}", .{ path, err });
    };
}

fn applyToOneFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !ApplyResult {
    const path_copy = try allocator.dupe(u8, path);

    const original = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(MAX_SETTINGS_FILE_SIZE)) catch |err| {
        slog.warn("Failed to read '{s}': {}", .{ path, err });
        return .{ .path = path_copy, .succeeded = false, .changed = false, .error_message = @errorName(err) };
    };
    defer allocator.free(original);

    const outcome = patchYamlText(allocator, original) catch |err| {
        slog.warn("Failed to patch '{s}': {}", .{ path, err });
        return .{ .path = path_copy, .succeeded = false, .changed = false, .error_message = @errorName(err) };
    };
    defer allocator.free(outcome.text);

    if (!outcome.changed) {
        return .{ .path = path_copy, .succeeded = true, .changed = false, .error_message = null };
    }

    _ = backUp(allocator, io, path) catch {
        return .{ .path = path_copy, .succeeded = false, .changed = false, .error_message = "Failed to write backup" };
    };

    const was_locked = unlockForWrite(allocator, io, path) catch |err| {
        return .{ .path = path_copy, .succeeded = false, .changed = false, .error_message = @errorName(err) };
    };
    defer if (was_locked) relock(allocator, io, path);
    atomic_file.write(allocator, io, path, outcome.text) catch |err| {
        return .{ .path = path_copy, .succeeded = false, .changed = false, .error_message = @errorName(err) };
    };

    return .{ .path = path_copy, .succeeded = true, .changed = true, .error_message = null };
}

/// Drops SETTINGS_DIR_PREFIX, unless that's all there is.
fn profileName(settings_dir: []const u8) []const u8 {
    if (std.mem.startsWith(u8, settings_dir, SETTINGS_DIR_PREFIX) and settings_dir.len > SETTINGS_DIR_PREFIX.len) return settings_dir[SETTINGS_DIR_PREFIX.len..];
    return settings_dir;
}

/// `c_ccp_eve_online_tq_tranquility` reads `tranquility`.
fn serverName(install_dir: []const u8) []const u8 {
    const index = std.mem.findScalarLast(u8, install_dir, '_') orelse return install_dir;
    return install_dir[index + 1 ..];
}

/// Each profile's name, with its server added only where another install has a profile of the same name. Caller frees the slice and each label.
fn profileLabels(allocator: std.mem.Allocator, names: []const []const u8, servers: []const []const u8) ![][]const u8 {
    const labels = try allocator.alloc([]const u8, names.len);
    errdefer allocator.free(labels);
    var done_count: usize = 0;
    errdefer for (labels[0..done_count]) |label| allocator.free(label);

    for (names, servers, labels, 0..) |name, server, *label, index| {
        const is_shared = for (names, 0..) |other, other_index| {
            if (other_index != index and std.mem.eql(u8, other, name)) break true;
        } else false;
        label.* = if (is_shared) try allocator.print("{s} ({s})", .{ name, server }) else try allocator.dupe(u8, name);
        done_count += 1;
    }
    return labels;
}

/// Null unless `entry_name` is a backup of `file_name`.
fn parseBackupName(file_name: []const u8, entry_name: []const u8) ?BackupName {
    if (!std.mem.startsWith(u8, entry_name, file_name) or !std.mem.endsWith(u8, entry_name, BACKUP_EXTENSION)) return null;
    const middle = entry_name[file_name.len .. entry_name.len - BACKUP_EXTENSION.len];
    if (middle.len == 0) return .undated;
    if (middle.len != STAMP_LENGTH + 1 or middle[0] != '.' or middle[9] != '-') return null;
    const stamp_text = middle[1..];
    return .{ .dated = .{
        .year = std.fmt.parseInt(u16, stamp_text[0..4], 10) catch return null,
        .month = std.fmt.parseInt(u8, stamp_text[4..6], 10) catch return null,
        .day = std.fmt.parseInt(u8, stamp_text[6..8], 10) catch return null,
        .hour = std.fmt.parseInt(u8, stamp_text[9..11], 10) catch return null,
        .minute = std.fmt.parseInt(u8, stamp_text[11..13], 10) catch return null,
        .second = std.fmt.parseInt(u8, stamp_text[13..15], 10) catch return null,
    } };
}

/// Undated backups sort last, as they're the oldest.
fn isNewer(_: void, first: Backup, second: Backup) bool {
    const first_stamp = first.taken_at orelse return false;
    const second_stamp = second.taken_at orelse return true;
    return stampOrder(first_stamp) > stampOrder(second_stamp);
}

fn stampOrder(stamp: Stamp) u64 {
    return ((((@as(u64, stamp.year) * 100 + stamp.month) * 100 + stamp.day) * 100 + stamp.hour) * 100 + stamp.minute) * 100 + stamp.second;
}

/// Line-oriented text patch rather than a full YAML parse/re-serialize, so untouched keys, comments, and formatting survive byte-for-byte.
fn patchYamlText(allocator: std.mem.Allocator, original: []const u8) !PatchOutcome {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var any_changed = false;
    var it = std.mem.splitScalar(u8, original, '\n');
    var is_first = true;
    while (it.next()) |line| {
        if (!is_first) try out.append(allocator, '\n');
        is_first = false;

        const patched = try patchLine(allocator, line);
        defer allocator.free(patched.text);
        if (patched.changed) any_changed = true;
        try out.appendSlice(allocator, patched.text);
    }

    return .{ .text = try out.toOwnedSlice(allocator), .changed = any_changed };
}

/// Matches lines shaped like `  keyName: [connectionId, value]` for a key in TARGET_KEYS and rewrites `value` to LOWEST_QUALITY if it isn't already.
fn patchLine(allocator: std.mem.Allocator, line: []const u8) !PatchedLine {
    var body = line;
    var line_ending: []const u8 = "";
    if (body.len > 0 and body[body.len - 1] == '\r') {
        line_ending = "\r";
        body = body[0 .. body.len - 1];
    }

    var indent_length: usize = 0;
    while (indent_length < body.len and body[indent_length] == ' ') indent_length += 1;
    const rest = body[indent_length..];

    for (TARGET_KEYS) |key| {
        if (!std.mem.startsWith(u8, rest, key)) continue;
        const after_key = rest[key.len..];
        if (!std.mem.startsWith(u8, after_key, ": [")) continue;

        const after_bracket = after_key[": [".len..];
        const close_index = std.mem.findScalar(u8, after_bracket, ']') orelse continue;
        const content = after_bracket[0..close_index];
        const comma_index = std.mem.findScalar(u8, content, ',') orelse continue;
        const id_text = std.mem.trim(u8, content[0..comma_index], " ");
        const value_text = std.mem.trim(u8, content[comma_index + 1 ..], " ");

        if (std.mem.eql(u8, value_text, LOWEST_QUALITY)) break;

        const new_line = try allocator.print("{s}{s}: [{s}, " ++ LOWEST_QUALITY ++ "]{s}", .{ body[0..indent_length], key, id_text, line_ending });
        return .{ .text = new_line, .changed = true };
    }

    return .{ .text = try allocator.dupe(u8, line), .changed = false };
}

const testing = std.testing;

test "patchLine rewrites a target key's value and keeps its indent and CRLF" {
    const patched = try patchLine(testing.allocator, "  shadowQuality: [0, 2]\r");
    defer testing.allocator.free(patched.text);
    try testing.expect(patched.changed);
    try testing.expectEqualStrings("  shadowQuality: [0, -300]\r", patched.text);
}

test "patchLine leaves other keys and already-lowest values unchanged" {
    const other = try patchLine(testing.allocator, "  windowMode: [0, 2]");
    defer testing.allocator.free(other.text);
    try testing.expect(!other.changed);
    try testing.expectEqualStrings("  windowMode: [0, 2]", other.text);

    const lowest = try patchLine(testing.allocator, "  aoQuality: [1, -300]");
    defer testing.allocator.free(lowest.text);
    try testing.expect(!lowest.changed);
}

test "patchYamlText keeps untouched lines byte for byte" {
    const outcome = try patchYamlText(testing.allocator, "device:\n  textureQuality: [0, 1]\n  # comment\n");
    defer testing.allocator.free(outcome.text);
    try testing.expect(outcome.changed);
    try testing.expectEqualStrings("device:\n  textureQuality: [0, -300]\n  # comment\n", outcome.text);
}

test "profileName drops the settings_ prefix but keeps a bare settings folder" {
    try testing.expectEqualStrings("Default - Copy", profileName("settings_Default - Copy"));
    try testing.expectEqualStrings("settings", profileName("settings"));
}

test "profileLabels adds the server only to names two installs share" {
    const labels = try profileLabels(testing.allocator, &.{ "Default", "Nokek", "Default" }, &.{ "tranquility", "tranquility", "singularity" });
    defer {
        for (labels) |label| testing.allocator.free(label);
        testing.allocator.free(labels);
    }
    try testing.expectEqualStrings("Default (tranquility)", labels[0]);
    try testing.expectEqualStrings("Nokek", labels[1]);
    try testing.expectEqualStrings("Default (singularity)", labels[2]);
}

test "serverName keeps the text after the install folder's last underscore" {
    try testing.expectEqualStrings("tranquility", serverName("c_ccp_eve_online_tq_tranquility"));
}

test "parseBackupName reads a dated backup and accepts the undated one" {
    const dated = parseBackupName(SETTINGS_FILE_NAME, "core_public__.yaml.20261201-143005.bak").?.dated;
    try testing.expectEqual(2026, dated.year);
    try testing.expectEqual(14, dated.hour);
    try testing.expectEqual(5, dated.second);
    try testing.expect(parseBackupName(SETTINGS_FILE_NAME, "core_public__.yaml.bak").? == .undated);
}

test "parseBackupName ignores other files and malformed stamps" {
    try testing.expect(parseBackupName(SETTINGS_FILE_NAME, "core_public__.yaml") == null);
    try testing.expect(parseBackupName(SETTINGS_FILE_NAME, "core_user__.yaml.bak") == null);
    try testing.expect(parseBackupName(SETTINGS_FILE_NAME, "core_public__.yaml.2026120x-143005.bak") == null);
    try testing.expect(parseBackupName(SETTINGS_FILE_NAME, "core_public__.yaml.a1b2.tmp.bak") == null);
}

test "isNewer puts later stamps first and the undated backup last" {
    const older: Backup = .{ .path = "", .taken_at = .{ .year = 2026, .month = 11, .day = 30, .hour = 23, .minute = 59, .second = 59 } };
    const newer: Backup = .{ .path = "", .taken_at = .{ .year = 2026, .month = 12, .day = 1, .hour = 0, .minute = 0, .second = 0 } };
    const undated: Backup = .{ .path = "", .taken_at = null };
    try testing.expect(isNewer({}, newer, older));
    try testing.expect(!isNewer({}, older, newer));
    try testing.expect(isNewer({}, older, undated));
    try testing.expect(!isNewer({}, undated, older));
}
