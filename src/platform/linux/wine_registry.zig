//! Wine's registry files: reading a string value from one, and where a Windows path it holds is in the prefix; no I/O.
const std = @import("std");

/// The string value `name` under `key` in a .reg file's text, in `arena`; null if there's none.
/// `key`: its backslashes doubled, as Wine writes them.
pub fn stringValue(arena: std.mem.Allocator, registry: []const u8, key: []const u8, name: []const u8) !?[]const u8 {
    var is_in_key = false;
    var lines = std.mem.tokenizeAny(u8, registry, "\r\n");
    while (lines.next()) |line| {
        if (line[0] == '[') {
            const end = std.mem.findScalar(u8, line, ']') orelse continue;
            is_in_key = std.ascii.eqlIgnoreCase(line[1..end], key);
            continue;
        }
        if (!is_in_key or line[0] != '"') continue;
        const name_end = std.mem.findScalarPos(u8, line, 1, '"') orelse continue;
        if (!std.ascii.eqlIgnoreCase(line[1..name_end], name)) continue;
        const value = std.mem.cutPrefix(u8, line[name_end + 1 ..], "=\"") orelse return null;
        const quoted = std.mem.cutSuffix(u8, value, "\"") orelse return null;
        return try unescaped(arena, quoted);
    }
    return null;
}

/// A Windows path in `prefix`, in `arena`; null for one without a drive letter.
pub fn unixPath(arena: std.mem.Allocator, prefix: []const u8, windows_path: []const u8) !?[]const u8 {
    if (windows_path.len < 2 or !std.ascii.isAlphabetic(windows_path[0]) or windows_path[1] != ':') return null;
    // Wine links every drive here, C: included.
    const path = try arena.print("{s}/dosdevices/{c}:{s}", .{ prefix, std.ascii.toLower(windows_path[0]), windows_path[2..] });
    std.mem.replaceScalar(u8, path, '\\', '/');
    return path;
}

/// Only the escapes a path can hold: a doubled backslash and a quote.
fn unescaped(arena: std.mem.Allocator, quoted: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = try .initCapacity(arena, quoted.len);
    var index: usize = 0;
    while (index < quoted.len) : (index += 1) {
        if (quoted[index] == '\\' and index + 1 < quoted.len) index += 1;
        text.appendAssumeCapacity(quoted[index]);
    }
    return text.items;
}

const testing = std.testing;

const TEST_REGISTRY =
    \\WINE REGISTRY Version 2
    \\
    \\[Software\\CCP\\EVE] 1700000000
    \\"CACHEFOLDER"="C:\\Wrong\\"
    \\
    \\[Software\\CCP\\EVEONLINE] 1700000000
    \\#time=1da0000000000
    \\"Other"=dword:00000001
    \\"CACHEFOLDER"="C:\\EVE\\SharedCache\\"
    \\
;

test "stringValue reads a value from its own key and undoes the escapes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const folder = try stringValue(arena, TEST_REGISTRY, "Software\\\\CCP\\\\EVEONLINE", "CACHEFOLDER");
    try testing.expectEqualStrings("C:\\EVE\\SharedCache\\", folder.?);
    try testing.expectEqual(null, try stringValue(arena, TEST_REGISTRY, "Software\\\\CCP\\\\EVEONLINE", "Other"));
    try testing.expectEqual(null, try stringValue(arena, TEST_REGISTRY, "Software\\\\Valve", "CACHEFOLDER"));
}

test "unixPath goes through the prefix's drive links" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("/home/pilot/.wine/dosdevices/c:/EVE/SharedCache/", (try unixPath(arena, "/home/pilot/.wine", "C:\\EVE\\SharedCache\\")).?);
    try testing.expectEqual(null, try unixPath(arena, "/home/pilot/.wine", "\\\\server\\share"));
}
