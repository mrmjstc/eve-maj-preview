//! The C heap, which malloc, FreeType and the graphics driver allocate from.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/heap.zig"),
    .linux => @import("linux/heap.zig"),
    .macos => @import("macos/heap.zig"),
    else => @compileError("Unsupported OS"),
};

/// Hands the OS the freed memory the heap keeps for reuse; call it after a burst, as the next allocations then cost more.
pub fn releaseUnused() void {
    impl.releaseUnused();
}
