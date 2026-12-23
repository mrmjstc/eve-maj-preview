//! macOS's foreground watch: the workspace's notice that another app became active.
const native = @import("native.zig");
const foreground_watch = @import("../foreground_watch.zig");

const Handler = foreground_watch.Handler;

pub const ForegroundWatch = struct {
    pub fn open(handler: Handler) !ForegroundWatch {
        g_handler = handler;
        if (!native.maj_foreground_watch(onChanged)) return error.WatchFailed;
        return .{};
    }

    pub fn close(_: *ForegroundWatch) void {
        g_handler = null;
        _ = native.maj_foreground_watch(null);
    }
};

/// Main thread only.
var g_handler: ?Handler = null;

fn onChanged() callconv(.c) void {
    const handler = g_handler orelse return;
    handler(.foreground());
}
