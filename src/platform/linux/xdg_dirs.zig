//! Where the XDG base folders put a user's files: the config home and the data home; no I/O.
const std = @import("std");

pub const Base = enum {
    config,
    data,

    /// The folder under HOME when the base's variable is unset.
    fn homeFolder(self: Base) []const u8 {
        return switch (self) {
            .config => ".config",
            .data => ".local/share",
        };
    }
};

/// `sub_path` under `base`, in `buffer`; null without an absolute base variable or HOME.
/// `variable`: XDG_CONFIG_HOME or XDG_DATA_HOME, as `base` asks, null when unset.
/// `home`: HOME, null when unset.
pub fn path(buffer: []u8, base: Base, variable: ?[]const u8, home: ?[]const u8, sub_path: []const u8) error{NoSpaceLeft}!?[]const u8 {
    // The XDG spec says to ignore a relative base variable.
    if (variable) |base_path| {
        if (std.Io.Dir.path.isAbsolutePosix(base_path)) return try std.mem.print(buffer, "{s}/{s}", .{ base_path, sub_path });
    }
    const home_path = home orelse return null;
    if (!std.Io.Dir.path.isAbsolutePosix(home_path)) return null;
    return try std.mem.print(buffer, "{s}/{s}/{s}", .{ home_path, base.homeFolder(), sub_path });
}

const testing = std.testing;

test "the data home falls back to .local/share in the home folder" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("/home/pilot/.local/share/applications", (try path(&buffer, .data, null, "/home/pilot", "applications")).?);
}

test "an absolute XDG_DATA_HOME holds the path" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("/data/share/applications", (try path(&buffer, .data, "/data/share", "/home/pilot", "applications")).?);
}
