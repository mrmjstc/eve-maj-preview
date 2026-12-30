//! X11's live preview: the source's pixmap, which the Composite extension keeps, scaled into the destination by XRender whenever Damage says it changed.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const thumbnail_stage = @import("thumbnail_stage.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");

const Connection = connection_mod.Connection;
const OwnWindow = window_id.OwnWindow;
const Size = geometry.Size;
const WindowId = window_id.WindowId;

/// XRender's 16.16 fixed point.
const FIXED_ONE = 1 << 16;

pub const NativeEvent = *const xlib.XEvent;

/// Needs the source's structure events selected, as ProcessWatch selects them, to follow it being restored or resized.
pub const LivePreview = struct {
    source: xlib.Window,
    /// Xlib's own, never freed.
    source_format: *const xlib.XRenderPictFormat,
    source_size: Size,
    /// None if the source was unmapped (minimized) when last named; kept through a later unmap, holding its last frame.
    source_pixmap: xlib.Pixmap = .none,
    /// None alongside source_pixmap.
    source_picture: xlib.Picture = .none,
    destination: xlib.Window,
    destination_picture: xlib.Picture,
    damage: xlib.Damage,
    size: Size,

    pub fn init(destination_window: OwnWindow, source: WindowId, size: Size) !LivePreview {
        const destination = handles.windowOf(destination_window.windowId());
        const source_window = handles.windowOf(source);
        const connection = connection_mod.current() orelse return error.MissingConnection;
        if (connection.damage_event_base == null) return error.MissingDamageExtension;
        var source_attributes: xlib.XWindowAttributes = undefined;
        if (xlib.XGetWindowAttributes(connection.display, source_window, &source_attributes) == 0) return error.GetWindowAttributesFailed;
        const source_format = xlib.XRenderFindVisualFormat(connection.display, source_attributes.visual orelse return error.MissingVisual) orelse return error.MissingPictFormat;
        var destination_attributes: xlib.XWindowAttributes = undefined;
        if (xlib.XGetWindowAttributes(connection.display, destination, &destination_attributes) == 0) return error.GetWindowAttributesFailed;
        const destination_format = xlib.XRenderFindVisualFormat(connection.display, destination_attributes.visual orelse return error.MissingVisual) orelse return error.MissingPictFormat;

        // The client needs a pixmap of its own, as a compositor redirects only its frame; never undone, since another preview may share it.
        xlib.XCompositeRedirectWindow(connection.display, source_window, xlib.CompositeRedirectAutomatic);
        var preview: LivePreview = .{
            .source = source_window,
            .source_format = source_format,
            .source_size = .{ .width = source_attributes.width, .height = source_attributes.height },
            .destination = destination,
            .destination_picture = xlib.XRenderCreatePicture(connection.display, destination.drawable(), destination_format, 0, null),
            .damage = xlib.XDamageCreate(connection.display, source_window.drawable(), xlib.XDamageReportNonEmpty),
            .size = size,
        };
        preview.nameSourcePixmap(connection);
        preview.draw(connection);
        return preview;
    }

    pub fn resize(self: *LivePreview, size: Size) void {
        const connection = connection_mod.current() orelse return;
        self.size = size;
        self.applyScale(connection);
        self.draw(connection);
    }

    pub fn deinit(self: *LivePreview) void {
        const connection = connection_mod.current() orelse return;
        xlib.XDamageDestroy(connection.display, self.damage);
        xlib.XRenderFreePicture(connection.display, self.destination_picture);
        self.freeSourcePixmap(connection);
    }

    /// The redirect is the app's own, so a compositor restarting doesn't drop it.
    pub fn isLost(self: *const LivePreview) bool {
        _ = self;
        return false;
    }

    /// Follows the source being restored, too, which gives it a new pixmap, as a resize does.
    pub fn handleNativeEvent(self: *LivePreview, event: NativeEvent) void {
        const connection = connection_mod.current() orelse return;
        switch (event.type) {
            xlib.Expose => if (event.xany.window == self.destination) self.draw(connection),
            xlib.MapNotify => {
                if (event.xdestroywindow.window != self.source) return;
                self.nameSourcePixmap(connection);
                self.draw(connection);
            },
            xlib.ConfigureNotify => {
                const configure = &event.xconfigure;
                if (configure.window != self.source) return;
                if (configure.width == self.source_size.width and configure.height == self.source_size.height) return;
                self.source_size = .{ .width = configure.width, .height = configure.height };
                self.nameSourcePixmap(connection);
                self.draw(connection);
            },
            else => {
                const damage_event_base = connection.damage_event_base orelse return;
                if (event.type != damage_event_base + xlib.XDamageNotify or event.xdamage.damage != self.damage) return;
                xlib.XDamageSubtract(connection.display, self.damage, .none, .none);
                // Xwayland may have swapped the window's pixmap; a damaged source is mapped, so naming it needs no round trip.
                self.freeSourcePixmap(connection);
                self.takeSourcePixmap(connection, xlib.XCompositeNameWindowPixmap(connection.display, self.source));
                self.draw(connection);
            },
        }
    }

    /// The X server doesn't keep the destination's contents, so each Expose draws it again too.
    fn draw(self: *const LivePreview, connection: *const Connection) void {
        if (self.source_picture == .none) return;
        const width = clampedDimension(self.size.width);
        const height = clampedDimension(self.size.height);
        xlib.XRenderComposite(connection.display, xlib.PictOpSrc, self.source_picture, .none, self.destination_picture, 0, 0, 0, 0, 0, 0, width, height);
        thumbnail_stage.noteDrawn(self.destination);
    }

    /// Leaves the preview blank while the source is unmapped, until its MapNotify names it again.
    fn nameSourcePixmap(self: *LivePreview, connection: *const Connection) void {
        self.freeSourcePixmap(connection);
        const pixmap = xlib.XCompositeNameWindowPixmap(connection.display, self.source);
        if (connection.syncErrorCode() != null) return;
        self.takeSourcePixmap(connection, pixmap);
    }

    /// After freeSourcePixmap.
    fn takeSourcePixmap(self: *LivePreview, connection: *const Connection, pixmap: xlib.Pixmap) void {
        self.source_pixmap = pixmap;
        self.source_picture = xlib.XRenderCreatePicture(connection.display, pixmap.drawable(), self.source_format, 0, null);
        xlib.XRenderSetPictureFilter(connection.display, self.source_picture, "bilinear", null, 0);
        self.applyScale(connection);
    }

    fn freeSourcePixmap(self: *LivePreview, connection: *const Connection) void {
        if (self.source_picture != .none) xlib.XRenderFreePicture(connection.display, self.source_picture);
        if (self.source_pixmap != .none) _ = xlib.XFreePixmap(connection.display, self.source_pixmap);
        self.source_picture = .none;
        self.source_pixmap = .none;
    }

    /// XRender's transform maps destination pixels to source ones, so it holds source over destination.
    fn applyScale(self: *const LivePreview, connection: *const Connection) void {
        if (self.source_picture == .none) return;
        var transform: xlib.XTransform = .{ .matrix = .{
            .{ scaleOf(self.source_size.width, self.size.width), 0, 0 },
            .{ 0, scaleOf(self.source_size.height, self.size.height), 0 },
            .{ 0, 0, FIXED_ONE },
        } };
        xlib.XRenderSetPictureTransform(connection.display, self.source_picture, &transform);
    }
};

fn scaleOf(source: i32, destination: i32) xlib.XFixed {
    const ratio = @as(f64, @floatFromInt(@max(source, 1))) / @as(f64, @floatFromInt(@max(destination, 1)));
    return @intFromFloat(ratio * FIXED_ONE);
}

fn clampedDimension(dimension: i32) c_uint {
    return @intCast(@max(dimension, 0));
}
