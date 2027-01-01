//! The app's one connection to the X server, the atoms it asks about, and reading window properties.
const std = @import("std");
const xlib = @import("xlib.zig");
const client_process = @import("client_process.zig");
const log = @import("../../log.zig");

const ProcessQuery = client_process.ProcessQuery;
const slog = log.Scoped("x11");

/// What the app always hears about the root; the ceiling adds its children moving while it needs that.
pub const ROOT_EVENT_MASK = xlib.PropertyChangeMask;

/// Longest property read, in 32-bit units: far past a client list or a title.
const MAX_PROPERTY_UNITS = 1024;
/// dialog/knots/host.zig gives the settings window this name too.
const APP_INSTANCE = "eve-maj-preview";
/// WM_CLASS's instance and class names, each ended by a NUL, which desktops group and remember the app's windows by.
const APP_CLASS = APP_INSTANCE ++ "\x00EVE-Maj Preview\x00";

pub const Atoms = struct {
    net_active_window: xlib.Atom,
    net_client_list: xlib.Atom,
    /// The same clients, bottom to top.
    net_client_list_stacking: xlib.Atom,
    net_close_window: xlib.Atom,
    /// How far the window manager's frame reaches past a client on each side.
    net_frame_extents: xlib.Atom,
    net_moveresize_window: xlib.Atom,
    net_restack_window: xlib.Atom,
    /// Names a window of the window manager's own, which has its name.
    net_supporting_wm_check: xlib.Atom,
    net_wm_icon: xlib.Atom,
    net_wm_moveresize: xlib.Atom,
    net_wm_name: xlib.Atom,
    /// Where nothing shows through a window, so the compositor needn't draw what's beneath.
    net_wm_opaque_region: xlib.Atom,
    net_wm_pid: xlib.Atom,
    net_wm_state: xlib.Atom,
    net_wm_state_fullscreen: xlib.Atom,
    net_wm_state_hidden: xlib.Atom,
    net_wm_state_maximized_horz: xlib.Atom,
    net_wm_state_maximized_vert: xlib.Atom,
    net_wm_state_above: xlib.Atom,
    net_wm_state_skip_pager: xlib.Atom,
    net_wm_state_skip_taskbar: xlib.Atom,
    /// On every virtual desktop.
    net_wm_state_sticky: xlib.Atom,
    /// When the user last used the window; 0 asks for it not to be focused as it's mapped.
    net_wm_user_time: xlib.Atom,
    /// The compositor's per-window opacity, which the X server itself ignores.
    net_wm_window_opacity: xlib.Atom,
    net_wm_window_type: xlib.Atom,
    net_wm_window_type_desktop: xlib.Atom,
    net_wm_window_type_dock: xlib.Atom,
    /// The current desktop's area without panels, for every desktop in turn.
    net_workarea: xlib.Atom,
    /// The app's own: the client a thumbnail window shows.
    source_window: xlib.Atom,
    utf8_string: xlib.Atom,
    wm_name: xlib.Atom,
    wm_protocols: xlib.Atom,
    wm_delete_window: xlib.Atom,
    motif_wm_hints: xlib.Atom,
    /// KDE's own: in neither Alt+Tab nor the Overview.
    kde_net_wm_state_skip_switcher: xlib.Atom,

    fn init(display: *xlib.Display) Atoms {
        return .{
            .net_active_window = xlib.XInternAtom(display, "_NET_ACTIVE_WINDOW", 0),
            .net_client_list = xlib.XInternAtom(display, "_NET_CLIENT_LIST", 0),
            .net_client_list_stacking = xlib.XInternAtom(display, "_NET_CLIENT_LIST_STACKING", 0),
            .net_close_window = xlib.XInternAtom(display, "_NET_CLOSE_WINDOW", 0),
            .net_frame_extents = xlib.XInternAtom(display, "_NET_FRAME_EXTENTS", 0),
            .net_moveresize_window = xlib.XInternAtom(display, "_NET_MOVERESIZE_WINDOW", 0),
            .net_restack_window = xlib.XInternAtom(display, "_NET_RESTACK_WINDOW", 0),
            .net_supporting_wm_check = xlib.XInternAtom(display, "_NET_SUPPORTING_WM_CHECK", 0),
            .net_wm_icon = xlib.XInternAtom(display, "_NET_WM_ICON", 0),
            .net_wm_moveresize = xlib.XInternAtom(display, "_NET_WM_MOVERESIZE", 0),
            .net_wm_name = xlib.XInternAtom(display, "_NET_WM_NAME", 0),
            .net_wm_opaque_region = xlib.XInternAtom(display, "_NET_WM_OPAQUE_REGION", 0),
            .net_wm_pid = xlib.XInternAtom(display, "_NET_WM_PID", 0),
            .net_wm_state = xlib.XInternAtom(display, "_NET_WM_STATE", 0),
            .net_wm_state_fullscreen = xlib.XInternAtom(display, "_NET_WM_STATE_FULLSCREEN", 0),
            .net_wm_state_hidden = xlib.XInternAtom(display, "_NET_WM_STATE_HIDDEN", 0),
            .net_wm_state_maximized_horz = xlib.XInternAtom(display, "_NET_WM_STATE_MAXIMIZED_HORZ", 0),
            .net_wm_state_maximized_vert = xlib.XInternAtom(display, "_NET_WM_STATE_MAXIMIZED_VERT", 0),
            .net_wm_state_above = xlib.XInternAtom(display, "_NET_WM_STATE_ABOVE", 0),
            .net_wm_state_skip_pager = xlib.XInternAtom(display, "_NET_WM_STATE_SKIP_PAGER", 0),
            .net_wm_state_skip_taskbar = xlib.XInternAtom(display, "_NET_WM_STATE_SKIP_TASKBAR", 0),
            .net_wm_state_sticky = xlib.XInternAtom(display, "_NET_WM_STATE_STICKY", 0),
            .net_wm_user_time = xlib.XInternAtom(display, "_NET_WM_USER_TIME", 0),
            .net_wm_window_opacity = xlib.XInternAtom(display, "_NET_WM_WINDOW_OPACITY", 0),
            .net_wm_window_type = xlib.XInternAtom(display, "_NET_WM_WINDOW_TYPE", 0),
            .net_wm_window_type_desktop = xlib.XInternAtom(display, "_NET_WM_WINDOW_TYPE_DESKTOP", 0),
            .net_wm_window_type_dock = xlib.XInternAtom(display, "_NET_WM_WINDOW_TYPE_DOCK", 0),
            .net_workarea = xlib.XInternAtom(display, "_NET_WORKAREA", 0),
            .source_window = xlib.XInternAtom(display, "_EVE_MAJ_SOURCE_WINDOW", 0),
            .utf8_string = xlib.XInternAtom(display, "UTF8_STRING", 0),
            .wm_name = xlib.XInternAtom(display, "WM_NAME", 0),
            .wm_protocols = xlib.XInternAtom(display, "WM_PROTOCOLS", 0),
            .wm_delete_window = xlib.XInternAtom(display, "WM_DELETE_WINDOW", 0),
            .motif_wm_hints = xlib.XInternAtom(display, "_MOTIF_WM_HINTS", 0),
            .kde_net_wm_state_skip_switcher = xlib.XInternAtom(display, "_KDE_NET_WM_STATE_SKIP_SWITCHER", 0),
        };
    }
};

/// A property's items as Xlib returned them; owns them.
pub const Property = struct {
    items: [*]u8,
    item_count: usize,

    /// Each item of a 32-bit property, which Xlib widens to a C long.
    pub fn longs(self: Property) []const c_ulong {
        const first: [*]const c_ulong = @ptrCast(@alignCast(self.items));
        return first[0..self.item_count];
    }

    /// For a property of type XA_ATOM.
    pub fn atoms(self: Property) []const xlib.Atom {
        return @ptrCast(self.longs());
    }

    /// For a property of type XA_WINDOW.
    pub fn windows(self: Property) []const xlib.Window {
        return @ptrCast(self.longs());
    }

    pub fn bytes(self: Property) []const u8 {
        return self.items[0..self.item_count];
    }

    pub fn deinit(self: *Property) void {
        _ = xlib.XFree(self.items);
    }
};

/// Main thread only.
pub const Connection = struct {
    display: *xlib.Display,
    root: xlib.Window,
    atoms: Atoms,
    /// Damage's first event code; null without the Composite and Damage extensions, which live previews need.
    damage_event_base: ?c_int,
    /// Null without X-Resource, or once its connection breaks.
    process_query: ?ProcessQuery,

    /// Opens the display DISPLAY names.
    pub fn open() !Connection {
        const display = xlib.XOpenDisplay(null) orelse return error.OpenDisplayFailed;
        // A window can close between a scan and a request about it; the default handler would end the process.
        _ = xlib.XSetErrorHandler(onXError);
        const root = xlib.XRootWindow(display, xlib.XDefaultScreen(display));
        // The window manager's client list changing is how new clients are noticed.
        _ = xlib.XSelectInput(display, root, ROOT_EVENT_MASK);
        // A held hotkey then repeats as presses alone, rather than release-press pairs that look like new presses.
        if (xlib.XkbSetDetectableAutoRepeat(display, 1, null) == 0) slog.warn("Failed to make key repeats detectable, so a held hotkey fires as fresh presses", .{});
        return .{ .display = display, .root = root, .atoms = .init(display), .damage_event_base = damageEventBase(display), .process_query = .open() };
    }

    pub fn close(self: *Connection) void {
        if (self.process_query) |query| query.close();
        _ = xlib.XCloseDisplay(self.display);
    }

    /// The socket to poll for events.
    pub fn fileDescriptor(self: *const Connection) c_int {
        return xlib.XConnectionNumber(self.display);
    }

    pub fn flush(self: *const Connection) void {
        _ = xlib.XFlush(self.display);
    }

    /// Waits for the server to handle every request sent so far; the first error they caused, or null.
    pub fn syncErrorCode(self: *const Connection) ?u8 {
        g_error_code = null;
        _ = xlib.XSync(self.display, 0);
        defer g_error_code = null;
        return g_error_code;
    }

    /// Whether an event is already read or waiting on the socket; sends queued requests if none was read.
    pub fn hasEvents(self: *const Connection) bool {
        return xlib.XPending(self.display) > 0;
    }

    /// Hands every event already read or waiting on the socket to `handle`.
    pub fn drainEvents(self: *const Connection, handle: *const fn (*xlib.XEvent) void) void {
        var event: xlib.XEvent = undefined;
        while (self.hasEvents()) {
            _ = xlib.XNextEvent(self.display, &event);
            handle(&event);
        }
    }

    /// False once the window has closed; asks the server, so it costs a round trip.
    pub fn windowExists(self: *const Connection, window: xlib.Window) bool {
        var root: xlib.Window = .none;
        var x: c_int = 0;
        var y: c_int = 0;
        var width: c_uint = 0;
        var height: c_uint = 0;
        var border_width: c_uint = 0;
        var depth: c_uint = 0;
        return xlib.XGetGeometry(self.display, window.drawable(), &root, &x, &y, &width, &height, &border_width, &depth) != 0;
    }

    /// The process the X server says owns `window`'s client; null if it can't tell.
    pub fn clientProcessId(self: *Connection, window: xlib.Window) ?u32 {
        const query = self.process_query orelse return null;
        const xid = std.math.cast(u32, @backingInt(window)) orelse return null;
        return query.processId(xid) catch |err| {
            slog.warn("Failed to ask the X server which process owns a window, so clients started from a Flatpak may not be found: {}", .{err});
            query.close();
            self.process_query = null;
            return null;
        };
    }

    /// Sends `destination` a message about `window`; `event_mask` picks which of its listeners get it, or the window's own app with none.
    pub fn sendClientMessage(self: *const Connection, destination: xlib.Window, event_mask: c_long, window: xlib.Window, message_type: xlib.Atom, data: [5]c_long) !void {
        var event: xlib.XEvent = .{ .xclient = .{
            .type = xlib.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = self.display,
            .window = window,
            .message_type = message_type,
            .format = 32,
            .data = data,
        } };
        if (xlib.XSendEvent(self.display, destination, 0, event_mask, &event) == 0) return error.SendEventFailed;
        self.flush();
    }

    /// Closes one of the app's own windows as the window manager's close button does.
    pub fn sendCloseRequest(self: *const Connection, window: xlib.Window) !void {
        try self.sendClientMessage(window, xlib.NoEventMask, window, self.atoms.wm_protocols, .{ self.atoms.wm_delete_window.toLong(), xlib.CurrentTime, 0, 0, 0 });
    }

    /// From the window manager or sendCloseRequest.
    pub fn isCloseRequest(self: *const Connection, message: *const xlib.XClientMessageEvent) bool {
        return message.message_type == self.atoms.wm_protocols and message.data[0] == self.atoms.wm_delete_window.toLong();
    }

    pub fn setAppClass(self: *const Connection, window: xlib.Window) void {
        _ = xlib.XChangeProperty(self.display, window, xlib.XA_WM_CLASS, xlib.XA_STRING, 8, xlib.PropModeReplace, APP_CLASS, APP_CLASS.len);
    }

    /// Whether `window` has the app's WM_CLASS, as every window it shows does.
    pub fn isOwnWindow(self: *const Connection, window: xlib.Window) bool {
        var class = self.property(window, xlib.XA_WM_CLASS, xlib.XA_STRING) orelse return false;
        defer class.deinit();
        const names = class.bytes();
        const instance_end = std.mem.findScalar(u8, names, 0) orelse names.len;
        return std.mem.eql(u8, names[0..instance_end], APP_INSTANCE);
    }

    /// Null if it's missing, empty, or not of `wanted_type` (AnyPropertyType takes any).
    pub fn property(self: *const Connection, window: xlib.Window, atom: xlib.Atom, wanted_type: xlib.Atom) ?Property {
        var actual_type: xlib.Atom = .none;
        var actual_format: c_int = 0;
        var item_count: c_ulong = 0;
        var bytes_after: c_ulong = 0;
        var data: ?[*]u8 = null;
        if (xlib.XGetWindowProperty(self.display, window, atom, 0, MAX_PROPERTY_UNITS, 0, wanted_type, &actual_type, &actual_format, &item_count, &bytes_after, &data) != xlib.Success) return null;
        const items = data orelse return null;
        if (item_count == 0) {
            _ = xlib.XFree(items);
            return null;
        }
        return .{ .items = items, .item_count = item_count };
    }
};

/// Set by setCurrent, for code the X server's events reach without a connection of its own; main thread only.
var g_connection: ?*Connection = null;
/// The first error since syncErrorCode cleared it; main thread only.
var g_error_code: ?u8 = null;

/// Main thread only; null once the connection closes.
pub fn setCurrent(connection: ?*Connection) void {
    g_connection = connection;
}

pub fn current() ?*Connection {
    return g_connection;
}

fn damageEventBase(display: *xlib.Display) ?c_int {
    var event_base: c_int = 0;
    var error_base: c_int = 0;
    if (xlib.XCompositeQueryExtension(display, &event_base, &error_base) == 0) {
        slog.warn("Failed to find the X server's Composite extension, so thumbnails can't show clients", .{});
        return null;
    }
    if (xlib.XDamageQueryExtension(display, &event_base, &error_base) == 0) {
        slog.warn("Failed to find the X server's Damage extension, so thumbnails can't show clients", .{});
        return null;
    }
    return event_base;
}

/// Debug, as a window closing between a scan and a request is routine.
fn onXError(_: ?*xlib.Display, event: *xlib.XErrorEvent) callconv(.c) c_int {
    if (g_error_code == null) g_error_code = event.error_code;
    slog.debug("X error {d} on request {d}.{d} for window {x}", .{ event.error_code, event.request_code, event.minor_code, event.resourceid });
    return 0;
}
