//! macOS's splash: a borderless window centred on the primary screen's work area; main thread only.
const displays = @import("displays.zig");
const native = @import("native.zig");
const own_window = @import("own_window.zig");
const monitor_id = @import("../monitor_id.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

/// Null while the splash isn't showing.
var g_window: ?usize = null;

pub fn show(image: Canvas) !void {
    var buffer: [monitor_id.MAX_COUNT]displays.Screen = undefined;
    const screens = displays.list(&buffer);
    if (screens.len == 0) return error.MissingScreen;
    const work_area = screens[0].work;
    const width: i32 = @intCast(image.width);
    const height: i32 = @intCast(image.height);
    const window = try own_window.create(.{
        .rect = .fromSized(.{
            .left = work_area.left + @divTrunc(work_area.width() - width, 2),
            .top = work_area.top + @divTrunc(work_area.height() - height, 2),
            .width = width,
            .height = height,
        }),
        .title = "EVE-Maj Preview",
        .is_click_through = true,
    });
    g_window = window;
    native.maj_window_present(window, .fromCanvas(image), 255);
    own_window.show(window, true);
}

pub fn present(image: Canvas) !void {
    native.maj_window_present(g_window orelse return, .fromCanvas(image), 255);
}

pub fn close() void {
    native.maj_window_destroy(g_window orelse return);
    g_window = null;
}
