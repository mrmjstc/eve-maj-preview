//! X11's thumbnail windows: an override-redirect picture the Composite preview draws into, and an ARGB overlay above it, which the compositor blends.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const argb_window = @import("argb_window.zig");
const displays = @import("displays.zig");
const popup_window = @import("popup_window.zig");
const win32 = @import("../win32.zig");
const monitor_id = @import("../monitor_id.zig");
const text = @import("../text.zig");
const thumbnail_windows = @import("../thumbnail_windows.zig");
const window_id = @import("../window_id.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Canvas = pixel_buffer.Canvas;
const Connection = connection_mod.Connection;
const CreateOptions = thumbnail_windows.CreateOptions;
const MonitorId = monitor_id.MonitorId;
const Size = thumbnail_windows.Size;
const WindowId = window_id.WindowId;
const slog = log.Scoped("thumbnail_windows");

pub const OwnWindow = xlib.Window;

/// X11 has no window classes or procedures; input reaches the pair through the event loop.
pub const Procs = struct {};

const Geometry = struct { x: i32, y: i32, width: i32, height: i32 };

pub const Pair = struct {
    picture: xlib.Window,
    overlay: ArgbWindow,

    /// Both hidden until shown.
    pub fn create(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        const connection = try currentConnection();
        const title = try allocator.dupeSentinel(u8, options.title orelse "", 0);
        defer allocator.free(title);
        const position: popup_window.Position = .{ .x = options.x, .y = options.y };
        const picture = try popup_window.create(connection, position, options.size, title.ptr);
        errdefer popup_window.destroy(connection, picture);
        const overlay: ArgbWindow = try .create(connection, position, options.size, title.ptr);
        const pair: Pair = .{ .picture = picture, .overlay = overlay };
        if (options.source) |source| {
            const value: c_ulong = source.toInt();
            pair.setOnBoth(connection.atoms.source_window, xlib.XA_WINDOW, value);
        }
        pair.setOpacity(options.opacity);
        if (options.is_click_through) pair.setClickThrough(true);
        return pair;
    }

    pub fn destroy(self: *const Pair) void {
        const connection = connection_mod.current() orelse return;
        self.overlay.destroy(connection);
        popup_window.destroy(connection, self.picture);
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        return window == self.picture or window == self.overlay.window;
    }

    pub fn exists(self: *const Pair) bool {
        const connection = connection_mod.current() orelse return false;
        return connection.windowExists(self.picture) and connection.windowExists(self.overlay.window);
    }

    /// Asks the server, so it's a round trip.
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

    pub fn showPictureAt(self: *const Pair, rect: win32.RECT) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMoveResizeWindow(connection.display, self.picture, rect.left, rect.top, dimensionOf(rect.right - rect.left), dimensionOf(rect.bottom - rect.top));
        _ = xlib.XMapRaised(connection.display, self.picture);
    }

    pub fn showOverlayAt(self: *const Pair, rect: win32.RECT) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMoveResizeWindow(connection.display, self.overlay.window, rect.left, rect.top, dimensionOf(rect.right - rect.left), dimensionOf(rect.bottom - rect.top));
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
    pub fn screenRect(self: *const Pair) ?win32.RECT {
        const geometry = geometryOf(self.picture) orelse return null;
        return .{ .left = geometry.x, .top = geometry.y, .right = geometry.x + geometry.width, .bottom = geometry.y + geometry.height };
    }

    pub fn clientSize(self: *const Pair) ?Size {
        const geometry = geometryOf(self.picture) orelse return null;
        return .{ .width = geometry.width, .height = geometry.height };
    }

    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        const connection = connection_mod.current() orelse return;
        moveWindow(connection, self.picture, x, y, size);
        moveWindow(connection, self.overlay.window, x, y, size);
        _ = xlib.XRaiseWindow(connection.display, self.overlay.window);
    }

    /// The picture only; the overlay follows on its next present.
    pub fn resize(self: *const Pair, size: Size) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XResizeWindow(connection.display, self.picture, dimensionOf(size.width), dimensionOf(size.height));
    }

    /// Through the compositor, which reads _NET_WM_WINDOW_OPACITY; full opacity removes it.
    pub fn setOpacity(self: *const Pair, opacity: u8) void {
        setWindowOpacity(self.picture, opacity);
    }

    /// An empty input shape lets clicks through to whatever is beneath.
    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        const connection = connection_mod.current() orelse return;
        const region = if (is_click_through) xlib.XFixesCreateRegion(connection.display, null, 0) else xlib.None;
        defer if (region != xlib.None) xlib.XFixesDestroyRegion(connection.display, region);
        xlib.XFixesSetWindowShapeRegion(connection.display, self.picture, xlib.ShapeInput, 0, 0, region);
        xlib.XFixesSetWindowShapeRegion(connection.display, self.overlay.window, xlib.ShapeInput, 0, 0, region);
    }

    /// The server paints `color` itself, so a blank thumbnail needs no drawing of its own; black under a live preview.
    pub fn repaint(self: *const Pair, color: u32) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XSetWindowBackground(connection.display, self.picture, color & 0x00FF_FFFF);
        _ = xlib.XClearArea(connection.display, self.picture, 0, 0, 0, 0, 1);
    }

    /// Sizes the overlay to `bitmap`, at its current place, scaled by `opacity` through the compositor.
    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XResizeWindow(connection.display, self.overlay.window, @intCast(bitmap.width), @intCast(bitmap.height));
        setWindowOpacity(self.overlay.window, opacity);
        // Debug only, as it's per render; the last frame stays up until the next one.
        self.overlay.present(connection, bitmap.canvas()) catch |err| slog.debug("Failed to present a thumbnail's overlay: {}", .{err});
    }

    /// The desktop's, the same on every monitor.
    pub fn dpi(self: *const Pair) u32 {
        _ = self;
        return displays.dpi();
    }

    /// The monitor with most of the picture on it, or the nearest; null if neither can be read.
    pub fn monitor(self: *const Pair) ?MonitorId {
        const rect = self.screenRect() orelse return null;
        return .fromDisplay(displays.forRect(rect) orelse return null);
    }

    pub fn pictureId(self: *const Pair) usize {
        return self.picture;
    }

    pub fn overlayId(self: *const Pair) usize {
        return self.overlay.window;
    }

    fn setOnBoth(self: *const Pair, property: xlib.Atom, property_type: xlib.Atom, value: c_ulong) void {
        const connection = connection_mod.current() orelse return;
        for ([_]xlib.Window{ self.picture, self.overlay.window }) |window| {
            _ = xlib.XChangeProperty(connection.display, window, property, property_type, 32, xlib.PropModeReplace, std.mem.asBytes(&value), 1);
        }
    }
};

/// Applies each move at once, as X sends every request together when the event loop flushes anyway.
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

    pub fn end(self: *const Batch) void {
        _ = self;
    }
};

/// Premultiplied ARGB, as pixel_buffer draws and the ARGB visual wants.
pub const OverlayBitmap = struct {
    pixels: []u32,
    width: usize,
    height: usize,

    /// Remade only when the size changes; from the page allocator, as it's large and rarely remade.
    pub fn ensureSize(slot: *?OverlayBitmap, width: i32, height: i32) !*OverlayBitmap {
        const wanted_width: usize = @intCast(@max(width, 1));
        const wanted_height: usize = @intCast(@max(height, 1));
        if (slot.*) |*existing| {
            if (existing.width == wanted_width and existing.height == wanted_height) return existing;
        }
        if (slot.*) |existing| existing.deinit();
        slot.* = null;
        const pixels = try std.heap.page_allocator.alloc(u32, wanted_width * wanted_height);
        slot.* = .{ .pixels = pixels, .width = wanted_width, .height = wanted_height };
        return &slot.*.?;
    }

    pub fn deinit(self: *const OverlayBitmap) void {
        std.heap.page_allocator.free(self.pixels);
    }

    pub fn canvas(self: *const OverlayBitmap) Canvas {
        return .{ .pixels = self.pixels.ptr, .width = self.width, .height = self.height };
    }

    pub fn clear(self: *const OverlayBitmap) void {
        @memset(self.pixels, 0);
    }
};

pub fn registerClasses(window_procedures: Procs) !void {
    _ = window_procedures;
}

pub fn sourceOf(window: OwnWindow) ?WindowId {
    const connection = connection_mod.current() orelse return null;
    const property = connection.property(window, connection.atoms.source_window, xlib.XA_WINDOW) orelse return null;
    defer property.free();
    const values = property.longs();
    if (values.len == 0) return null;
    return .fromInt(values[0]);
}

/// X reports every leave anyway, as the windows ask for LeaveNotify.
pub fn trackPointerLeave(window: OwnWindow) bool {
    _ = window;
    return true;
}

pub fn idOf(window: OwnWindow) WindowId {
    return .fromInt(window);
}

pub fn penFor(bitmap: *const OverlayBitmap) text.Pen {
    return .init(bitmap.canvas());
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
    if (xlib.XGetGeometry(connection.display, window, &root, &x, &y, &width, &height, &border_width, &depth) == 0) return null;
    return .{ .x = x, .y = y, .width = @intCast(width), .height = @intCast(height) };
}

fn moveWindow(connection: *const Connection, window: xlib.Window, x: i32, y: i32, size: ?Size) void {
    if (size) |new_size| {
        _ = xlib.XMoveResizeWindow(connection.display, window, x, y, dimensionOf(new_size.width), dimensionOf(new_size.height));
    } else {
        _ = xlib.XMoveWindow(connection.display, window, x, y);
    }
}

fn setWindowOpacity(window: xlib.Window, opacity: u8) void {
    const connection = connection_mod.current() orelse return;
    if (opacity == 255) {
        _ = xlib.XDeleteProperty(connection.display, window, connection.atoms.net_wm_window_opacity);
        return;
    }
    // 0xFFFFFFFF is fully opaque.
    const value: c_ulong = @as(c_ulong, opacity) * 0x0101_0101;
    _ = xlib.XChangeProperty(connection.display, window, connection.atoms.net_wm_window_opacity, xlib.XA_CARDINAL, 32, xlib.PropModeReplace, std.mem.asBytes(&value), 1);
}

/// X refuses a zero-sized window.
fn dimensionOf(length: i32) c_uint {
    return @intCast(@max(length, 1));
}
