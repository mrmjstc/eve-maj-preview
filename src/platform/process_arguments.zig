//! The arguments other running programs were started with: from Windows' record of each process, /proc on Linux or the kernel's on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/process_arguments.zig"),
    .linux => @import("linux/process_arguments.zig"),
    .macos => @import("macos/process_arguments.zig"),
    else => @compileError("Unsupported OS"),
};

/// One program's arguments, which can hold secrets such as a login token.
pub const Arguments = struct {
    /// Owned; only the first `length` bytes are written.
    buffer: []u8,
    /// Each argument is ended by a NUL.
    length: usize,

    /// Wipes them first.
    pub fn deinit(self: *Arguments, allocator: std.mem.Allocator) void {
        std.crypto.secureZero(u8, self.buffer);
        allocator.free(self.buffer);
    }

    /// Borrows from `self`; skips empty arguments.
    pub fn iterate(self: *const Arguments) std.mem.TokenIterator(u8, .scalar) {
        return std.mem.tokenizeScalar(u8, self.buffer[0..self.length], 0);
    }
};

/// Every process running a program of this file name (its path's last parts, on macOS), in any case, whether or not it has a window; caller frees. Doesn't log.
pub fn findProcesses(allocator: std.mem.Allocator, executable_name: []const u8) ![]u32 {
    return impl.findProcesses(allocator, executable_name);
}

/// Fails for a process that has ended or belongs to another user; doesn't log.
pub fn read(allocator: std.mem.Allocator, process_id: u32) !Arguments {
    return impl.read(allocator, process_id);
}
