//! Windows' folder watch: a change notification, signalled from a change until it's rearmed.
const std = @import("std");
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("folder_watch");

pub const FolderWatch = struct {
    handle: win32.HANDLE,

    /// Logs a failure to watch the folder at debug only, as the caller retries it every worker loop.
    pub fn open(allocator: std.mem.Allocator, dir: []const u8) ?FolderWatch {
        const terminated_dir = std.unicode.utf8ToUtf16LeAllocZ(allocator, dir) catch |err| {
            slog.debug("Failed to convert '{s}' to UTF-16 to watch it: {}", .{ dir, err });
            return null;
        };
        defer allocator.free(terminated_dir);
        // Only files being created or renamed, not written to.
        const handle = win32.FindFirstChangeNotificationW(terminated_dir.ptr, win32.FALSE, win32.FILE_NOTIFY_CHANGE_FILE_NAME);
        if (handle == win32.INVALID_HANDLE_VALUE) {
            slog.debug("Failed to watch '{s}': error {d}", .{ dir, win32.GetLastError() });
            return null;
        }
        return .{ .handle = handle };
    }

    pub fn close(self: *FolderWatch) void {
        _ = win32.FindCloseChangeNotification(self.handle);
    }

    pub fn hasChanged(self: *FolderWatch) bool {
        return win32.WaitForSingleObject(self.handle, 0) == win32.WAIT_OBJECT_0;
    }

    pub fn rearm(self: *FolderWatch) bool {
        return win32.toBool(win32.FindNextChangeNotification(self.handle));
    }
};
