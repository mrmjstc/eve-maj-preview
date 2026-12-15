//! Where the Linux build keeps its settings, data and logs: its own folder in XDG's config home.
const std = @import("std");
const xdg_dirs = @import("xdg_dirs.zig");

const APP_FOLDER_NAME = "eve-maj-preview";

/// In `buffer`; null without an absolute XDG_CONFIG_HOME or HOME.
/// `xdg_config_home`: the environment variable, null when unset.
/// `home`: the environment variable, null when unset.
pub fn folderPath(buffer: []u8, xdg_config_home: ?[]const u8, home: ?[]const u8) error{NoSpaceLeft}!?[]const u8 {
    return xdg_dirs.path(buffer, .config, xdg_config_home, home, APP_FOLDER_NAME);
}

const testing = std.testing;

test "XDG_CONFIG_HOME holds the folder when it's set" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("/data/config/eve-maj-preview", (try folderPath(&buffer, "/data/config", "/home/pilot")).?);
}

test "without XDG_CONFIG_HOME, the folder is in the home folder's .config" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("/home/pilot/.config/eve-maj-preview", (try folderPath(&buffer, null, "/home/pilot")).?);
}

test "a relative or empty XDG_CONFIG_HOME is ignored" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("/home/pilot/.config/eve-maj-preview", (try folderPath(&buffer, "config", "/home/pilot")).?);
    try testing.expectEqualStrings("/home/pilot/.config/eve-maj-preview", (try folderPath(&buffer, "", "/home/pilot")).?);
}

test "no folder without an absolute HOME" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqual(null, try folderPath(&buffer, null, null));
    try testing.expectEqual(null, try folderPath(&buffer, null, ""));
}

test "a path too long for the buffer is an error" {
    var small: [8]u8 = undefined;
    try testing.expectError(error.NoSpaceLeft, folderPath(&small, null, "/home/pilot"));
}
