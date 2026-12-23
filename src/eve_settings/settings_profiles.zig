//! Finds EVE's settings profiles: the settings folders each of its installs keeps.
const std = @import("std");
const local_app_data = @import("../platform/local_app_data.zig");
const log = @import("../log.zig");

const slog = log.Scoped("settings_profiles");

/// EVE's graphics settings, which a settings folder has once EVE has run with it.
const SETTINGS_FILE_NAME = "core_public__.yaml";
const SETTINGS_DIR_PREFIX = "settings_";
/// Before the number in the name EVE gives a folder it sets aside when asked to reset its settings, e.g. settings_Default_backup0.
const SET_ASIDE_MARK = "_backup";

pub const Profile = struct {
    /// From scanProfiles' allocator; the caller frees it.
    path: []const u8,
    /// From scanProfiles' allocator; the caller frees it.
    label: []const u8,
    /// e.g. "tranquility"; from scanProfiles' allocator, and the caller frees it.
    server: []const u8,
};

/// What a scan has found so far.
const Found = struct {
    allocator: std.mem.Allocator,
    /// Without their labels until every name is known.
    profiles: std.ArrayList(Profile) = .empty,
    /// Holds `names`, and the list of `servers`, which are the profiles'.
    scratch: std.mem.Allocator,
    names: std.ArrayList([]const u8) = .empty,
    servers: std.ArrayList([]const u8) = .empty,

    /// Takes `path`, even if it fails.
    fn add(self: *Found, path: []const u8, settings_dir: []const u8, install_dir: []const u8) !void {
        errdefer self.allocator.free(path);
        const server = try self.allocator.dupe(u8, serverName(install_dir));
        errdefer self.allocator.free(server);
        try self.names.append(self.scratch, try self.scratch.dupe(u8, profileName(settings_dir)));
        try self.servers.append(self.scratch, server);
        try self.profiles.append(self.allocator, .{ .path = path, .label = "", .server = server });
    }
};

/// One core_public__.yaml per install and settings profile; multiboxers keep several.
pub fn scanProfiles(allocator: std.mem.Allocator, io: std.Io, environ_map: *const std.process.Environ.Map) ![]Profile {
    var scratch: std.heap.ArenaAllocator = .init(allocator);
    defer scratch.deinit();
    var found: Found = .{ .allocator = allocator, .scratch = scratch.allocator() };
    errdefer {
        for (found.profiles.items) |profile| {
            allocator.free(profile.path);
            allocator.free(profile.label);
            allocator.free(profile.server);
        }
        found.profiles.deinit(allocator);
    }
    for (try local_app_data.find(scratch.allocator(), environ_map)) |folder| {
        const eve_root = try std.Io.Dir.path.join(scratch.allocator(), &[_][]const u8{ folder, "CCP", "EVE" });
        try scanEveFolder(io, eve_root, &found);
    }

    const labels = try profileLabels(allocator, found.names.items, found.servers.items);
    defer allocator.free(labels);
    for (found.profiles.items, labels) |*profile, label| profile.label = label;
    return try found.profiles.toOwnedSlice(allocator);
}

/// `eve_root` holds a folder per install, which holds one per settings profile.
fn scanEveFolder(io: std.Io, eve_root: []const u8, found: *Found) !void {
    var eve_dir = std.Io.Dir.cwd().openDir(io, eve_root, .{ .iterate = true }) catch |err| {
        slog.info("No EVE settings directory found at '{s}': {}", .{ eve_root, err });
        return;
    };
    defer eve_dir.close(io);

    var install_it = eve_dir.iterate();
    while (true) {
        const install_entry = install_it.next(io) catch |err| {
            slog.warn("Failed to enumerate EVE install directory: {}", .{err});
            break;
        } orelse break;
        if (install_entry.kind != .directory) continue;

        const install_path = try std.Io.Dir.path.join(found.scratch, &[_][]const u8{ eve_root, install_entry.name });
        var install_dir = std.Io.Dir.cwd().openDir(io, install_path, .{ .iterate = true }) catch |err| {
            slog.warn("Failed to open EVE install directory '{s}': {}", .{ install_path, err });
            continue;
        };
        defer install_dir.close(io);

        var settings_it = install_dir.iterate();
        while (true) {
            const settings_entry = settings_it.next(io) catch |err| {
                slog.warn("Failed to enumerate EVE settings directory: {}", .{err});
                break;
            } orelse break;
            if (settings_entry.kind != .directory) continue;
            if (!std.mem.startsWith(u8, settings_entry.name, "settings") or isSetAside(settings_entry.name)) continue;

            const yaml_path = try std.Io.Dir.path.join(found.allocator, &[_][]const u8{ install_path, settings_entry.name, SETTINGS_FILE_NAME });
            // Not every settings folder has one.
            const probe = std.Io.Dir.cwd().openFile(io, yaml_path, .{}) catch |err| {
                if (err != error.FileNotFound) slog.warn("Failed to open '{s}': {}", .{ yaml_path, err });
                found.allocator.free(yaml_path);
                continue;
            };
            probe.close(io);
            try found.add(yaml_path, settings_entry.name, install_entry.name);
        }
    }
}

/// Drops SETTINGS_DIR_PREFIX, unless that's all there is.
fn profileName(settings_dir: []const u8) []const u8 {
    if (std.mem.startsWith(u8, settings_dir, SETTINGS_DIR_PREFIX) and settings_dir.len > SETTINGS_DIR_PREFIX.len) return settings_dir[SETTINGS_DIR_PREFIX.len..];
    return settings_dir;
}

/// Not a profile EVE runs with, but what the user could go back to.
fn isSetAside(settings_dir: []const u8) bool {
    const digits = settings_dir[(std.mem.findLast(u8, settings_dir, SET_ASIDE_MARK) orelse return false) + SET_ASIDE_MARK.len ..];
    if (digits.len == 0) return false;
    for (digits) |char| {
        if (!std.ascii.isDigit(char)) return false;
    }
    return true;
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

const testing = std.testing;

test "profileName drops the settings_ prefix but keeps a bare settings folder" {
    try testing.expectEqualStrings("Default - Copy", profileName("settings_Default - Copy"));
    try testing.expectEqualStrings("settings", profileName("settings"));
}

test "a folder EVE set aside isn't a profile, unlike one only named like it" {
    try testing.expect(isSetAside("settings_Default_backup0"));
    try testing.expect(isSetAside("settings_backup12"));
    try testing.expect(!isSetAside("settings_Default"));
    try testing.expect(!isSetAside("settings_My_backup"));
    try testing.expect(!isSetAside("settings_backup0 old"));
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
