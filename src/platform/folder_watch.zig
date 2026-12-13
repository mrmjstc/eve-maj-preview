//! Noticing files created in or renamed into a folder, without waiting: a change notification on Windows, inotify on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/folder_watch.zig"),
    .linux => @import("linux/folder_watch.zig"),
    else => @compileError("Unsupported OS"),
};

pub const FolderWatch = struct {
    impl: impl.FolderWatch,

    /// Null while the folder can't be watched.
    pub fn start(allocator: std.mem.Allocator, dir: []const u8) ?FolderWatch {
        return .{ .impl = impl.FolderWatch.start(allocator, dir) orelse return null };
    }

    pub fn stop(self: *const FolderWatch) void {
        self.impl.stop();
    }

    /// True from a change until `rearm`.
    pub fn hasChanged(self: *FolderWatch) bool {
        return self.impl.hasChanged();
    }

    /// False once the watch is lost, e.g. its folder was deleted; the caller then `stop`s it and starts another.
    pub fn rearm(self: *FolderWatch) bool {
        return self.impl.rearm();
    }
};
