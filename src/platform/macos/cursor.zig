//! macOS's pointer shape, which is the whole screen's until something else sets it.
const native = @import("native.zig");
const cursor = @import("../cursor.zig");
const window_id = @import("../window_id.zig");

const Shape = cursor.Shape;
const WindowId = window_id.WindowId;

pub fn show(_: WindowId, shape: Shape) bool {
    native.maj_cursor_set(switch (shape) {
        .hand => .hand,
        .crosshair => .crosshair,
        .move => .move,
        .help => .help,
    });
    return true;
}

pub fn reset(_: WindowId) void {
    native.maj_cursor_set(.arrow);
}
