//! Finds EVE's settings profiles: the settings folders each of its installs keeps.
const std = @import("std");
const local_app_data = @import("../../platform/local_app_data.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("settings_profiles");

/// EVE's graphics settings, which a settings folder has once EVE has run with it.
const SETTINGS_FILE_NAME = "core_public__.yaml";
const SETTINGS_DIR_PREFIX = "settings_";

pub const Profile = struct {
    /// Its graphics settings file.
    path: []const u8,
    /// Unlike any other profile's.
    label: []const u8,
};

const Found = struct {
    path: []const u8,
    name: []const u8,
    /// e.g. "tranquility".
    server: []const u8,
    /// As in local_app_data.Folder.
    prefix_name: []const u8,
};

/// One per install and settings folder, as multiboxers keep several; in `arena`.
pub fn scan(arena: std.mem.Allocator, io: std.Io, environ_map: *const std.process.Environ.Map) ![]const Profile {
    var found: std.ArrayList(Found) = .empty;
    for (try local_app_data.find(arena, environ_map)) |*folder| try scanFolder(arena, io, folder, &found);

    const profiles = try arena.alloc(Profile, found.items.len);
    for (found.items, profiles, 0..) |*entry, *profile, index| {
        profile.* = .{ .path = entry.path, .label = try profileLabel(arena, found.items, index) };
    }
    return profiles;
}

/// CCP/EVE in `folder` holds a folder per install, which holds one per settings profile.
fn scanFolder(arena: std.mem.Allocator, io: std.Io, folder: *const local_app_data.Folder, found: *std.ArrayList(Found)) !void {
    const eve_root = try std.Io.Dir.path.join(arena, &[_][]const u8{ folder.path, "CCP", "EVE" });
    var eve_dir = std.Io.Dir.cwd().openDir(io, eve_root, .{ .iterate = true }) catch |err| {
        switch (err) {
            error.FileNotFound => slog.info("No EVE settings directory found at '{s}'", .{eve_root}),
            else => slog.warn("Failed to open the EVE settings directory '{s}': {}", .{ eve_root, err }),
        }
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

        const install_path = try std.Io.Dir.path.join(arena, &[_][]const u8{ eve_root, install_entry.name });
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

            const path = try std.Io.Dir.path.join(arena, &[_][]const u8{ install_path, settings_entry.name, SETTINGS_FILE_NAME });
            // Not every settings folder has one.
            const probe = std.Io.Dir.cwd().openFile(io, path, .{}) catch |err| {
                if (err != error.FileNotFound) slog.warn("Failed to open '{s}': {}", .{ path, err });
                continue;
            };
            probe.close(io);

            try found.append(arena, .{
                .path = path,
                .name = try arena.dupe(u8, profileName(settings_entry.name)),
                .server = try arena.dupe(u8, serverName(install_entry.name)),
                .prefix_name = folder.prefix_name,
            });
        }
    }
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

/// The profile's name, with its server, then its prefix, then a number added only while another in `found` reads the same without; in `arena`.
fn profileLabel(arena: std.mem.Allocator, found: []const Found, index: usize) ![]const u8 {
    const profile = &found[index];
    var shares_name = false;
    var shares_server = false;
    var number: usize = 1;
    for (found, 0..) |*other, other_index| {
        if (other_index == index or !std.mem.eql(u8, other.name, profile.name)) continue;
        shares_name = true;
        if (!std.mem.eql(u8, other.server, profile.server)) continue;
        shares_server = true;
        if (other_index < index and std.mem.eql(u8, other.prefix_name, profile.prefix_name)) number += 1;
    }
    if (!shares_name) return profile.name;
    const label = if (shares_server and profile.prefix_name.len > 0)
        try arena.print("{s} ({s}, {s})", .{ profile.name, profile.server, profile.prefix_name })
    else
        try arena.print("{s} ({s})", .{ profile.name, profile.server });
    return if (number == 1) label else arena.print("{s} {d}", .{ label, number });
}

const testing = std.testing;

fn testFound(name: []const u8, server: []const u8, prefix_name: []const u8) Found {
    return .{ .path = "", .name = name, .server = server, .prefix_name = prefix_name };
}

fn expectLabels(expected: []const []const u8, found: []const Found) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (expected, 0..) |label, index| try testing.expectEqualStrings(label, try profileLabel(arena.allocator(), found, index));
}

test "profileName drops the settings_ prefix but keeps a bare settings folder" {
    try testing.expectEqualStrings("Default - Copy", profileName("settings_Default - Copy"));
    try testing.expectEqualStrings("settings", profileName("settings"));
}

test "serverName keeps the text after the install folder's last underscore" {
    try testing.expectEqualStrings("tranquility", serverName("c_ccp_eve_online_tq_tranquility"));
}

test "a label adds the server only to names two installs share" {
    try expectLabels(&.{ "Default (tranquility)", "Nokek", "Default (singularity)" }, &.{
        testFound("Default", "tranquility", ""),
        testFound("Nokek", "tranquility", ""),
        testFound("Default", "singularity", ""),
    });
}

test "a label adds the prefix only where the server is shared too" {
    try expectLabels(&.{ "Default (tranquility, Steam)", "Default (tranquility, .wine)", "Default (singularity)" }, &.{
        testFound("Default", "tranquility", "Steam"),
        testFound("Default", "tranquility", ".wine"),
        testFound("Default", "singularity", "Steam"),
    });
}

test "profiles alike in everything are numbered" {
    try expectLabels(&.{ "Default (tranquility, Steam)", "Default (tranquility, Steam) 2" }, &.{
        testFound("Default", "tranquility", "Steam"),
        testFound("Default", "tranquility", "Steam"),
    });
    try expectLabels(&.{ "Default (tranquility)", "Default (tranquility) 2" }, &.{
        testFound("Default", "tranquility", ""),
        testFound("Default", "tranquility", ""),
    });
}
