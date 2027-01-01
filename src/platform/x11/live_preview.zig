//! X11's live preview: a scaled copy of the pixmap the Composite extension keeps for the source, read again once the Damage extension reports a change.
const std = @import("std");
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

pub const FRAME_RATE_IS_SUPPORTED = true;
pub const ARE_LOST_TOGETHER = false;

pub const NativeEvent = *const xlib.XEvent;

/// A window and how XRender reads its pixels.
const Pictured = struct {
    window: xlib.Window,
    /// Xlib's own, never freed.
    format: *const xlib.XRenderPictFormat,
};

/// A window inside the source with a pixmap of its own, which hides what it shows from the source's.
const Child = struct {
    pictured: Pictured,
    damage: xlib.Damage,
    /// Set and cleared as LivePreview's own is.
    is_damaged: bool = false,
};

/// The source as last read, at the destination's size; X keeps no pixels of a minimized source to read again.
const Frame = struct {
    pixmap: xlib.Pixmap,
    picture: xlib.Picture,
    size: Size,

    fn deinit(self: *Frame, connection: *const Connection) void {
        xlib.XRenderFreePicture(connection.display, self.picture);
        _ = xlib.XFreePixmap(connection.display, self.pixmap);
    }
};

/// Needs the source's structure events selected, as ProcessWatch selects them, to follow it being restored or resized.
pub const LivePreview = struct {
    source: Pictured,
    source_size: Size,
    /// Shown instead of the source, which is black while a child has its own pixmap, as Xwayland can give the one a game presents to.
    child: ?Child = null,
    /// Null until the source is first seen mapped, and kept while it's minimized.
    frame: ?Frame = null,
    destination: Pictured,
    /// The destination's.
    depth: c_uint,
    destination_picture: xlib.Picture,
    /// The source's.
    damage: xlib.Damage,
    /// Set once X reports a change; it reports no other until acknowledge.
    is_damaged: bool = false,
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
            .source = .{ .window = source_window, .format = source_format },
            .source_size = .{ .width = source_attributes.width, .height = source_attributes.height },
            .destination = .{ .window = destination, .format = destination_format },
            .depth = @intCast(destination_attributes.depth),
            .destination_picture = xlib.XRenderCreatePicture(connection.display, destination.drawable(), destination_format, 0, null),
            .damage = xlib.XDamageCreate(connection.display, source_window.drawable(), xlib.XDamageReportNonEmpty),
            .size = size,
        };
        preview.bind(connection);
        preview.renewFrame(connection);
        return preview;
    }

    pub fn resize(self: *LivePreview, size: Size) void {
        const connection = connection_mod.current() orelse return;
        self.size = size;
        self.renewFrame(connection);
    }

    pub fn deinit(self: *LivePreview) void {
        const connection = connection_mod.current() orelse return;
        thumbnail_stage.dropPicture(self.destination.window);
        xlib.XDamageDestroy(connection.display, self.damage);
        xlib.XRenderFreePicture(connection.display, self.destination_picture);
        self.dropChild(connection);
        if (self.frame) |*frame| frame.deinit(connection);
    }

    /// True once a child has come to hide the source's picture, which X11 sends no event for; waits for the server.
    pub fn isLost(self: *const LivePreview) bool {
        if (self.child != null) return false;
        const connection = connection_mod.current() orelse return false;
        const covering = self.coveringChild(connection) orelse return false;
        return hasOwnPixmap(connection, covering.window);
    }

    pub fn isStale(self: *const LivePreview) bool {
        if (self.is_damaged) return true;
        const child = self.child orelse return false;
        return child.is_damaged;
    }

    pub fn refresh(self: *LivePreview) void {
        const connection = connection_mod.current() orelse return;
        const has_source_changed = self.is_damaged;
        self.acknowledge(connection);
        // The client draws into the source again, so the child may have lost its pixmap.
        if (self.child != null and has_source_changed) self.bind(connection);
        self.updateFrame(connection);
    }

    /// Follows the source being restored, too, which gives it a new pixmap, as a resize does.
    pub fn handleNativeEvent(self: *LivePreview, event: NativeEvent) void {
        const connection = connection_mod.current() orelse return;
        switch (event.type) {
            xlib.Expose => if (event.xany.window == self.destination.window) self.draw(connection),
            xlib.MapNotify => {
                if (event.xdestroywindow.window != self.source.window) return;
                self.bind(connection);
                self.renewFrame(connection);
            },
            xlib.UnmapNotify => {
                // The source's last change can't be read any more, but X must still report its next one.
                if (event.xdestroywindow.window == self.source.window) self.acknowledge(connection);
            },
            xlib.ConfigureNotify => {
                const configure = &event.xconfigure;
                if (configure.window != self.source.window) return;
                if (configure.width == self.source_size.width and configure.height == self.source_size.height) return;
                self.source_size = .{ .width = configure.width, .height = configure.height };
                self.bind(connection);
                self.renewFrame(connection);
            },
            else => {
                const damage_event_base = connection.damage_event_base orelse return;
                if (event.type != damage_event_base + xlib.XDamageNotify) return;
                const damage = event.xdamage.damage;
                if (damage == self.damage) self.is_damaged = true;
                const child = if (self.child) |*covering| covering else return;
                if (damage == child.damage) child.is_damaged = true;
            },
        }
    }

    /// Lets X report the next change; called before the source is read, so none is missed.
    fn acknowledge(self: *LivePreview, connection: *const Connection) void {
        if (self.is_damaged) xlib.XDamageSubtract(connection.display, self.damage, .none, .none);
        self.is_damaged = false;
        const child = if (self.child) |*covering| covering else return;
        if (child.is_damaged) xlib.XDamageSubtract(connection.display, child.damage, .none, .none);
        child.is_damaged = false;
    }

    /// The X server doesn't keep the destination's contents, so each Expose draws it again too.
    fn draw(self: *const LivePreview, connection: *const Connection) void {
        const frame = self.frame orelse return;
        // Not through the stage's hidden window, which Xwayland gives buffers of its own as if it were on the screen.
        if (thumbnail_stage.showPicture(self.destination.window, frame.picture)) return;
        composite(connection, frame.picture, self.destination_picture, frame.size);
    }

    /// Waits for the server only while there's no frame.
    fn updateFrame(self: *LivePreview, connection: *const Connection) void {
        const frame = self.frame orelse return self.renewFrame(connection);
        // Named each time, as Xwayland may have swapped it; that fails if the source has just been minimized, which leaves the last frame.
        self.readInto(connection, frame, xlib.XCompositeNameWindowPixmap(connection.display, self.pictured().window));
        self.draw(connection);
    }

    /// Shows the source in a new frame, or the last one fitted to the destination while the source is minimized; waits for the server.
    fn renewFrame(self: *LivePreview, connection: *const Connection) void {
        if (namedPixmap(connection, self.pictured().window)) |pixmap| {
            const frame = self.newFrame(connection);
            self.readInto(connection, frame, pixmap);
            return self.replaceFrame(connection, frame);
        }
        const last = self.frame orelse return;
        if (std.meta.eql(last.size, self.size)) return;
        const fitted = self.newFrame(connection);
        setScale(connection, last.picture, last.size, fitted.size);
        composite(connection, last.picture, fitted.picture, fitted.size);
        self.replaceFrame(connection, fitted);
    }

    /// Takes ownership of `pixmap`.
    fn readInto(self: *const LivePreview, connection: *const Connection, frame: Frame, pixmap: xlib.Pixmap) void {
        defer _ = xlib.XFreePixmap(connection.display, pixmap);
        const picture = smoothPicture(connection, pixmap, self.pictured().format);
        defer xlib.XRenderFreePicture(connection.display, picture);
        setScale(connection, picture, self.source_size, frame.size);
        composite(connection, picture, frame.picture, frame.size);
    }

    fn newFrame(self: *const LivePreview, connection: *const Connection) Frame {
        const pixmap = xlib.XCreatePixmap(connection.display, connection.root.drawable(), xlib.dimensionOf(self.size.width), xlib.dimensionOf(self.size.height), self.depth);
        return .{ .pixmap = pixmap, .picture = smoothPicture(connection, pixmap, self.destination.format), .size = self.size };
    }

    fn replaceFrame(self: *LivePreview, connection: *const Connection, frame: Frame) void {
        var replaced = self.frame;
        self.frame = frame;
        self.draw(connection);
        // Only now, as the stage borrows its picture until another is drawn.
        if (replaced) |*old| old.deinit(connection);
    }

    /// Picks the window to read, as a child can gain or lose a pixmap of its own; waits for the server.
    fn bind(self: *LivePreview, connection: *const Connection) void {
        self.dropChild(connection);
        const covering = self.coveringChild(connection) orelse return;
        if (!hasOwnPixmap(connection, covering.window)) return;
        self.child = .{ .pictured = covering, .damage = xlib.XDamageCreate(connection.display, covering.window.drawable(), xlib.XDamageReportNonEmpty) };
    }

    fn pictured(self: *const LivePreview) Pictured {
        return if (self.child) |child| child.pictured else self.source;
    }

    /// The topmost child that hides all of the source, whether or not it has a pixmap of its own.
    fn coveringChild(self: *const LivePreview, connection: *const Connection) ?Pictured {
        var root: xlib.Window = .none;
        var parent: xlib.Window = .none;
        var listed: ?[*]xlib.Window = null;
        var child_count: c_uint = 0;
        if (xlib.XQueryTree(connection.display, self.source.window, &root, &parent, &listed, &child_count) == 0) return null;
        const children = listed orelse return null;
        defer _ = xlib.XFree(children);
        var from_top = std.mem.reverseIterator(children[0..child_count]);
        while (from_top.next()) |window| {
            var attributes: xlib.XWindowAttributes = undefined;
            if (xlib.XGetWindowAttributes(connection.display, window, &attributes) == 0) continue;
            if (attributes.class != xlib.InputOutput or attributes.map_state != xlib.IsViewable) continue;
            if (attributes.x != 0 or attributes.y != 0 or attributes.width != self.source_size.width or attributes.height != self.source_size.height) continue;
            const format = xlib.XRenderFindVisualFormat(connection.display, attributes.visual orelse return null) orelse return null;
            return .{ .window = window, .format = format };
        }
        return null;
    }

    fn dropChild(self: *LivePreview, connection: *const Connection) void {
        const child = self.child orelse return;
        xlib.XDamageDestroy(connection.display, child.damage);
        self.child = null;
    }
};

/// Null if `window` is unmapped, or shows through its parent's pixmap; waits for the server.
fn namedPixmap(connection: *const Connection, window: xlib.Window) ?xlib.Pixmap {
    const pixmap = xlib.XCompositeNameWindowPixmap(connection.display, window);
    if (connection.syncErrorCode() != null) return null;
    return pixmap;
}

/// False too while `window` is unmapped; waits for the server.
fn hasOwnPixmap(connection: *const Connection, window: xlib.Window) bool {
    const pixmap = namedPixmap(connection, window) orelse return false;
    _ = xlib.XFreePixmap(connection.display, pixmap);
    return true;
}

fn smoothPicture(connection: *const Connection, pixmap: xlib.Pixmap, format: *const xlib.XRenderPictFormat) xlib.Picture {
    const picture = xlib.XRenderCreatePicture(connection.display, pixmap.drawable(), format, 0, null);
    xlib.XRenderSetPictureFilter(connection.display, picture, "bilinear", null, 0);
    return picture;
}

fn composite(connection: *const Connection, source: xlib.Picture, destination: xlib.Picture, size: Size) void {
    xlib.XRenderComposite(connection.display, xlib.PictOpSrc, source, .none, destination, 0, 0, 0, 0, 0, 0, clampedDimension(size.width), clampedDimension(size.height));
}

/// XRender's transform maps destination pixels to source ones, so it holds source over destination.
fn setScale(connection: *const Connection, picture: xlib.Picture, source: Size, destination: Size) void {
    var transform: xlib.XTransform = .{ .matrix = .{
        .{ scaleOf(source.width, destination.width), 0, 0 },
        .{ 0, scaleOf(source.height, destination.height), 0 },
        .{ 0, 0, FIXED_ONE },
    } };
    xlib.XRenderSetPictureTransform(connection.display, picture, &transform);
}

fn scaleOf(source: i32, destination: i32) xlib.XFixed {
    const ratio = @as(f64, @floatFromInt(@max(source, 1))) / @as(f64, @floatFromInt(@max(destination, 1)));
    return @intFromFloat(ratio * FIXED_ONE);
}

fn clampedDimension(dimension: i32) c_uint {
    return @intCast(@max(dimension, 0));
}
