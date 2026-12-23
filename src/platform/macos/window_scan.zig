//! macOS's side of finding client windows: the window server's list, each window's process, and its renames, minimizes and end through Accessibility.
const std = @import("std");
const native = @import("native.zig");
const window_choice = @import("window_choice.zig");
const window_id = @import("../window_id.zig");
const window_scan = @import("../window_scan.zig");

const Reports = window_scan.Reports;
const WindowId = window_id.WindowId;

pub const HAS_CLASS_NAMES = false;
/// What the bundle's own executable starts in its place.
pub const EVE_EXECUTABLE_NAME = "EVE.app/Contents/Resources/build/bin64/exefile";
pub const MAX_CLASS_NAME_LENGTH = 64;
/// PROC_PIDPATHINFO_MAXSIZE.
pub const MAX_PATH_LENGTH = 4096;
pub const MAX_DISPLAY_TITLE_LENGTH = 1024;
/// Far past the ordinary windows of a busy desktop.
const MAX_WINDOWS = 1024;

/// Hears one window; without the Accessibility permission, only its process's end.
pub const ProcessWatch = struct {
    window: WindowId,
    hears_window: bool,

    pub fn open(window: WindowId, _: u32) ProcessWatch {
        return .{ .window = window, .hears_window = native.maj_client_watch(window.toInt()) };
    }

    pub fn close(self: ProcessWatch) void {
        native.maj_client_unwatch(self.window.toInt());
    }

    pub fn hearsRenames(self: ProcessWatch) bool {
        return self.hears_window;
    }

    pub fn hearsDestroys(self: ProcessWatch) bool {
        return self.hears_window;
    }

    pub fn hearsMinimizes(self: ProcessWatch) bool {
        return self.hears_window;
    }
};

/// Set by setReports; main thread only.
var g_reports: ?Reports = null;

pub fn setReports(reports: ?Reports) void {
    g_reports = reports;
    native.maj_client_reports(if (reports == null) null else onReport);
}

pub fn forEachTopLevel(context: *anyopaque, visit: *const fn (*anyopaque, WindowId) void) !void {
    var buffer: [MAX_WINDOWS]native.ClientWindow = undefined;
    const windows = buffer[0..native.maj_client_windows(&buffer, buffer.len)];
    for (windows, 0..) |window, index| {
        if (window_choice.isCandidate(windows, index)) visit(context, .fromInt(window.window));
    }
}

/// A minimized one too, as on Windows; forEachTopLevel leaves the hidden ones out.
pub fn isShown(_: WindowId) bool {
    return true;
}

/// Always null: macOS has no window class names.
pub fn className(_: WindowId, _: *[MAX_CLASS_NAME_LENGTH:0]u8) ?[]const u8 {
    return null;
}

pub fn processId(window: WindowId) u32 {
    var found: native.ClientWindow = undefined;
    if (!native.maj_client_window(window.toInt(), &found)) return 0;
    return @intCast(@max(found.process_id, 0));
}

pub fn executablePath(process_id: u32, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    const length = native.maj_process_path(std.math.cast(i32, process_id) orelse return null, buffer, buffer.len);
    return if (length == 0) null else buffer[0..length];
}

/// Missing without the Screen Recording permission too, which titles need.
pub fn title(window: WindowId, buffer: []u8) anyerror![]const u8 {
    const length = native.maj_client_title(window.toInt(), buffer.ptr, buffer.len);
    return if (length == 0) error.MissingWindowTitle else buffer[0..length];
}

pub fn displayTitle(window: WindowId, buffer: *[MAX_DISPLAY_TITLE_LENGTH]u8) ?[]const u8 {
    return title(window, buffer) catch null;
}

pub fn processStartSeconds(process_id: u32) ?i64 {
    const seconds = native.maj_process_start_seconds(std.math.cast(i32, process_id) orelse return null);
    return if (seconds == 0) null else seconds;
}

fn onReport(event: native.ClientEvent, window: usize) callconv(.c) void {
    const reports = g_reports orelse return;
    const report = switch (event) {
        .renamed => reports.renamed,
        .minimized => reports.minimized,
        .destroyed => reports.destroyed,
    };
    report(.fromInt(window));
}
