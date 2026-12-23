//! The files in a folder whose names match a wildcard pattern: filtered by Windows itself, or listed and matched on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/matching_files.zig"),
    .linux => @import("linux/matching_files.zig"),
    .macos => @import("macos/matching_files.zig"),
    else => @compileError("Unsupported OS"),
};

/// The longest name `next` returns, in bytes.
pub const MAX_NAME_LENGTH = impl.MAX_NAME_LENGTH;

pub const MatchingFiles = struct {
    impl: impl.MatchingFiles,

    /// Null when there's nothing to list, logging why when it matters; `pattern` must outlive the listing.
    pub fn open(allocator: std.mem.Allocator, io: std.Io, dir: []const u8, pattern: []const u8) ?MatchingFiles {
        return .{ .impl = impl.MatchingFiles.open(allocator, io, dir, pattern) orelse return null };
    }

    pub fn close(self: *MatchingFiles) void {
        self.impl.close();
    }

    /// A name valid until the next call.
    pub fn next(self: *MatchingFiles) ?[]const u8 {
        return self.impl.next();
    }
};
