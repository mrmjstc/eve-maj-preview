//! X11's side of finding client windows: the window manager's client list, each window's process from the X server or _NET_WM_PID, then /proc, and its rename, minimize and close events.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const window_states = @import("window_states.zig");
const proc = @import("../linux/proc.zig");
const window_id = @import("../window_id.zig");
const window_scan = @import("../window_scan.zig");

const Connection = connection_mod.Connection;
const Reports = window_scan.Reports;
const WindowId = window_id.WindowId;

pub const HAS_CLASS_NAMES = false;
pub const MAX_CLASS_NAME_LENGTH = 64;
/// Long enough for a Wine program's Windows path.
pub const MAX_PATH_LENGTH = 4096;
pub const MAX_DISPLAY_TITLE_LENGTH = 1024;

const Clients = struct {
    /// Owned; freed in forgetClients.
    property: connection_mod.Property,
    /// Bottom to top, rather than in the window manager's own order.
    is_stacking: bool,
};

/// Hears one window being renamed, minimized or closed; handleEvent reports what the X server sends for it.
pub const ProcessWatch = struct {
    window: WindowId,

    /// `process_id` isn't needed: X11 hands out events per window.
    pub fn open(window: WindowId, process_id: u32) ProcessWatch {
        _ = process_id;
        if (connection_mod.current()) |connection| {
            _ = xlib.XSelectInput(connection.display, handles.windowOf(window), xlib.PropertyChangeMask | xlib.StructureNotifyMask);
            window_states.watch(connection, handles.windowOf(window));
        }
        return .{ .window = window };
    }

    pub fn close(self: ProcessWatch) void {
        window_states.unwatch(handles.windowOf(self.window));
        const connection = connection_mod.current() orelse return;
        _ = xlib.XSelectInput(connection.display, handles.windowOf(self.window), xlib.NoEventMask);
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
/// The window manager's clients as forEachTopLevel last read them, freed once it changes them; main thread only.
var g_clients: ?Clients = null;

pub fn setReports(reports: ?Reports) void {
    g_reports = reports;
}

/// Reports a watched window's rename, minimize, restore or close; the main loop hands it every X event.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const connection = connection_mod.current() orelse return;
    window_states.handleEvent(connection, event);
    if (event.type == xlib.PropertyNotify and event.xproperty.window == connection.root) forgetClients(connection, event.xproperty.atom);
    const reports = g_reports orelse return;
    switch (event.type) {
        xlib.PropertyNotify => {
            const atom = event.xproperty.atom;
            if (atom == connection.atoms.net_wm_name or atom == connection.atoms.wm_name) reports.renamed(reports.context, handles.windowIdOf(event.xproperty.window));
        },
        // A minimized window is unmapped, and mapped again when it's restored.
        xlib.UnmapNotify, xlib.MapNotify => reports.minimized(reports.context, handles.windowIdOf(event.xdestroywindow.window)),
        xlib.DestroyNotify => reports.destroyed(reports.context, handles.windowIdOf(event.xdestroywindow.window)),
        else => {},
    }
}

/// The window manager's clients, front to back, or in its own order if it doesn't publish their stacking.
pub fn forEachTopLevel(context: *anyopaque, visit: *const fn (*anyopaque, WindowId) void) !void {
    if (g_clients == null) g_clients = try readClients(connection_mod.current() orelse return error.MissingConnection);
    const clients = g_clients.?;
    if (!clients.is_stacking) {
        for (clients.property.windows()) |window| visit(context, handles.windowIdOf(window));
        return;
    }
    var from_top = std.mem.reverseIterator(clients.property.windows());
    while (from_top.next()) |window| visit(context, handles.windowIdOf(window));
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
    if (connection.clientProcessId(handles.windowOf(window))) |process_id| return process_id;
    var property = connection.property(handles.windowOf(window), connection.atoms.net_wm_pid, xlib.XA_CARDINAL) orelse return 0;
    defer property.deinit();
    return std.math.cast(u32, property.longs()[0]) orelse 0;
}

/// The program the process runs, a Windows path to the .exe for a Wine one.
pub fn executablePath(process_id: u32, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    if (process_id == 0) return null;
    return proc.program(process_id, buffer);
}

/// _NET_WM_NAME's UTF-8, else WM_NAME, cut to fit `buffer`.
pub fn title(window: WindowId, buffer: []u8) ?[]const u8 {
    const connection = connection_mod.current() orelse return null;
    var name = connection.property(handles.windowOf(window), connection.atoms.net_wm_name, connection.atoms.utf8_string) orelse
        connection.property(handles.windowOf(window), connection.atoms.wm_name, xlib.AnyPropertyType) orelse return null;
    defer name.deinit();
    const length = @min(name.item_count, buffer.len);
    @memcpy(buffer[0..length], name.bytes()[0..length]);
    return buffer[0..length];
}

/// Null for a window without a title, or an old WM_NAME that isn't UTF-8.
pub fn displayTitle(window: WindowId, buffer: *[MAX_DISPLAY_TITLE_LENGTH]u8) ?[]const u8 {
    const text = title(window, buffer) orelse return null;
    return if (std.unicode.utf8ValidateSlice(text)) text else null;
}

pub fn processStartSeconds(process_id: u32) ?i64 {
    return proc.startSeconds(process_id);
}

fn readClients(connection: *const Connection) !Clients {
    if (connection.property(connection.root, connection.atoms.net_client_list_stacking, xlib.XA_WINDOW)) |stacking| return .{ .property = stacking, .is_stacking = true };
    const listed = connection.property(connection.root, connection.atoms.net_client_list, xlib.XA_WINDOW) orelse return error.MissingClientList;
    return .{ .property = listed, .is_stacking = false };
}

/// Does nothing unless `atom`, the root's changed property, is one of the lists they're read from.
fn forgetClients(connection: *const Connection, atom: xlib.Atom) void {
    if (atom != connection.atoms.net_client_list_stacking and atom != connection.atoms.net_client_list) return;
    if (g_clients) |*clients| clients.property.deinit();
    g_clients = null;
}
