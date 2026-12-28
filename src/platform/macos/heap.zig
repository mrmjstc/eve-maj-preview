//! macOS's heap, which keeps freed memory until the system runs short of it.
extern fn malloc_zone_pressure_relief(zone: ?*anyopaque, goal: usize) usize;

pub fn releaseUnused() void {
    // Every zone, and as much as each can give back.
    _ = malloc_zone_pressure_relief(null, 0);
}
