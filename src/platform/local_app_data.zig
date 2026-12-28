//! The local app data folders EVE keeps its settings in: Windows' own, each Wine and Proton prefix's on Linux, or Application Support on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/local_app_data.zig"),
    .linux => @import("linux/local_app_data.zig"),
    .macos => @import("macos/local_app_data.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Folder = struct {
    /// In find's `arena`, though Windows' borrows from its `environ_map`.
    path: []const u8,
    /// The prefix it's in, as the user knows it, e.g. Steam, in find's `arena`; empty on Windows and macOS, which have one folder.
    prefix_name: []const u8,
};

/// In `arena`, though Windows' borrows from `environ_map`; none, logged, when the environment doesn't say where to look.
pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const Folder {
    return impl.find(arena, environ_map);
}
