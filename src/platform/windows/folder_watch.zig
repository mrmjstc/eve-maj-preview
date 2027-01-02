//! Windows' folder watch: an overlapped ReadDirectoryChangesW, whose result is kept from a change until it's rearmed.
const std = @import("std");
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("folder_watch");

/// Room for over a hundred log names; past it Windows reports only that something changed.
const BUFFER_SIZE = 16 * 1024;

/// Where Windows writes what changed, at any time until the read ends, so it can't move.
const Read = struct {
    overlapped: win32.OVERLAPPED,
    buffer: [BUFFER_SIZE]u8 align(@alignOf(win32.FILE_NOTIFY_INFORMATION)) = undefined,
};

pub const FolderWatch = struct {
    allocator: std.mem.Allocator,
    folder: win32.HANDLE,
    /// Owned; freed in close.
    read: *Read,
    state: State = .waiting,

    const State = union(enum) {
        waiting,
        /// How much of the buffer the read filled; 0 when more changed than it holds.
        changed: usize,
        /// The folder was deleted, or can't be read any more.
        lost,
    };

    /// Logs a failure to watch the folder at debug only, as the caller retries it every worker loop.
    pub fn open(allocator: std.mem.Allocator, dir: []const u8) ?FolderWatch {
        return openFolder(allocator, dir) catch |err| {
            slog.debug("Failed to watch '{s}': {}", .{ dir, err });
            return null;
        };
    }

    pub fn close(self: *FolderWatch) void {
        if (self.state == .waiting) {
            _ = win32.CancelIoEx(self.folder, &self.read.overlapped);
            var length: win32.DWORD = 0;
            // Waited for, as Windows writes to the buffer until the read has ended.
            _ = win32.GetOverlappedResult(self.folder, &self.read.overlapped, &length, win32.TRUE);
        }
        _ = win32.CloseHandle(self.folder);
        _ = win32.CloseHandle(self.read.overlapped.hEvent);
        self.allocator.destroy(self.read);
    }

    pub fn hasChanged(self: *FolderWatch) bool {
        if (self.state != .waiting) return true;
        if (win32.WaitForSingleObject(self.read.overlapped.hEvent, 0) != win32.WAIT_OBJECT_0) return false;
        var length: win32.DWORD = 0;
        if (win32.toBool(win32.GetOverlappedResult(self.folder, &self.read.overlapped, &length, win32.FALSE))) {
            self.state = .{ .changed = length };
            return true;
        }
        // The thread that started the read has ended, as the worker does when paused; the folder's changes since are in the next one.
        if (win32.GetLastError() == win32.ERROR_OPERATION_ABORTED and self.startRead()) return false;
        self.state = .lost;
        return true;
    }

    pub fn addCreated(self: *const FolderWatch, allocator: std.mem.Allocator, names: *std.ArrayList([]const u8)) !bool {
        const length = switch (self.state) {
            .waiting => return true,
            .changed => |length| length,
            .lost => return false,
        };
        if (length == 0) return false;
        var offset: usize = 0;
        while (true) {
            const change: *const win32.FILE_NOTIFY_INFORMATION = @ptrCast(@alignCast(&self.read.buffer[offset]));
            if (change.Action == win32.FILE_ACTION_ADDED or change.Action == win32.FILE_ACTION_RENAMED_NEW_NAME) {
                const name_start: [*]const u16 = @ptrCast(&change.FileName);
                const name = try std.unicode.utf16LeToUtf8Alloc(allocator, name_start[0 .. change.FileNameLength / 2]);
                errdefer allocator.free(name);
                try names.append(allocator, name);
            }
            if (change.NextEntryOffset == 0) return true;
            offset += change.NextEntryOffset;
        }
    }

    pub fn rearm(self: *FolderWatch) bool {
        switch (self.state) {
            // Still waiting on its read, as when a rescan wasn't for a change here.
            .waiting => return true,
            .changed => self.state = .waiting,
            .lost => return false,
        }
        if (self.startRead()) return true;
        self.state = .lost;
        return false;
    }

    fn openFolder(allocator: std.mem.Allocator, dir: []const u8) !FolderWatch {
        const terminated_dir = try std.unicode.utf8ToUtf16LeAllocZ(allocator, dir);
        defer allocator.free(terminated_dir);
        const share_all = win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE | win32.FILE_SHARE_DELETE;
        const flags = win32.FILE_FLAG_BACKUP_SEMANTICS | win32.FILE_FLAG_OVERLAPPED;
        const folder = win32.CreateFileW(terminated_dir.ptr, win32.FILE_LIST_DIRECTORY, share_all, null, win32.OPEN_EXISTING, flags, null);
        if (folder == win32.INVALID_HANDLE_VALUE) return os_error.last(.debug, error.OpenFailed);
        errdefer _ = win32.CloseHandle(folder);
        const event = win32.CreateEventA(null, win32.TRUE, win32.FALSE, null) orelse return os_error.last(.debug, error.CreateEventFailed);
        errdefer _ = win32.CloseHandle(event);
        const read = try allocator.create(Read);
        errdefer allocator.destroy(read);
        read.* = .{ .overlapped = .{ .hEvent = event } };
        var watch: FolderWatch = .{ .allocator = allocator, .folder = folder, .read = read };
        if (!watch.startRead()) return os_error.last(.debug, error.ReadFailed);
        return watch;
    }

    /// Only files being created, renamed or deleted, not written to.
    fn startRead(self: *FolderWatch) bool {
        return win32.toBool(win32.ReadDirectoryChangesW(self.folder, &self.read.buffer, BUFFER_SIZE, win32.FALSE, win32.FILE_NOTIFY_CHANGE_FILE_NAME, null, &self.read.overlapped, null));
    }
};
