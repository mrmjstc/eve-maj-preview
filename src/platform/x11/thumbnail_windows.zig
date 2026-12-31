//! X11's thumbnail windows: a picture the Composite preview draws into and an ARGB overlay above it, popups the compositor blends or children of the stage, which blends them itself.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const argb_window = @import("argb_window.zig");
const displays = @import("displays.zig");
const popup_window = @import("popup_window.zig");
const ceiling = @import("ceiling.zig");
const thumbnail_stage = @import("thumbnail_stage.zig");
const topmost = @import("topmost.zig");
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

/// One of a pair's two windows: a popup, or a child of the stage where popups would cover the desktop's own menus.
const Layer = struct {
    window: xlib.Window,
    is_staged: bool,

    /// `stage`: the window `window` was made in; null for a popup.
    fn init(connection: *const Connection, window: xlib.Window, stage: ?xlib.Window, rect: geometry.Rect) !Layer {
        if (stage != null) try thumbnail_stage.add(connection, window, rect) else ceiling.keepClear(connection, window);
        return .{ .window = window, .is_staged = stage != null };
    }

    /// Before the window is destroyed.
    fn deinit(self: *Layer, connection: *const Connection) void {
        if (self.is_staged) thumbnail_stage.remove(connection, self.window) else ceiling.forget(connection, self.window);
    }

    fn isShown(self: Layer) bool {
        return if (self.is_staged) thumbnail_stage.isShown(self.window) else isMapped(self.window);
    }

    /// On top of the other thumbnails.
    fn show(self: Layer, connection: *const Connection) void {
        if (self.is_staged) thumbnail_stage.show(connection, self.window) else topmost.show(connection, self.window);
    }

    fn hide(self: Layer, connection: *const Connection) void {
        if (self.is_staged) return thumbnail_stage.hide(connection, self.window);
        _ = xlib.XUnmapWindow(connection.display, self.window);
    }

    fn raise(self: Layer, connection: *const Connection) void {
        if (self.is_staged) thumbnail_stage.raise(self.window) else topmost.raise(connection, self.window);
    }

    fn screenRect(self: Layer) ?geometry.Rect {
        return if (self.is_staged) thumbnail_stage.rectOf(self.window) else popupRect(self.window);
    }

    fn moveTo(self: Layer, connection: *const Connection, x: i32, y: i32, size: ?Size) void {
        if (self.is_staged) {
            const new_size = size orelse (thumbnail_stage.rectOf(self.window) orelse return).size();
            return thumbnail_stage.moveTo(connection, self.window, .fromSized(.{ .left = x, .top = y, .width = new_size.width, .height = new_size.height }));
        }
        if (size) |new_size| {
            _ = xlib.XMoveResizeWindow(connection.display, self.window, x, y, xlib.dimensionOf(new_size.width), xlib.dimensionOf(new_size.height));
        } else {
            _ = xlib.XMoveWindow(connection.display, self.window, x, y);
        }
    }

    fn resize(self: Layer, connection: *const Connection, size: Size) void {
        if (self.is_staged) {
            const rect = thumbnail_stage.rectOf(self.window) orelse return;
            return self.moveTo(connection, rect.left, rect.top, size);
        }
        _ = xlib.XResizeWindow(connection.display, self.window, xlib.dimensionOf(size.width), xlib.dimensionOf(size.height));
    }

    fn setOpacity(self: Layer, connection: *const Connection, opacity: u8) void {
        if (self.is_staged) thumbnail_stage.setOpacity(self.window, opacity) else popup_window.setOpacity(connection, self.window, opacity);
    }

    fn setClickThrough(self: Layer, connection: *const Connection, is_click_through: bool) void {
        if (self.is_staged) thumbnail_stage.setClickThrough(self.window, is_click_through) else popup_window.setClickThrough(connection, self.window, is_click_through);
    }
};

pub const Pair = struct {
    picture: Layer,
    overlay: Layer,
    /// The overlay's window, which present draws into.
    overlay_window: ArgbWindow,

    pub fn init(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        const connection = try currentConnection();
        const title = try allocator.dupeSentinel(u8, options.title orelse "", 0);
        defer allocator.free(title);
        const rect: geometry.Rect = .fromSized(.{ .left = options.x, .top = options.y, .width = options.size.width, .height = options.size.height });
        const stage = thumbnail_stage.parent(allocator, connection);
        const picture_window = try popup_window.create(connection, stage, rect.topLeft(), options.size, title.ptr);
        errdefer popup_window.destroy(connection, picture_window);
        var picture: Layer = try .init(connection, picture_window, stage, rect);
        errdefer picture.deinit(connection);
        var overlay_window: ArgbWindow = try .init(connection, rect.topLeft(), options.size, title.ptr, if (stage) |window| .{ .child = window } else .popup);
        errdefer overlay_window.deinit(connection);
        const overlay: Layer = try .init(connection, overlay_window.window, stage, rect);
        const pair: Pair = .{ .picture = picture, .overlay = overlay, .overlay_window = overlay_window };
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
        self.overlay.deinit(connection);
        self.overlay_window.deinit(connection);
        self.picture.deinit(connection);
        popup_window.destroy(connection, self.picture.window);
    }

    pub fn pictureWindow(self: *const Pair) OwnWindow {
        return handles.ownWindowOf(self.picture.window);
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        const x_window = handles.windowOf(window.windowId());
        return x_window == self.picture.window or x_window == self.overlay.window;
    }

    pub fn exists(self: *const Pair) bool {
        const connection = connection_mod.current() orelse return false;
        return connection.windowExists(self.picture.window) and connection.windowExists(self.overlay.window);
    }

    pub fn isShown(self: *const Pair) bool {
        return self.picture.isShown();
    }

    pub fn isShownAs(self: *const Pair, is_shown: bool) bool {
        return self.picture.isShown() == is_shown;
    }

    pub fn show(self: *const Pair, is_shown: bool) void {
        const connection = connection_mod.current() orelse return;
        if (self.picture.isShown() == is_shown) return;
        if (is_shown) {
            self.picture.show(connection);
            self.overlay.show(connection);
        } else {
            self.hide();
        }
    }

    pub fn showPictureAt(self: *const Pair, rect: geometry.Rect) void {
        const connection = connection_mod.current() orelse return;
        self.picture.moveTo(connection, rect.left, rect.top, rect.size());
        self.picture.show(connection);
    }

    pub fn showOverlayAt(self: *const Pair, rect: geometry.Rect) void {
        const connection = connection_mod.current() orelse return;
        self.overlay.moveTo(connection, rect.left, rect.top, rect.size());
        self.overlay.show(connection);
    }

    pub fn isOverlayShown(self: *const Pair) bool {
        return self.overlay.isShown();
    }

    pub fn hide(self: *const Pair) void {
        const connection = connection_mod.current() orelse return;
        self.overlay.hide(connection);
        self.picture.hide(connection);
    }

    pub fn screenRect(self: *const Pair) ?geometry.Rect {
        return self.picture.screenRect();
    }

    pub fn clientSize(self: *const Pair) ?Size {
        const rect = self.picture.screenRect() orelse return null;
        return rect.size();
    }

    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        const connection = connection_mod.current() orelse return;
        self.picture.moveTo(connection, x, y, size);
        self.overlay.moveTo(connection, x, y, size);
        self.overlay.raise(connection);
    }

    pub fn resize(self: *const Pair, size: Size) void {
        const connection = connection_mod.current() orelse return;
        self.picture.resize(connection, size);
    }

    pub fn setOpacity(self: *const Pair, opacity: u8) void {
        self.picture.setOpacity(connection_mod.current() orelse return, opacity);
    }

    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        const connection = connection_mod.current() orelse return;
        self.picture.setClickThrough(connection, is_click_through);
        self.overlay.setClickThrough(connection, is_click_through);
    }

    /// The server paints `color` itself, so a blank thumbnail needs no drawing of its own.
    pub fn setBackground(self: *const Pair, color: u32) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XSetWindowBackground(connection.display, self.picture.window, color & 0x00FF_FFFF);
    }

    pub fn repaint(self: *const Pair, color: u32) void {
        self.setBackground(color);
        const connection = connection_mod.current() orelse return;
        _ = xlib.XClearArea(connection.display, self.picture.window, 0, 0, 0, 0, 1);
        thumbnail_stage.noteDrawn(self.picture.window);
    }

    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        const connection = connection_mod.current() orelse return;
        const pixels = bitmap.canvas();
        self.overlay.resize(connection, .{ .width = @intCast(pixels.width), .height = @intCast(pixels.height) });
        self.overlay.setOpacity(connection, opacity);
        self.drawRows(connection, bitmap, .{ .top = 0, .bottom = pixels.height });
    }

    /// Skips the resize and opacity, which the caller has made sure are unchanged.
    pub fn presentRows(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8, rows: dirty_rows.Band) void {
        _ = opacity;
        self.drawRows(connection_mod.current() orelse return, bitmap, rows);
    }

    fn drawRows(self: *const Pair, connection: *const Connection, bitmap: *const OverlayBitmap, rows: dirty_rows.Band) void {
        // Debug only, as it's per render; the last frame stays up until the next one.
        self.overlay_window.presentRows(connection, bitmap.canvas(), rows) catch |err| slog.debug("Failed to present a thumbnail's overlay: {}", .{err});
        thumbnail_stage.noteDrawn(self.overlay.window);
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
        return @backingInt(self.picture.window);
    }

    fn setOnBoth(self: *const Pair, property: xlib.Atom, property_type: xlib.Atom, value: c_ulong) void {
        const connection = connection_mod.current() orelse return;
        for ([_]xlib.Window{ self.picture.window, self.overlay.window }) |window| {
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
        pair.picture.raise(connection);
        pair.overlay.raise(connection);
        return true;
    }

    pub fn show(self: *Batch, pair: *const Pair) bool {
        _ = self;
        pair.show(true);
        return true;
    }

    pub fn hide(self: *const Batch, pair: *const Pair) bool {
        _ = self;
        pair.show(false);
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

/// On the screen, which an override-redirect window's own geometry is already relative to.
fn popupRect(window: xlib.Window) ?geometry.Rect {
    const connection = connection_mod.current() orelse return null;
    var root: xlib.Window = undefined;
    var x: c_int = 0;
    var y: c_int = 0;
    var width: c_uint = 0;
    var height: c_uint = 0;
    var border_width: c_uint = 0;
    var depth: c_uint = 0;
    if (xlib.XGetGeometry(connection.display, window.drawable(), &root, &x, &y, &width, &height, &border_width, &depth) == 0) return null;
    return .fromSized(.{ .left = x, .top = y, .width = @intCast(width), .height = @intCast(height) });
}
