//! Profile files on disk: where they live, loading with fallbacks, saving, creating defaults, and the backups kept when one is deleted, reset, imported over or unreadable.
const std = @import("std");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("files.zig");
const config_mod = @import("../config.zig");
const setup_switch = @import("setup_switch.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const slog = log.Scoped("config");

/// A profile's display name, without ".json"; longer names from older versions still load.
pub const MAX_NAME_LENGTH: usize = 16;
const BACKUP_DIR = "backup";

pub const BackupName = struct {
    /// Borrows from the file name.
    name: []const u8,
    /// Null for a backup named any other way.
    saved_at_seconds: ?u64,
};

/// Whether a copy may overwrite the profile it's copied to.
const CopyMode = enum { new_only, replace };

/// Caller owns the returned slice.
pub fn path(allocator: std.mem.Allocator, name: []const u8) ![]u8 {
    return std.Io.Dir.path.join(allocator, &[_][]const u8{ files.PROFILES_DIR, name });
}

/// "<name>.json" for a display name typed by the user, which may only hold letters, digits, spaces, '-' and '_'; caller owns the result.
pub fn fileNameFor(allocator: std.mem.Allocator, display_name: []const u8) ![]u8 {
    if (display_name.len == 0 or display_name.len > MAX_NAME_LENGTH) return error.InvalidProfileName;
    for (display_name) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != ' ' and c != '-' and c != '_') return error.InvalidProfileName;
    }
    const name = try allocator.print("{s}.json", .{display_name});
    errdefer allocator.free(name);
    try validateName(name);
    return name;
}

/// A new default profile; fails with ProfileAlreadyExists rather than overwriting one.
pub fn create(allocator: std.mem.Allocator, io: std.Io, name: []const u8, accent_color: ?u32) !void {
    try validateName(name);
    files.hideProfileName(name);
    const profile_path = try path(allocator, name);
    defer allocator.free(profile_path);
    // Claims the name first, so two creates of the same name can't both succeed.
    const file = std.Io.Dir.cwd().createFile(io, profile_path, .{ .exclusive = true }) catch |err| switch (err) {
        error.PathAlreadyExists => return error.ProfileAlreadyExists,
        else => return err,
    };
    file.close(io);
    try writeDefault(allocator, io, name, accent_color);
}

/// Copies `source` to a new profile `target`, optionally with its own accent colour; never overwrites.
pub fn copy(allocator: std.mem.Allocator, io: std.Io, source: []const u8, target: []const u8, accent_color: ?u32) !void {
    try validateName(source);
    const source_path = try path(allocator, source);
    defer allocator.free(source_path);
    try copyFrom(allocator, io, source_path, target, accent_color, .new_only);
}

/// Restores a file from PROFILES_DIR/backup (see deleteToBackup) as the new profile `target`.
pub fn restoreBackup(allocator: std.mem.Allocator, io: std.Io, backup: []const u8, target: []const u8, accent_color: ?u32) !void {
    const source_path = try backupPath(allocator, backup);
    defer allocator.free(source_path);
    try copyFrom(allocator, io, source_path, target, accent_color, .new_only);
}

/// Overwrites the existing profile `target` with `backup`, once a backup of `target` itself is kept.
pub fn replaceWithBackup(allocator: std.mem.Allocator, io: std.Io, backup: []const u8, target: []const u8, accent_color: ?u32) !void {
    const source_path = try backupPath(allocator, backup);
    defer allocator.free(source_path);
    try backUp(allocator, io, target);
    try copyFrom(allocator, io, source_path, target, accent_color, .replace);
}

pub fn deleteBackup(allocator: std.mem.Allocator, io: std.Io, backup: []const u8) !void {
    const backup_path = try backupPath(allocator, backup);
    defer allocator.free(backup_path);
    try std.Io.Dir.cwd().deleteFile(io, backup_path);
    slog.info("Deleted profile backup '{s}'", .{backup});
}

/// Any profile but the default one, which the app falls back to.
pub fn checkDeletable(name: []const u8) !void {
    try validateName(name);
    if (std.mem.eql(u8, name, files.DEFAULT_PROFILE)) return error.CannotDeleteDefaultProfile;
}

/// Moves the profile into PROFILES_DIR/backup, named `<unix time>_<name>` so the newest sorts first.
pub fn deleteToBackup(allocator: std.mem.Allocator, io: std.Io, name: []const u8) !void {
    try checkDeletable(name);

    const profile_path = try path(allocator, name);
    defer allocator.free(profile_path);
    const backup_path = try newBackupPath(allocator, io, name);
    defer allocator.free(backup_path);

    const cwd = std.Io.Dir.cwd();
    try cwd.rename(profile_path, cwd, backup_path, io);
    slog.info("Moved profile '{s}' to {s}", .{ name, backup_path });
}

/// Never over another profile; the default profile, which the app falls back to, keeps its name.
pub fn rename(allocator: std.mem.Allocator, io: std.Io, name: []const u8, new_name: []const u8) !void {
    try validateName(name);
    try validateName(new_name);
    files.hideProfileName(new_name);
    if (std.mem.eql(u8, name, files.DEFAULT_PROFILE)) return error.CannotRenameDefaultProfile;

    const old_path = try path(allocator, name);
    defer allocator.free(old_path);
    const new_path = try path(allocator, new_name);
    defer allocator.free(new_path);

    const cwd = std.Io.Dir.cwd();
    // Changing only the case names the same file on Windows, which the check would find.
    if (!std.ascii.eqlIgnoreCase(name, new_name)) {
        if (cwd.access(io, new_path, .{})) |_| {
            return error.ProfileAlreadyExists;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
    }
    try cwd.rename(old_path, cwd, new_path, io);
    slog.info("Renamed profile '{s}' to '{s}'", .{ name, new_name });
}

/// Drops the places kept for a deleted monitor setup from every profile but `running_name`, which the app holds; one that fails is logged and left.
pub fn forgetSetup(allocator: std.mem.Allocator, io: std.Io, setup: config_mod.SetupId, running_name: []const u8) !void {
    var names = try list(allocator, io);
    defer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }
    for (names.items) |name| {
        if (std.ascii.eqlIgnoreCase(name, running_name)) continue;
        forgetSetupIn(allocator, io, setup, name) catch |err| {
            slog.warn("Failed to drop a deleted monitor setup's places from profile '{s}': {}", .{ name, err });
        };
    }
}

/// Copies the profile into PROFILES_DIR/backup, named as deleteToBackup names it, and leaves it in place.
pub fn backUp(allocator: std.mem.Allocator, io: std.Io, name: []const u8) !void {
    try validateName(name);
    const profile_path = try path(allocator, name);
    defer allocator.free(profile_path);
    const backup_path = try copyToBackup(allocator, io, profile_path, name);
    defer allocator.free(backup_path);
    slog.info("Backed up profile '{s}' to {s}", .{ name, backup_path });
}

/// PROFILES_DIR/backup, created if missing; caller owns the result.
pub fn backupDir(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    const backup_dir = try path(allocator, BACKUP_DIR);
    errdefer allocator.free(backup_dir);
    try files.createDirIfMissing(io, backup_dir);
    return backup_dir;
}

/// Splits a backup's `<unix time>_<name>.json` file name (see newBackupPath) into its profile name and time.
pub fn parseBackupName(file_name: []const u8) BackupName {
    const stem = files.displayName(file_name);
    const underscore_index = std.mem.findScalar(u8, stem, '_') orelse return .{ .name = stem, .saved_at_seconds = null };
    const prefix = stem[0..underscore_index];
    for (prefix) |char| {
        if (!std.ascii.isDigit(char)) return .{ .name = stem, .saved_at_seconds = null };
    }
    // A prefix too long for a timestamp gets no time rather than a wrong one.
    const saved_at_seconds = std.fmt.parseInt(u64, prefix, 10) catch |err| blk: {
        slog.debug("Failed to read the time of profile backup '{s}', listing it without one: {}", .{ file_name, err });
        break :blk null;
    };
    return .{ .name = stem[underscore_index + 1 ..], .saved_at_seconds = saved_at_seconds };
}

/// Backed-up profile file names, newest first; caller owns the list and its strings.
pub fn listBackups(allocator: std.mem.Allocator, io: std.Io) !std.ArrayList([]const u8) {
    var names: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }

    const backup_dir = try path(allocator, BACKUP_DIR);
    defer allocator.free(backup_dir);
    var dir = std.Io.Dir.cwd().openDir(io, backup_dir, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return names,
        else => return err,
    };
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json")) continue;
        files.hideProfileName(parseBackupName(entry.name).name);
        const name = try allocator.dupe(u8, entry.name);
        errdefer allocator.free(name);
        try names.append(allocator, name);
    }

    std.mem.sort([]const u8, names.items, {}, struct {
        fn newerFirst(_: void, first: []const u8, second: []const u8) bool {
            return std.mem.order(u8, first, second) == .gt;
        }
    }.newerFirst);
    return names;
}

/// For startup: like loadExisting, but falls back to DEFAULT_PROFILE when the name is invalid or missing.
pub fn load(allocator: std.mem.Allocator, io: std.Io, name: []const u8) !Config {
    files.hideProfileName(name);
    return loadExisting(allocator, io, name) catch |err| switch (err) {
        error.InvalidProfileName, error.MissingProfile, error.FileNotFound, error.UnreadableProfileKept, error.StreamTooLong => {
            slog.warn("Failed to load profile '{s}', falling back to default profile: {}", .{ name, err });
            return loadExisting(allocator, io, files.DEFAULT_PROFILE);
        },
        else => return err,
    };
}

/// A malformed file is backed up and defaults load, or it fails with UnreadableProfileKept; a name differing only in case takes the file's spelling.
pub fn loadExisting(allocator: std.mem.Allocator, io: std.Io, name: []const u8) !Config {
    try validateName(name);
    try ensureDir(allocator, io);

    var names = try list(allocator, io);
    defer {
        for (names.items) |listed| allocator.free(listed);
        names.deinit(allocator);
    }
    const listed = listedSpelling(names.items, name) orelse return error.MissingProfile;

    const profile_path = try path(allocator, listed);
    defer allocator.free(profile_path);

    slog.info("Loading JSON config from: {s}", .{profile_path});
    return loadFile(allocator, io, profile_path, listed);
}

/// The profile file names in PROFILES_DIR, e.g. "default.json"; caller owns the list and its strings.
pub fn list(allocator: std.mem.Allocator, io: std.Io) !std.ArrayList([]const u8) {
    var names: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }

    var dir = std.Io.Dir.cwd().openDir(io, files.PROFILES_DIR, .{ .iterate = true }) catch |err| {
        if (err == error.FileNotFound) {
            slog.debug("Profiles directory not found", .{});
            return names;
        }
        return err;
    };
    defer dir.close(io);

    const global_settings_name = std.Io.Dir.path.basename(files.GLOBAL_SETTINGS_FILE);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json")) continue;
        if (std.mem.eql(u8, entry.name, global_settings_name)) continue;
        files.hideProfileName(entry.name);

        const name = try allocator.dupe(u8, entry.name);
        errdefer allocator.free(name);
        try names.append(allocator, name);
    }

    slog.debug("Found {} profile(s)", .{names.items.len});
    return names;
}

/// `name`'s saved accentColor, read without loading the rest of the profile; null if the file doesn't set one.
pub fn readAccent(allocator: std.mem.Allocator, io: std.Io, name: []const u8) !?u32 {
    try validateName(name);
    const profile_path = try path(allocator, name);
    defer allocator.free(profile_path);
    return readAccentFrom(allocator, io, profile_path);
}

/// Like readAccent, for a file in PROFILES_DIR/backup.
pub fn readBackupAccent(allocator: std.mem.Allocator, io: std.Io, backup: []const u8) !?u32 {
    const backup_path = try backupPath(allocator, backup);
    defer allocator.free(backup_path);
    return readAccentFrom(allocator, io, backup_path);
}

pub fn save(config: *const Config, allocator: std.mem.Allocator, io: std.Io, file_path: []const u8) !void {
    const json = try config.toJsonString(allocator);
    defer allocator.free(json);
    if (json.len >= files.MAX_CONFIG_FILE_SIZE) return error.ProfileTooLarge;

    try atomic_file.write(allocator, io, file_path, json);
    slog.info("Saved JSON config to: {s}", .{file_path});
}

pub fn writeDefault(allocator: std.mem.Allocator, io: std.Io, name: []const u8, accent_color: ?u32) !void {
    var config: Config = try .defaultsWithProfile(allocator, name);
    defer config.deinit();
    if (accent_color) |c| config.accent_color = c;

    const profile_path = try path(allocator, name);
    defer allocator.free(profile_path);
    try save(&config, allocator, io, profile_path);
}

/// Only a plain `<name>.json` file name, so a name from the dialog can't reach outside PROFILES_DIR.
fn validateName(name: []const u8) !void {
    if (!std.mem.endsWith(u8, name, ".json")) return error.InvalidProfileName;
    const stem = name[0 .. name.len - ".json".len];
    if (stem.len == 0 or stem[0] == '.') return error.InvalidProfileName;
    if (std.mem.findAny(u8, stem, "/\\:*?\"<>|") != null) return error.InvalidProfileName;
    if (std.mem.eql(u8, name, std.Io.Dir.path.basename(files.GLOBAL_SETTINGS_FILE))) return error.InvalidProfileName;
}

/// `backup`'s path in PROFILES_DIR/backup, once it's checked to be a plain file name; caller owns the result.
fn backupPath(allocator: std.mem.Allocator, backup: []const u8) ![]u8 {
    try validateName(backup);
    return std.Io.Dir.path.join(allocator, &.{ files.PROFILES_DIR, BACKUP_DIR, backup });
}

fn copyFrom(allocator: std.mem.Allocator, io: std.Io, source_path: []const u8, target: []const u8, accent_color: ?u32, mode: CopyMode) !void {
    try validateName(target);
    files.hideProfileName(target);
    const target_path = try path(allocator, target);
    defer allocator.free(target_path);

    const cwd = std.Io.Dir.cwd();
    cwd.copyFile(source_path, cwd, target_path, io, .{ .replace = mode == .replace }) catch |err| switch (err) {
        error.PathAlreadyExists => return error.ProfileAlreadyExists,
        else => return err,
    };

    const color = accent_color orelse return;
    var config = try loadExisting(allocator, io, target);
    defer config.deinit();
    config.accent_color = color;
    try save(&config, allocator, io, target_path);
}

/// `<unix time>_<name>` in PROFILES_DIR/backup, creating the folder; caller owns the result.
fn newBackupPath(allocator: std.mem.Allocator, io: std.Io, name: []const u8) ![]u8 {
    const backup_dir = try backupDir(allocator, io);
    defer allocator.free(backup_dir);
    return allocator.print("{s}{c}{d}_{s}", .{ backup_dir, std.Io.Dir.path.sep, std.Io.Clock.real.now(io).toSeconds(), name });
}

/// Rewrites only a profile that kept some.
fn forgetSetupIn(allocator: std.mem.Allocator, io: std.Io, setup: config_mod.SetupId, name: []const u8) !void {
    const profile_path = try path(allocator, name);
    defer allocator.free(profile_path);
    const content = try files.readSettingsFile(allocator, io, profile_path);
    defer allocator.free(content);
    var config: Config = try .buildConfigFromJson(allocator, content, name);
    defer config.deinit();
    if (setup_switch.forget(&config, setup)) try save(&config, allocator, io, profile_path);
}

/// Keeps a copy of a profile that couldn't be read, since running on defaults saves over it.
fn backUpUnreadable(allocator: std.mem.Allocator, io: std.Io, profile_path: []const u8, name: []const u8) !void {
    const backup_path = copyToBackup(allocator, io, profile_path, name) catch |err| {
        slog.err("Failed to back up unreadable profile '{s}', so it isn't loaded and stays as it is: {}", .{ name, err });
        return error.UnreadableProfileKept;
    };
    defer allocator.free(backup_path);
    slog.warn("Backed up unreadable profile '{s}' to '{s}', and loading defaults in its place", .{ name, backup_path });
}

/// Caller owns the returned backup path.
fn copyToBackup(allocator: std.mem.Allocator, io: std.Io, profile_path: []const u8, name: []const u8) ![]u8 {
    const backup_path = try newBackupPath(allocator, io, name);
    errdefer allocator.free(backup_path);
    const cwd = std.Io.Dir.cwd();
    try cwd.copyFile(profile_path, cwd, backup_path, io, .{});
    return backup_path;
}

fn loadFile(allocator: std.mem.Allocator, io: std.Io, profile_path: []const u8, name: []const u8) !Config {
    const content = files.readSettingsFile(allocator, io, profile_path) catch |err| {
        if (err != error.FileNotFound) slog.err("Failed to read config file '{s}': {}", .{ profile_path, err });
        return err;
    };
    defer allocator.free(content);

    const config = Config.buildConfigFromJson(allocator, content, name) catch |err| {
        slog.err("Failed to parse config file '{s}': {}", .{ profile_path, err });
        try backUpUnreadable(allocator, io, profile_path, name);
        return .defaultsWithProfile(allocator, name);
    };
    config.hideCharacterNamesInLog();
    return config;
}

fn readAccentFrom(allocator: std.mem.Allocator, io: std.Io, file_path: []const u8) !?u32 {
    const content = try std.Io.Dir.cwd().readFileAlloc(io, file_path, allocator, .limited(files.MAX_CONFIG_FILE_SIZE));
    defer allocator.free(content);
    return accentFromJson(allocator, content);
}

fn accentFromJson(allocator: std.mem.Allocator, json: []const u8) !?u32 {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidProfile;
    const accent = parsed.value.object.get("accentColor") orelse return null;
    if (accent != .string) return error.InvalidColorFormat;
    return try config_mod.parseHexColor(accent.string);
}

/// Borrows from `names`.
fn listedSpelling(names: []const []const u8, name: []const u8) ?[]const u8 {
    for (names) |listed| {
        if (std.ascii.eqlIgnoreCase(listed, name)) return listed;
    }
    return null;
}

fn ensureDir(allocator: std.mem.Allocator, io: std.Io) !void {
    const cwd = std.Io.Dir.cwd();

    try files.createDirIfMissing(io, files.PROFILES_DIR);

    const default_path = try path(allocator, files.DEFAULT_PROFILE);
    defer allocator.free(default_path);

    cwd.access(io, default_path, .{}) catch |err| switch (err) {
        error.FileNotFound => {
            slog.debug("Default profile not found, creating: {s}", .{default_path});
            try writeDefault(allocator, io, files.DEFAULT_PROFILE, null);
            slog.info("Created default profile: {s}", .{default_path});
        },
        else => return err,
    };
}

const testing = std.testing;

test "validateName accepts only a plain <name>.json" {
    try validateName("Main.json");
    try validateName("My Alts.json");
    try testing.expectError(error.InvalidProfileName, validateName("Main"));
    try testing.expectError(error.InvalidProfileName, validateName(".json"));
    try testing.expectError(error.InvalidProfileName, validateName(".hidden.json"));
    try testing.expectError(error.InvalidProfileName, validateName("../Main.json"));
    try testing.expectError(error.InvalidProfileName, validateName("a:b.json"));
    try testing.expectError(error.InvalidProfileName, validateName("what?.json"));
}

test "validateName accepts the default profile, which load falls back to" {
    try validateName(files.DEFAULT_PROFILE);
}

test "validateName refuses the global settings file" {
    try testing.expectError(error.InvalidProfileName, validateName("global.settings.json"));
}

test "fileNameFor appends .json and rejects empty, long or unsafe names" {
    const name = try fileNameFor(testing.allocator, "Main");
    defer testing.allocator.free(name);
    try testing.expectEqualStrings("Main.json", name);

    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, ""));
    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, &@as([MAX_NAME_LENGTH + 1]u8, @splat('a'))));
    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, "a*b"));
}

test "fileNameFor allows only letters, digits, spaces, '-' and '_'" {
    const name = try fileNameFor(testing.allocator, "My Alts-2_b");
    defer testing.allocator.free(name);
    try testing.expectEqualStrings("My Alts-2_b.json", name);

    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, "PvP (main)"));
    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, "Für"));
    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, "a\tb"));
    try testing.expectError(error.InvalidProfileName, fileNameFor(testing.allocator, "Main."));
}

test "listedSpelling finds a profile whose file name differs only in case" {
    const names = [_][]const u8{ "default.json", "Main.json" };
    try testing.expectEqualStrings("Main.json", listedSpelling(&names, "main.json").?);
    try testing.expectEqualStrings("Main.json", listedSpelling(&names, "Main.json").?);
    try testing.expectEqual(null, listedSpelling(&names, "Other.json"));
}

test "accentFromJson reads the hex accent and ignores the other settings" {
    try testing.expectEqual(0xFF5EC9C9, try accentFromJson(testing.allocator, "{\"display\":{\"startX\":10},\"accentColor\":\"0xFF5EC9C9\"}"));
}

test "accentFromJson is null for a profile that doesn't set an accent" {
    try testing.expectEqual(null, try accentFromJson(testing.allocator, "{\"display\":{}}"));
}

test "accentFromJson rejects an accent that isn't a hex string" {
    try testing.expectError(error.InvalidColorFormat, accentFromJson(testing.allocator, "{\"accentColor\":12}"));
}

test "checkDeletable refuses the default profile" {
    try checkDeletable("Main.json");
    try testing.expectError(error.CannotDeleteDefaultProfile, checkDeletable(files.DEFAULT_PROFILE));
    try testing.expectError(error.InvalidProfileName, checkDeletable("Main"));
}

test "parseBackupName splits a timestamped backup into its time and profile name" {
    const parsed = parseBackupName("1717171717_My_Alts.json");
    try testing.expectEqualStrings("My_Alts", parsed.name);
    try testing.expectEqual(1717171717, parsed.saved_at_seconds);
}

test "parseBackupName keeps a backup named any other way whole, with no time" {
    const parsed = parseBackupName("Main_Old.json");
    try testing.expectEqualStrings("Main_Old", parsed.name);
    try testing.expectEqual(null, parsed.saved_at_seconds);
    try testing.expectEqualStrings("Main", parseBackupName("Main.json").name);
}
