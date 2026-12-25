//! Windows' matching files: FindFirstFileW, which filters by the pattern itself, so a folder of tens of thousands of logs lists quickly.
const std = @import("std");
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("matching_files");

/// Enough for a decoded MAX_PATH file name.
pub const MAX_NAME_LENGTH = win32.MAX_PATH * 3;

pub const MatchingFiles = struct {
    handle: win32.HANDLE,
    find_data: win32.WIN32_FIND_DATAW,
    has_pending: bool,
    name_buffer: [MAX_NAME_LENGTH]u8 = undefined,

    pub fn open(allocator: std.mem.Allocator, io: std.Io, dir: []const u8, pattern: []const u8) ?MatchingFiles {
        _ = io;
        const search = std.Io.Dir.path.join(allocator, &.{ dir, pattern }) catch |err| {
            slog.warn("Failed to build the search path for '{s}': {}", .{ dir, err });
            return null;
        };
        defer allocator.free(search);
        const terminated_search = std.unicode.utf8ToUtf16LeAllocZ(allocator, search) catch |err| {
            slog.warn("Failed to convert the search path for '{s}' to UTF-16: {}", .{ dir, err });
            return null;
        };
        defer allocator.free(terminated_search);

        var files: MatchingFiles = .{ .handle = undefined, .find_data = undefined, .has_pending = true };
        files.handle = win32.FindFirstFileW(terminated_search.ptr, &files.find_data);
        if (files.handle == win32.INVALID_HANDLE_VALUE) {
            // No match at all is also INVALID_HANDLE_VALUE.
            const error_code = win32.GetLastError();
            if (error_code != win32.ERROR_FILE_NOT_FOUND) slog.warn("Failed to list '{s}': error {}", .{ search, error_code });
            return null;
        }
        return files;
    }

    pub fn close(self: *MatchingFiles) void {
        _ = win32.FindClose(self.handle);
    }

    pub fn next(self: *MatchingFiles) ?[]const u8 {
        while (true) {
            if (!self.has_pending) {
                if (!win32.toBool(win32.FindNextFileW(self.handle, &self.find_data))) {
                    const error_code = win32.GetLastError();
                    if (error_code != win32.ERROR_NO_MORE_FILES) slog.warn("Failed to list a folder's files: error {}", .{error_code});
                    return null;
                }
            }
            self.has_pending = false;
            if (self.find_data.dwFileAttributes & win32.FILE_ATTRIBUTE_DIRECTORY != 0) continue;
            const raw_name: []const u16 = self.find_data.cFileName[0..];
            const name_length = std.mem.findScalar(u16, raw_name, 0) orelse raw_name.len;
            const written = std.unicode.utf16LeToUtf8(&self.name_buffer, raw_name[0..name_length]) catch |err| {
                slog.warn("Failed to decode a file name: {}", .{err});
                continue;
            };
            return self.name_buffer[0..written];
        }
    }
};
