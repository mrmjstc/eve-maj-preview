//! Reading the X resource database's text, as the desktop leaves it on the root window; no I/O.
const std = @import("std");

/// The DPI `Xft.dpi` asks text to scale to, the desktop's scaling setting on X11; null when it's unset or unreadable.
pub fn xftDpi(resources: []const u8) ?u32 {
    var lines = std.mem.splitScalar(u8, resources, '\n');
    while (lines.next()) |line| {
        const colon = std.mem.findScalar(u8, line, ':') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, line[0..colon], " \t"), "Xft.dpi")) continue;
        const value = std.mem.trim(u8, line[colon + 1 ..], " \t\r");
        // Some desktops write a fraction, e.g. "96.0".
        const whole = value[0 .. std.mem.findScalar(u8, value, '.') orelse value.len];
        const dpi = std.fmt.parseInt(u32, whole, 10) catch return null;
        return if (dpi == 0) null else dpi;
    }
    return null;
}

const testing = std.testing;

test "xftDpi reads the desktop's scaling among other resources" {
    try testing.expectEqual(144, xftDpi("Xcursor.size:\t24\nXft.dpi:\t144\nXft.hinting:\t1\n"));
    try testing.expectEqual(96, xftDpi("Xft.dpi: 96.0"));
}

test "xftDpi is null without the resource or with a value it can't read" {
    try testing.expectEqual(null, xftDpi("Xcursor.size:\t24\n"));
    try testing.expectEqual(null, xftDpi("Xft.dpi:\tlarge\n"));
    try testing.expectEqual(null, xftDpi("Xft.dpi:\t0\n"));
}
