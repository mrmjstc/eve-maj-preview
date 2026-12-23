//! Finds EVE's settings profiles: the settings folders each of its installs keeps.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("settings_profiles");

/// Every settings folder EVE has used has one; it holds the graphics settings.
const SETTINGS_FILE_NAME = "core_public__.yaml";
const SETTINGS_DIR_PREFIX = "settings_";

pub const Profile = struct {
    /// From scanProfiles' allocator; the caller frees it.
    path: []const u8,
    /// From scanProfiles' allocator; the caller frees it.
    label: []const u8,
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

    var install_it = eve_dir.iterate();
    while (true) {
        const install_entry = install_it.next(io) catch |err| {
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

        var settings_it = install_dir.iterate();
        while (true) {
            const settings_entry = settings_it.next(io) catch |err| {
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

const testing = std.testing;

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
