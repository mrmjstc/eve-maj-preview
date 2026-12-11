//! Spotting a double click among the presses a panel handles itself, on a part the OS doesn't drag for it.
const clock = @import("../platform/clock.zig");
const input_state = @import("../platform/input_state.zig");
const window_event = @import("../platform/window_event.zig");

const Point = window_event.Point;

/// How far apart a double click's two presses may land.
const SLOP_PX = 4;

const Press = struct { ms: u64, point: Point };

/// Main thread only.
pub const DoubleClick = struct {
    last_press: ?Press = null,

    /// Records a press; whether it completes a double click with the last one.
    pub fn isDoubleClick(self: *DoubleClick, point: Point) bool {
        const now_ms = clock.Ticks.now().ms;
        const previous = self.last_press;
        self.last_press = .{ .ms = now_ms, .point = point };
        const last = previous orelse return false;
        if (now_ms -| last.ms > input_state.doubleClickMs()) return false;
        if (@abs(point.x - last.point.x) > SLOP_PX or @abs(point.y - last.point.y) > SLOP_PX) return false;
        // Cleared, so a third press starts a new double click rather than completing another.
        self.last_press = null;
        return true;
    }
};
