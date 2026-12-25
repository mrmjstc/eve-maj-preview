//! X11's side of finding client windows: the window manager's client list, each window's process from the X server or _NET_WM_PID, then /proc, and its rename, minimize and close events.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const window_states = @import("window_states.zig");
const proc = @import("../linux/proc.zig");
const window_id = @import("../window_id.zig");
const window_scan = @import("../window_scan.zig");
const log = @import("../../log.zig");

const Reports = window_scan.Reports;
const WindowId = window_id.WindowId;
const slog = log.Scoped("window_scan");

pub const HAS_CLASS_NAMES = false;
pub const MAX_CLASS_NAME_LENGTH = 64;
/// Long enough for a Wine program's Windows path.
pub const MAX_PATH_LENGTH = 4096;
pub const MAX_DISPLAY_TITLE_LENGTH = 1024;

/// Hears one window being renamed, minimized or closed; handleEvent reports what the X server sends for it.
pub const ProcessWatch = struct {
    window: WindowId,

    /// `process_id` isn't needed: X11 hands out events per window.
    pub fn open(window: WindowId, process_id: u32) ProcessWatch {
        _ = process_id;
        if (connection_mod.current()) |connection| {
            _ = xlib.XSelectInput(connection.display, window.toInt(), xlib.PropertyChangeMask | xlib.StructureNotifyMask);
            window_states.watch(connection, window.toInt());
        }
        return .{ .window = window };
    }

    pub fn close(self: ProcessWatch) void {
        window_states.unwatch(self.window.toInt());
        const connection = connection_mod.current() orelse return;
        _ = xlib.XSelectInput(connection.display, self.window.toInt(), xlib.NoEventMask);
    }

    pub fn hearsRenames(self: ProcessWatch) bool {
        _ = self;
        return true;
    }

    pub fn hearsDestroys(self: ProcessWatch) bool {
        _ = self;
        return true;
    }

    pub fn hearsMinimizes(self: ProcessWatch) bool {
        _ = self;
        return true;
    }
};

/// Set by setReports, for handleEvent alone.
var g_reports: ?Reports = null;

pub fn setReports(reports: ?Reports) void {
    g_reports = reports;
}

/// Reports a watched window's rename, minimize, restore or close; the main loop hands it every X event.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const connection = connection_mod.current() orelse return;
    window_states.handleEvent(connection, event);
    const reports = g_reports orelse return;
    switch (event.type) {
        xlib.PropertyNotify => {
            const atom = event.xproperty.atom;
            if (atom == connection.atoms.net_wm_name or atom == connection.atoms.wm_name) reports.renamed(.fromInt(event.xproperty.window));
        },
        // A minimized window is unmapped, and mapped again when it's restored.
        xlib.UnmapNotify, xlib.MapNotify => reports.minimized(.fromInt(event.xdestroywindow.window)),
        xlib.DestroyNotify => reports.destroyed(.fromInt(event.xdestroywindow.window)),
        else => {},
    }
}

/// The window manager's clients, front to back, or in its own order if it doesn't publish their stacking.
pub fn forEachTopLevel(context: *anyopaque, visit: *const fn (*anyopaque, WindowId) void) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    var published_stacking = connection.property(connection.root, connection.atoms.net_client_list_stacking, xlib.XA_WINDOW);
    if (published_stacking) |*stacking| {
        defer stacking.deinit();
        var it = std.mem.reverseIterator(stacking.longs());
        while (it.next()) |window| visit(context, .fromInt(window));
        return;
    }
    var clients = connection.property(connection.root, connection.atoms.net_client_list, xlib.XA_WINDOW) orelse return error.MissingClientList;
    defer clients.deinit();
    for (clients.longs()) |window| visit(context, .fromInt(window));
}

/// Every managed client counts, minimized ones too, as Windows counts a minimized window visible.
pub fn isShown(window: WindowId) bool {
    _ = window;
    return true;
}

/// Always null: X11 has no Windows class names.
pub fn className(window: WindowId, buffer: *[MAX_CLASS_NAME_LENGTH:0]u8) ?[]const u8 {
    _ = window;
    _ = buffer;
    return null;
}

/// The X server's answer first, as _NET_WM_PID is the ID inside a Flatpak's own process namespace, which /proc doesn't know; 0 if neither says.
pub fn processId(window: WindowId) u32 {
    const connection = connection_mod.current() orelse return 0;
    if (connection.clientProcessId(window.toInt())) |process_id| return process_id;
    var property = connection.property(window.toInt(), connection.atoms.net_wm_pid, xlib.XA_CARDINAL) orelse return 0;
    defer property.deinit();
    return std.math.cast(u32, property.longs()[0]) orelse 0;
}

/// The program the process runs, a Windows path to the .exe for a Wine one.
pub fn executablePath(process_id: u32, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    if (process_id == 0) return null;
    return proc.program(process_id, buffer);
}

/// _NET_WM_NAME's UTF-8, else WM_NAME, cut to fit `buffer`.
pub fn title(window: WindowId, buffer: []u8) ![]const u8 {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    var name = connection.property(window.toInt(), connection.atoms.net_wm_name, connection.atoms.utf8_string) orelse
        connection.property(window.toInt(), connection.atoms.wm_name, xlib.AnyPropertyType) orelse return error.MissingWindowTitle;
    defer name.deinit();
    const length = @min(name.item_count, buffer.len);
    @memcpy(buffer[0..length], name.bytes()[0..length]);
    return buffer[0..length];
}

/// Null for a window without a title, or an old WM_NAME that isn't UTF-8.
pub fn displayTitle(window: WindowId, buffer: *[MAX_DISPLAY_TITLE_LENGTH]u8) ?[]const u8 {
    const text = title(window, buffer) catch |err| switch (err) {
        error.MissingWindowTitle => return null,
        error.MissingConnection => {
            slog.warn("Failed to read a window's title: {}", .{err});
            return null;
        },
    };
    return if (std.unicode.utf8ValidateSlice(text)) text else null;
}

pub fn processStartSeconds(process_id: u32) ?i64 {
    return proc.startSeconds(process_id);
}
