//! The Documents folder EVE logs into: the user's own on Windows and macOS, or a Wine or Proton prefix's on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/documents_folder.zig"),
    .linux => @import("linux/documents_folder.zig"),
    .macos => @import("macos/documents_folder.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether findForProcess can find a client's own folder; false on Windows and macOS, where find is already the client's.
pub const FINDS_CLIENT_FOLDERS: bool = impl.FINDS_CLIENT_FOLDERS;

/// Null, logged, when it can't be found, as on Linux without HOME; caller owns it.
pub fn find(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) !?[]u8 {
    return impl.find(allocator, environ_map);
}

/// The Documents of client `process_id`'s prefix once EVE has logged there, and always null on Windows and macOS; caller owns it.
pub fn findForProcess(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map, process_id: u32) !?[]u8 {
    return impl.findForProcess(allocator, environ_map, process_id);
}
