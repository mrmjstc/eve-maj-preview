//! The local app data folders EVE keeps its settings in: Windows' own, each Wine and Proton prefix's on Linux, or Application Support on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/local_app_data.zig"),
    .linux => @import("linux/local_app_data.zig"),
    .macos => @import("macos/local_app_data.zig"),
    else => @compileError("Unsupported OS"),
};

/// In `arena`, though Windows' borrows from `environ_map`; none, logged, when the environment doesn't say where to look.
pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const []const u8 {
    return impl.find(arena, environ_map);
}
