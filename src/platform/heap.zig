//! The C heap, which malloc, FreeType and the graphics driver allocate from.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/heap.zig"),
    .linux => @import("linux/heap.zig"),
    else => @compileError("Unsupported OS"),
};

/// Gives freed memory the heap keeps for reuse back to the OS; for after a burst, as the next allocations then cost more.
pub fn releaseUnused() void {
    impl.releaseUnused();
}
