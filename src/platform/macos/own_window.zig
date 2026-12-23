//! Making and moving the app's own windows, whose rects AppKit only sets whole.
const native = @import("native.zig");
const geometry = @import("../../util/geometry.zig");

const Rect = geometry.Rect;
const Size = geometry.Size;

/// Hidden until shown.
pub fn create(options: native.WindowOptions) !usize {
    const window = native.maj_window_create(options);
    return if (window == 0) error.CreateWindowFailed else window;
}

pub fn rect(window: usize) ?Rect {
    var found: Rect = undefined;
    return if (native.maj_window_rect(window, &found)) found else null;
}

/// A null `size` keeps the window's.
pub fn moveTo(window: usize, top_left: geometry.Point, size: ?Size) void {
    const new_size = size orelse (rect(window) orelse return).size();
    native.maj_window_set_rect(window, .fromSized(.{ .left = top_left.x, .top = top_left.y, .width = new_size.width, .height = new_size.height }));
}

/// Keeps the top-left corner.
pub fn resize(window: usize, size: Size) void {
    const found = rect(window) orelse return;
    moveTo(window, found.topLeft(), size);
}

pub fn show(window: usize, is_shown: bool) void {
    native.maj_window_show(window, is_shown);
}
