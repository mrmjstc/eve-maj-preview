//! X11's thumbnail windows: an override-redirect picture the Composite preview draws into, and an ARGB overlay above it, which the compositor blends.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const argb_window = @import("argb_window.zig");
const displays = @import("displays.zig");
const popup_window = @import("popup_window.zig");
const ceiling = @import("ceiling.zig");
const event_decoder = @import("event_decoder.zig");
const cursor = @import("../cursor.zig");
const monitor_id = @import("../monitor_id.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const thumbnail_windows = @import("../thumbnail_windows.zig");
const window_id = @import("../window_id.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
const CreateOptions = thumbnail_windows.CreateOptions;
const Handler = thumbnail_windows.Handler;
const MonitorId = monitor_id.MonitorId;
const NativeEvent = thumbnail_windows.NativeEvent;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const OwnWindow = window_id.OwnWindow;
const Size = geometry.Size;
const WindowId = window_id.WindowId;
const slog = log.Scoped("thumbnail_windows");

pub const DRAWS_WHILE_HIDDEN = false;

const Geometry = struct { x: i32, y: i32, width: i32, height: i32 };

pub const Pair = struct {
    picture: xlib.Window,
    overlay: ArgbWindow,

    pub fn init(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        const connection = try currentConnection();
        const title = try allocator.dupeSentinel(u8, options.title orelse "", 0);
        defer allocator.free(title);
        const position: geometry.Point = .{ .x = options.x, .y = options.y };
        const picture = try popup_window.create(connection, position, options.size, title.ptr);
        errdefer popup_window.destroy(connection, picture);
        const overlay: ArgbWindow = try .init(connection, position, options.size, title.ptr, .popup);
        const pair: Pair = .{ .picture = picture, .overlay = overlay };
        ceiling.keepClear(connection, picture);
        ceiling.keepClear(connection, overlay.window);
        if (options.source) |source| {
            const value: c_ulong = source.toInt();
            pair.setOnBoth(connection.atoms.source_window, xlib.XA_WINDOW, value);
        }
        pair.setOpacity(options.opacity);
        if (options.is_click_through) pair.setClickThrough(true);
        return pair;
    }

    pub fn deinit(self: *Pair) void {
        const connection = connection_mod.current() orelse return;
        ceiling.forget(connection, self.picture);
        ceiling.forget(connection, self.overlay.window);
        self.overlay.deinit(connection);
        popup_window.destroy(connection, self.picture);
    }

    pub fn pictureWindow(self: *const Pair) OwnWindow {
        return handles.ownWindowOf(self.picture);
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        const x_window = handles.windowOf(window.windowId());
        return x_window == self.picture or x_window == self.overlay.window;
    }

    pub fn exists(self: *const Pair) bool {
        const connection = connection_mod.current() orelse return false;
        return connection.windowExists(self.picture) and connection.windowExists(self.overlay.window);
    }

    pub fn isShown(self: *const Pair) bool {
        return isMapped(self.picture);
    }

    pub fn show(self: *const Pair, is_shown: bool) void {
        const connection = connection_mod.current() orelse return;
        if (isMapped(self.picture) == is_shown) return;
        if (is_shown) {
            _ = xlib.XMapRaised(connection.display, self.picture);
            _ = xlib.XMapRaised(connection.display, self.overlay.window);
        } else {
            self.hide();
        }
    }

    pub fn showPictureAt(self: *const Pair, rect: geometry.Rect) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMoveResizeWindow(connection.display, self.picture, rect.left, rect.top, dimensionOf(rect.width()), dimensionOf(rect.height()));
        _ = xlib.XMapRaised(connection.display, self.picture);
    }

    pub fn showOverlayAt(self: *const Pair, rect: geometry.Rect) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMoveResizeWindow(connection.display, self.overlay.window, rect.left, rect.top, dimensionOf(rect.width()), dimensionOf(rect.height()));
        _ = xlib.XMapRaised(connection.display, self.overlay.window);
    }

    pub fn isOverlayShown(self: *const Pair) bool {
        return isMapped(self.overlay.window);
    }

    pub fn hide(self: *const Pair) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XUnmapWindow(connection.display, self.overlay.window);
        _ = xlib.XUnmapWindow(connection.display, self.picture);
    }

    /// An override-redirect window's geometry is relative to the root, so it's already on screen.
    pub fn screenRect(self: *const Pair) ?geometry.Rect {
        const picture = geometryOf(self.picture) orelse return null;
        return .fromSized(.{ .left = picture.x, .top = picture.y, .width = picture.width, .height = picture.height });
    }

    pub fn clientSize(self: *const Pair) ?Size {
        const picture = geometryOf(self.picture) orelse return null;
        return .{ .width = picture.width, .height = picture.height };
    }

    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        const connection = connection_mod.current() orelse return;
        moveWindow(connection, self.picture, x, y, size);
        moveWindow(connection, self.overlay.window, x, y, size);
        _ = xlib.XRaiseWindow(connection.display, self.overlay.window);
    }

    pub fn resize(self: *const Pair, size: Size) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XResizeWindow(connection.display, self.picture, dimensionOf(size.width), dimensionOf(size.height));
    }

    /// Through the compositor, which reads _NET_WM_WINDOW_OPACITY; full opacity removes it.
    pub fn setOpacity(self: *const Pair, opacity: u8) void {
        popup_window.setOpacity(connection_mod.current() orelse return, self.picture, opacity);
    }

    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        const connection = connection_mod.current() orelse return;
        popup_window.setClickThrough(connection, self.picture, is_click_through);
        popup_window.setClickThrough(connection, self.overlay.window, is_click_through);
    }

    /// The server paints `color` itself, so a blank thumbnail needs no drawing of its own.
    pub fn setBackground(self: *const Pair, color: u32) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XSetWindowBackground(connection.display, self.picture, color & 0x00FF_FFFF);
    }

    pub fn repaint(self: *const Pair, color: u32) void {
        self.setBackground(color);
        const connection = connection_mod.current() orelse return;
        _ = xlib.XClearArea(connection.display, self.picture, 0, 0, 0, 0, 1);
    }

    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        const connection = connection_mod.current() orelse return;
        const pixels = bitmap.canvas();
        _ = xlib.XResizeWindow(connection.display, self.overlay.window, @intCast(pixels.width), @intCast(pixels.height));
        popup_window.setOpacity(connection, self.overlay.window, opacity);
        // Debug only, as it's per render; the last frame stays up until the next one.
        self.overlay.present(connection, pixels) catch |err| slog.debug("Failed to present a thumbnail's overlay: {}", .{err});
    }

    /// Skips the resize and opacity, which the caller has made sure are unchanged.
    pub fn presentRows(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8, rows: dirty_rows.Band) void {
        _ = opacity;
        const connection = connection_mod.current() orelse return;
        // Debug only, as it's per render; the last frame stays up until the next one.
        self.overlay.presentRows(connection, bitmap.canvas(), rows) catch |err| slog.debug("Failed to present a thumbnail's overlay rows: {}", .{err});
    }

    pub fn dpi(self: *const Pair) u32 {
        _ = self;
        return displays.dpi();
    }

    pub fn monitor(self: *const Pair) ?MonitorId {
        const rect = self.screenRect() orelse return null;
        return handles.monitorIdOf((displays.forRect(rect) orelse return null).name);
    }

    pub fn pictureId(self: *const Pair) usize {
        return @backingInt(self.picture);
    }

    fn setOnBoth(self: *const Pair, property: xlib.Atom, property_type: xlib.Atom, value: c_ulong) void {
        const connection = connection_mod.current() orelse return;
        for ([_]xlib.Window{ self.picture, self.overlay.window }) |window| {
            _ = xlib.XChangeProperty(connection.display, window, property, property_type, 32, xlib.PropModeReplace, std.mem.asBytes(&value), 1);
        }
    }
};

/// Applies each change at once, as X sends every request together when the event loop flushes anyway.
pub const Batch = struct {
    pub fn begin(pair_count: usize) ?Batch {
        if (pair_count == 0) return null;
        return .{};
    }

    pub fn place(self: *Batch, pair: *const Pair, x: i32, y: i32, size: ?Size) bool {
        _ = self;
        pair.moveTo(x, y, size);
        return true;
    }

    pub fn raise(self: *Batch, pair: *const Pair) bool {
        _ = self;
        const connection = connection_mod.current() orelse return false;
        _ = xlib.XRaiseWindow(connection.display, pair.picture);
        _ = xlib.XRaiseWindow(connection.display, pair.overlay.window);
        return true;
    }

    pub fn show(self: *Batch, pair: *const Pair) bool {
        _ = self;
        pair.show(true);
        return true;
    }

    pub fn end(self: *const Batch) void {
        _ = self;
    }
};

/// Set by registerClasses; X11 has no window classes, so input reaches it through handleNativeEvent.
var g_handler: ?Handler = null;

pub fn registerClasses(handler: Handler) !void {
    g_handler = handler;
}

pub fn unregisterHandler() void {
    g_handler = null;
}

pub fn handleNativeEvent(event: NativeEvent) void {
    const handler = g_handler orelse return;
    const own = handles.ownWindowOf(event.xany.window);
    const decoded = event_decoder.fromXEvent(event) orelse return;
    if (decoded == .paint) {
        handler.exposed(own);
        return;
    }
    if (!handler.input(own, decoded)) return;
    // X has no WM_SETCURSOR, so the cursor is picked again after each move.
    if (decoded == .pointer_move and !handler.input(own, .set_cursor)) cursor.reset(own.windowId());
}

pub fn sourceOf(window: OwnWindow) ?WindowId {
    const connection = connection_mod.current() orelse return null;
    var property = connection.property(handles.windowOf(window.windowId()), connection.atoms.source_window, xlib.XA_WINDOW) orelse return null;
    defer property.deinit();
    const values = property.windows();
    if (values.len == 0) return null;
    return handles.windowIdOf(values[0]);
}

fn currentConnection() !*Connection {
    return connection_mod.current() orelse error.MissingConnection;
}

fn isMapped(window: xlib.Window) bool {
    const connection = connection_mod.current() orelse return false;
    var attributes: xlib.XWindowAttributes = undefined;
    if (xlib.XGetWindowAttributes(connection.display, window, &attributes) == 0) return false;
    return attributes.map_state == xlib.IsViewable;
}

fn geometryOf(window: xlib.Window) ?Geometry {
    const connection = connection_mod.current() orelse return null;
    var root: xlib.Window = undefined;
    var x: c_int = 0;
    var y: c_int = 0;
    var width: c_uint = 0;
    var height: c_uint = 0;
    var border_width: c_uint = 0;
    var depth: c_uint = 0;
    if (xlib.XGetGeometry(connection.display, window.drawable(), &root, &x, &y, &width, &height, &border_width, &depth) == 0) return null;
    return .{ .x = x, .y = y, .width = @intCast(width), .height = @intCast(height) };
}

fn moveWindow(connection: *const Connection, window: xlib.Window, x: i32, y: i32, size: ?Size) void {
    if (size) |new_size| {
        _ = xlib.XMoveResizeWindow(connection.display, window, x, y, dimensionOf(new_size.width), dimensionOf(new_size.height));
    } else {
        _ = xlib.XMoveWindow(connection.display, window, x, y);
    }
}

/// X refuses a zero-sized window.
fn dimensionOf(length: i32) c_uint {
    return @intCast(@max(length, 1));
}
