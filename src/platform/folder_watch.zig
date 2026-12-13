//! Noticing files created in or renamed into a folder, without waiting: a change notification on Windows, inotify on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/folder_watch.zig"),
    .linux => @import("linux/folder_watch.zig"),
    else => @compileError("Unsupported OS"),
};

/// `start(allocator, dir)`: null while the folder can't be watched.
/// `hasChanged`: true from a change until `rearm`.
/// `rearm`: false once the watch is lost, e.g. its folder was deleted; the caller then `stop`s it and starts another.
pub const FolderWatch = impl.FolderWatch;
