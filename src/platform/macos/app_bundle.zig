//! Which app bundle an executable belongs to.
const std = @import("std");

const EXTENSION = ".app";
const EXECUTABLE_FOLDER = "/Contents/MacOS";

/// The .app holding `executable_path` as its executable, or null for a program outside one.
pub fn holding(executable_path: []const u8) ?[]const u8 {
    const folder = std.Io.Dir.path.dirname(executable_path) orelse return null;
    const bundle = std.mem.cutSuffix(u8, folder, EXECUTABLE_FOLDER) orelse return null;
    return if (std.mem.endsWith(u8, bundle, EXTENSION)) bundle else null;
}

const testing = std.testing;

test "holding finds the app holding an executable, spaces and all" {
    try testing.expectEqualStrings("/Applications/EVE-Maj Preview.app", holding("/Applications/EVE-Maj Preview.app/Contents/MacOS/eve-maj-preview").?);
}

test "holding is null for a program outside a bundle" {
    try testing.expectEqual(null, holding("/usr/local/bin/eve-maj-preview"));
    try testing.expectEqual(null, holding("/build/Contents/MacOS/eve-maj-preview"));
    try testing.expectEqual(null, holding("/Applications/X.app/Contents/Resources/helper"));
}
