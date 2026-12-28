//! Windows' process heaps.
const win32 = @import("win32.zig");

pub fn releaseUnused() void {
    const information: win32.HEAP_OPTIMIZE_RESOURCES_INFORMATION = .{};
    // A null heap means every heap in the process.
    _ = win32.HeapSetInformation(null, win32.HeapOptimizeResources, &information, @sizeOf(win32.HEAP_OPTIMIZE_RESOURCES_INFORMATION));
}
