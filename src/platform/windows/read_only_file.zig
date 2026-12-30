//! A file's read-only attribute.
const std = @import("std");
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");

pub fn isReadOnly(allocator: std.mem.Allocator, _: std.Io, path: []const u8) !bool {
    const terminated_path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(terminated_path);
    const attributes = win32.GetFileAttributesW(terminated_path.ptr);
    if (attributes == win32.INVALID_FILE_ATTRIBUTES) return os_error.last(.err, error.GetFileAttributesFailed);
    return attributes & win32.FILE_ATTRIBUTE_READONLY != 0;
}

pub fn setReadOnly(allocator: std.mem.Allocator, _: std.Io, path: []const u8, is_read_only: bool) !void {
    const terminated_path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(terminated_path);
    const attributes = win32.GetFileAttributesW(terminated_path.ptr);
    if (attributes == win32.INVALID_FILE_ATTRIBUTES) return os_error.last(.err, error.GetFileAttributesFailed);
    const cleared = attributes & ~@as(win32.DWORD, win32.FILE_ATTRIBUTE_READONLY);
    const updated = if (is_read_only) attributes | win32.FILE_ATTRIBUTE_READONLY else if (cleared == 0) win32.FILE_ATTRIBUTE_NORMAL else cleared;
    if (updated == attributes) return;
    if (win32.SetFileAttributesW(terminated_path.ptr, updated) == 0) return os_error.last(.err, error.SetFileAttributesFailed);
}
