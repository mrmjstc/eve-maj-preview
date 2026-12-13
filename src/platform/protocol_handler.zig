//! Registering this executable as the evemajpreview:// handler for the current user: a registry URL class on Windows, a desktop entry on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/protocol_handler.zig"),
    .linux => @import("linux/protocol_handler.zig"),
    else => @compileError("Unsupported OS"),
};

/// Registers again whenever the handler points elsewhere, so a moved executable takes it back; logs its own failures.
pub fn ensureRegistered(allocator: std.mem.Allocator, io: std.Io) void {
    impl.ensureRegistered(allocator, io);
}
