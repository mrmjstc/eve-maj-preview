//! The command line, parsed once into what the entry points act on; no I/O.
const std = @import("std");
const url = @import("protocol/url.zig");

/// What update/install.zig starts the new copy with.
pub const AFTER_UPDATE = "--after-update";

/// Each slice borrows from the arguments it was parsed from.
pub const Arguments = struct {
    /// From `--protocol <url>`, forwarded to the running instance.
    protocol_url: ?[]const u8 = null,
    /// From `--profile <name>` or `-p <name>`; the last one given wins.
    profile: ?[]const u8 = null,
    /// From openArgument's flags; the last one given wins.
    window: ?url.Window = null,
    /// From `--after-update`: the updater started this copy, and the one it replaced may still be exiting.
    is_after_update: bool = false,
    /// The first unusable argument; a protocol URL is still forwarded despite it.
    invalid: ?Invalid = null,

    /// What a launch asks the instance already running for; a plain one opens its configuration window.
    pub fn forwardedUrl(self: *const Arguments) []const u8 {
        if (self.protocol_url) |protocol_url| return protocol_url;
        const window = self.window orelse .config;
        return window.openUrl();
    }
};

pub const Invalid = union(enum) {
    missing_profile_name,
    /// Borrows the argument.
    unknown: []const u8,
};

/// What starts the app with `window` open, as the taskbar menu's entries do.
pub fn openArgument(window: url.Window) []const u8 {
    return switch (window) {
        .config => "--config",
        .map => "--map",
        .intel => "--intel",
        .history => "--history",
    };
}

/// `arguments` includes the program name first, as the process receives them.
pub fn parse(arguments: []const []const u8) Arguments {
    var result: Arguments = .{};
    var index: usize = 1;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        if (std.mem.eql(u8, argument, "--profile") or std.mem.eql(u8, argument, "-p")) {
            index += 1;
            if (index < arguments.len) {
                result.profile = arguments[index];
            } else if (result.invalid == null) {
                result.invalid = .missing_profile_name;
            }
        } else if (openedWindow(argument)) |window| {
            result.window = window;
        } else if (std.mem.eql(u8, argument, AFTER_UPDATE)) {
            result.is_after_update = true;
        } else if (std.mem.eql(u8, argument, "--protocol")) {
            index += 1;
            if (index < arguments.len) result.protocol_url = arguments[index];
        } else if (result.invalid == null) {
            result.invalid = .{ .unknown = argument };
        }
    }
    return result;
}

/// Null for an argument that opens none.
fn openedWindow(argument: []const u8) ?url.Window {
    for (std.enums.values(url.Window)) |window| {
        if (std.mem.eql(u8, argument, openArgument(window))) return window;
    }
    return null;
}

const testing = std.testing;

test "parse reads a profile, the config flag and a protocol URL" {
    const parsed = parse(&.{ "app.exe", "-p", "Mining", "--config", "--protocol", "evemajpreview://switch/Pilot" });
    try testing.expectEqualStrings("Mining", parsed.profile.?);
    try testing.expectEqual(.config, parsed.window);
    try testing.expectEqualStrings("evemajpreview://switch/Pilot", parsed.protocol_url.?);
    try testing.expectEqual(null, parsed.invalid);
}

test "parse takes the word after --profile as the name, even one that looks like a flag" {
    const parsed = parse(&.{ "app.exe", "--profile", "--config" });
    try testing.expectEqualStrings("--config", parsed.profile.?);
    try testing.expectEqual(null, parsed.window);
}

test "parse reports --profile with no name after it" {
    const parsed = parse(&.{ "app.exe", "--profile" });
    try testing.expectEqual(null, parsed.profile);
    try testing.expectEqual(Invalid.missing_profile_name, parsed.invalid.?);
}

test "parse keeps the protocol URL beside an unknown argument" {
    const parsed = parse(&.{ "app.exe", "--bogus", "--protocol", "evemajpreview://open", "--other" });
    try testing.expectEqualStrings("evemajpreview://open", parsed.protocol_url.?);
    try testing.expectEqualStrings("--bogus", parsed.invalid.?.unknown);
}

test "parse reads --after-update beside other flags" {
    const parsed = parse(&.{ "app.exe", AFTER_UPDATE, "--config" });
    try testing.expect(parsed.is_after_update);
    try testing.expectEqual(.config, parsed.window);
    try testing.expectEqual(null, parsed.invalid);
}

test "parse ignores a trailing --protocol with no URL" {
    const parsed = parse(&.{ "app.exe", "--protocol" });
    try testing.expectEqual(null, parsed.protocol_url);
    try testing.expectEqual(null, parsed.invalid);
}

test "parse opens the window its last flag names" {
    try testing.expectEqual(.map, parse(&.{ "app.exe", "--config", "--map" }).window);
    try testing.expectEqual(.config, parse(&.{ "app.exe", "--map", "--config" }).window);
}

test "a second launch forwards its protocol URL, else the window it asked for, else the configuration window" {
    try testing.expectEqualStrings("evemajpreview://switch/Pilot", parse(&.{ "app.exe", "--map", "--protocol", "evemajpreview://switch/Pilot" }).forwardedUrl());
    for (std.enums.values(url.Window)) |window| {
        try testing.expectEqualStrings(window.openUrl(), parse(&.{ "app.exe", openArgument(window) }).forwardedUrl());
    }
    try testing.expectEqualStrings("evemajpreview://config", parse(&.{"app.exe"}).forwardedUrl());
}
