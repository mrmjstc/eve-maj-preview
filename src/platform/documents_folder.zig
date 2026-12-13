//! The Documents folder EVE logs into: Windows' own, or a Wine or Proton prefix's on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/documents_folder.zig"),
    .linux => @import("linux/documents_folder.zig"),
    else => @compileError("Unsupported OS"),
};

/// Null, logged, when it can't be found, as on Linux without HOME; caller owns it.
pub fn find(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) !?[]u8 {
    return impl.find(allocator, environ_map);
}

/// The Documents of client `process_id`'s prefix once EVE has logged there, and always null on Windows; caller owns it.
pub fn findForProcess(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map, process_id: u32) !?[]u8 {
    return impl.findForProcess(allocator, environ_map, process_id);
}
