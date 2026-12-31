//! Noticing files created in or renamed into a folder, and which, without waiting: ReadDirectoryChangesW on Windows, inotify on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/folder_watch.zig"),
    .linux => @import("linux/folder_watch.zig"),
    else => @compileError("Unsupported OS"),
};

pub const FolderWatch = struct {
    impl: impl.FolderWatch,

    /// Null while the folder can't be watched.
    pub fn open(allocator: std.mem.Allocator, dir: []const u8) ?FolderWatch {
        return .{ .impl = impl.FolderWatch.open(allocator, dir) orelse return null };
    }

    pub fn close(self: *FolderWatch) void {
        self.impl.close();
    }

    /// True from a change until `rearm`.
    pub fn hasChanged(self: *FolderWatch) bool {
        return self.impl.hasChanged();
    }

    /// Adds the names of the files created since the last `rearm`, allocated with `allocator`; false when some may be missing.
    pub fn addCreated(self: *const FolderWatch, allocator: std.mem.Allocator, names: *std.ArrayList([]const u8)) !bool {
        return self.impl.addCreated(allocator, names);
    }

    /// False once the watch is lost, e.g. its folder was deleted; the caller then `close`s it and opens another.
    pub fn rearm(self: *FolderWatch) bool {
        return self.impl.rearm();
    }
};
