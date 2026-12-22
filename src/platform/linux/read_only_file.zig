//! A file's write permissions.
const std = @import("std");

/// The write permission for the owner, group and everyone, which a Wine client needs to save.
const WRITE_BITS = 0o222;
/// What unlocking gives back: the owner's write permission.
const OWNER_WRITE = 0o200;

pub fn isReadOnly(_: std.mem.Allocator, io: std.Io, path: []const u8) !bool {
    return try fileMode(io, path) & WRITE_BITS == 0;
}

pub fn setReadOnly(_: std.mem.Allocator, io: std.Io, path: []const u8, is_read_only: bool) !void {
    const mode = try fileMode(io, path);
    const updated = if (is_read_only) mode & ~@as(std.posix.mode_t, WRITE_BITS) else mode | OWNER_WRITE;
    if (updated == mode) return;
    try std.Io.Dir.cwd().setFilePermissions(io, path, @fromBackingInt(updated), .{});
}

fn fileMode(io: std.Io, path: []const u8) !std.posix.mode_t {
    const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
    return stat.permissions.toMode();
}
