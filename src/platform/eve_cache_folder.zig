//! The folder EVE's launcher keeps the client and its resources in: from the registry on Windows, or each Wine and Proton prefix's on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/eve_cache_folder.zig"),
    .linux => @import("linux/eve_cache_folder.zig"),
    else => @compileError("Unsupported OS"),
};

/// The folders the launcher has set, likeliest first, in `arena`; empty if EVE isn't installed.
pub fn find(arena: std.mem.Allocator) ![]const []const u8 {
    return impl.find(arena);
}
