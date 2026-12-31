//! The windows KWin stacks for the thumbnails: one per monitor, showing that monitor's thumbnails blended together as a compositor would.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const argb_window = @import("argb_window.zig");
const displays = @import("displays.zig");
const event_decoder = @import("event_decoder.zig");
const kwin_stack = @import("kwin_stack.zig");
const popup_window = @import("popup_window.zig");
const window_manager = @import("window_manager.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
const Point = geometry.Point;
const Rect = geometry.Rect;
const Size = geometry.Size;
const slog = log.Scoped("thumbnail_stage");

/// Areas blended again in one turn before `stale` allocates.
const STALE_CAPACITY = 32;
/// What a click or a drag holds down, unlike the wheel's buttons.
const HELD_BUTTONS = xlib.Button1Mask | xlib.Button2Mask | xlib.Button3Mask;

/// Either of a thumbnail's two windows, which X keeps the pixels of in the holder, out of sight.
const Child = struct {
    window: xlib.Window,
    /// What's drawn in the window itself.
    picture: xlib.Picture,
    /// Blended instead of `picture`; borrowed from a live preview, none without one.
    live_picture: xlib.Picture = .none,
    /// On the screen.
    rect: Rect,
    /// Without an alpha channel, so only `opacity` lets anything show through.
    is_solid: bool,
    is_shown: bool = false,
    /// Stays set while it's hidden, unlike `is_shown`; the hover zoom waits at 0, 0 until it first shows.
    was_shown: bool = false,
    opacity: u8 = 255,
    is_click_through: bool = false,

    fn takesClickAt(self: *const Child, point: Point) bool {
        return self.is_shown and !self.is_click_through and self.rect.containsPoint(point);
    }
};

/// Where an area is blended before a monitor's window gets it whole, so a half-drawn thumbnail never shows.
const Scratch = struct {
    pixmap: xlib.Pixmap,
    picture: xlib.Picture,
    size: Size,

    fn deinit(self: *Scratch, connection: *const Connection) void {
        xlib.XRenderFreePicture(connection.display, self.picture);
        _ = xlib.XFreePixmap(connection.display, self.pixmap);
    }
};

/// Covers one monitor and never changes size, as KWin on Wayland can stop showing new frames of a window that grows onto another monitor.
const Screen = struct {
    window: ArgbWindow,
    picture: xlib.Picture,
    /// Where the window manager has it.
    rect: Rect,
    /// The monitor's, where the window manager was asked to put it.
    asked: Rect,
    /// Set when the window manager moves it from there, to ask once more.
    is_displaced: bool = false,

    fn init(connection: *const Connection, format: *const xlib.XRenderPictFormat, rect: Rect) !Screen {
        var window: ArgbWindow = try .init(connection, rect.topLeft(), rect.size(), "EVE-Maj Preview thumbnails", .overlay);
        errdefer window.deinit(connection);
        const display = connection.display;
        // An overlay's own events, and its moves for followScreen.
        _ = xlib.XSelectInput(display, window.window, event_decoder.INPUT_MASK | xlib.PropertyChangeMask | xlib.StructureNotifyMask);
        try window_manager.prepareOverlay(connection, window.window);
        const screen: Screen = .{
            .window = window,
            .picture = xlib.XRenderCreatePicture(display, window.window.drawable(), format, 0, null),
            .rect = rect,
            .asked = rect,
        };
        screen.fixSize(connection);
        window_manager.setOverlayStates(connection, window.window, true);
        kwin_stack.add(connection, window.window, .thumbnails);
        kwin_stack.map(connection, window.window);
        return screen;
    }

    fn deinit(self: *Screen, connection: *const Connection) void {
        kwin_stack.unmap(connection, self.window.window);
        xlib.XRenderFreePicture(connection.display, self.picture);
        self.window.deinit(connection);
    }

    /// Without a fixed size, KWin maximizes a window that fills a monitor, which cuts it off at the taskbar.
    fn fixSize(self: *const Screen, connection: *const Connection) void {
        const size = self.asked.size();
        const hints: xlib.XSizeHints = .{
            .flags = xlib.PPosition | xlib.PMinSize | xlib.PMaxSize,
            .x = self.asked.left,
            .y = self.asked.top,
            .min_width = size.width,
            .min_height = size.height,
            .max_width = size.width,
            .max_height = size.height,
        };
        xlib.XSetWMNormalHints(connection.display, self.window.window, &hints);
    }

    fn putBack(self: *Screen, connection: *const Connection) void {
        self.is_displaced = false;
        window_manager.moveResize(connection, self.window.window, self.asked.left, self.asked.top, self.asked.size()) catch |err| slog.warn("Failed to put the thumbnails' window back on its monitor: {}", .{err});
    }

    /// The part of `area` on it, from its own corner; `area` must overlap it.
    fn rectangleOf(self: *const Screen, area: Rect) xlib.XRectangle {
        const part = area.clampTo(self.rect).relativeTo(self.rect.topLeft());
        return .{ .x = @intCast(part.left), .y = @intCast(part.top), .width = @intCast(part.width()), .height = @intCast(part.height()) };
    }

    fn setShape(self: *const Screen, connection: *const Connection, kind: c_int, rectangles: []xlib.XRectangle) void {
        const region = xlib.XFixesCreateRegion(connection.display, rectangles.ptr, @intCast(rectangles.len));
        defer xlib.XFixesDestroyRegion(connection.display, region);
        xlib.XFixesSetWindowShapeRegion(connection.display, self.window.window, kind, 0, 0, region);
    }
};

const Stage = struct {
    allocator: std.mem.Allocator,
    /// The parent of the thumbnails' own windows: mapped, as X keeps no pixels otherwise, but outside every monitor.
    holder: xlib.Window,
    /// Xlib's own, never freed.
    format: *const xlib.XRenderPictFormat,
    /// Kept while their thumbnails hide, as KWin would animate each one coming and going.
    screens: std.ArrayList(Screen) = .empty,
    /// Set when a child shows, hides, moves, or changes its opacity or whether it takes clicks.
    is_layout_stale: bool = true,
    /// Bottom to top.
    children: std.ArrayList(Child) = .empty,
    /// The areas of the desktop to blend again; never without room for one.
    stale: std.ArrayList(Rect),
    scratch: ?Scratch = null,
    /// The child that gets the pointer's events until its buttons are up; null while they are.
    held: ?xlib.Window = null,
    /// The window X sent the pointer's last event to, a monitor's or a child.
    pointed: xlib.Window = .none,

    fn init(allocator: std.mem.Allocator, connection: *const Connection) !Stage {
        const format = xlib.XRenderFindStandardFormat(connection.display, xlib.PictStandardARGB32) orelse return error.MissingPictFormat;
        var stale: std.ArrayList(Rect) = try .initCapacity(allocator, STALE_CAPACITY);
        errdefer stale.deinit(allocator);
        const holder = try popup_window.create(connection, null, .{ .x = -1, .y = -1 }, .{ .width = 1, .height = 1 }, "EVE-Maj Preview thumbnail holder");
        xlib.XCompositeRedirectSubwindows(connection.display, holder, xlib.CompositeRedirectManual);
        _ = xlib.XMapWindow(connection.display, holder);
        return .{ .allocator = allocator, .holder = holder, .format = format, .stale = stale };
    }

    fn deinit(self: *Stage, connection: *const Connection) void {
        for (self.screens.items) |*screen| screen.deinit(connection);
        self.screens.deinit(self.allocator);
        if (self.scratch) |*scratch| scratch.deinit(connection);
        popup_window.destroy(connection, self.holder);
        self.children.deinit(self.allocator);
        self.stale.deinit(self.allocator);
    }

    fn indexOf(self: *const Stage, window: xlib.Window) ?usize {
        for (self.children.items, 0..) |child, index| {
            if (child.window == window) return index;
        }
        return null;
    }

    fn childOf(self: *const Stage, window: xlib.Window) ?*Child {
        return &self.children.items[self.indexOf(window) orelse return null];
    }

    fn markStale(self: *Stage, area: Rect) void {
        for (self.stale.items) |known| {
            if (known.contains(area)) return;
        }
        self.stale.append(self.allocator, area) catch |err| {
            slog.debug("Failed to note an area to draw again, so everything is: {}", .{err});
            self.stale.clearRetainingCapacity();
            self.stale.appendAssumeCapacity(displays.screenRect());
        };
    }

    /// For a child whose pixels, opacity or stacking changed.
    fn markChildStale(self: *Stage, child: *const Child) void {
        if (child.is_shown) self.markStale(child.rect);
    }

    fn screenOf(self: *const Stage, window: xlib.Window) ?*Screen {
        for (self.screens.items) |*screen| {
            if (screen.window.window == window) return screen;
        }
        return null;
    }

    /// Takes up where the window manager has put `screen`, whether it was asked to or not.
    fn followScreen(self: *Stage, screen: *Screen) void {
        const rect = displays.windowRect(screen.window.window) orelse {
            slog.warn("Failed to read where the thumbnails' window is, so they may show in the wrong place", .{});
            return;
        };
        if (std.meta.eql(rect, screen.rect)) return;
        if (std.meta.eql(screen.rect, screen.asked)) screen.is_displaced = true;
        screen.rect = rect;
        self.is_layout_stale = true;
        self.markStale(rect);
    }

    /// Gives a window to each monitor that shows a thumbnail, and to no other, as it would slow a game there.
    fn settleScreens(self: *Stage, connection: *const Connection) !void {
        var buffer: [displays.MAX_MONITORS]displays.Monitor = undefined;
        const monitors = displays.list(&buffer);
        var index = self.screens.items.len;
        while (index > 0) {
            index -= 1;
            const screen = &self.screens.items[index];
            if (screen.is_displaced) screen.putBack(connection);
            // A held button's events keep coming through the window it went down on.
            if (self.held != null or (isMonitor(monitors, screen.asked) and self.hasChildOn(screen.asked, .placed))) continue;
            screen.deinit(connection);
            _ = self.screens.swapRemove(index);
        }
        for (monitors) |monitor| {
            if (self.isCovered(monitor.rect) or !self.hasChildOn(monitor.rect, .shown)) continue;
            try self.screens.ensureUnusedCapacity(self.allocator, 1);
            self.screens.appendAssumeCapacity(try .init(connection, self.format, monitor.rect));
        }
    }

    /// Two monitors that mirror each other share one.
    fn isCovered(self: *const Stage, monitor_rect: Rect) bool {
        for (self.screens.items) |*screen| {
            if (std.meta.eql(screen.asked, monitor_rect)) return true;
        }
        return false;
    }

    /// `.placed` counts the hidden thumbnails that have shown before, too.
    fn hasChildOn(self: *const Stage, monitor_rect: Rect, which: enum { placed, shown }) bool {
        for (self.children.items) |*child| {
            const is_counted = switch (which) {
                .placed => child.was_shown,
                .shown => child.is_shown,
            };
            if (is_counted and child.rect.overlaps(monitor_rect)) return true;
        }
        return false;
    }

    /// Shows what changed since the last call.
    fn settle(self: *Stage, connection: *const Connection) !void {
        const needs_shape = self.is_layout_stale;
        if (needs_shape) {
            self.is_layout_stale = false;
            try self.settleScreens(connection);
            // With the stale areas too, as the server lets nothing outside the shape be cleared.
            for (self.screens.items) |*screen| try self.shapeAround(connection, screen, self.stale.items);
        }
        for (self.stale.items) |area| {
            for (self.screens.items) |*screen| self.blend(connection, screen, area);
        }
        self.stale.clearRetainingCapacity();
        if (!needs_shape) return;
        for (self.screens.items) |*screen| {
            try self.shapeAround(connection, screen, &.{});
            try self.markSolid(connection, screen);
        }
    }

    /// Shapes `screen` to its thumbnails and `areas`, leaving the rest, clicks included, to the windows beneath.
    fn shapeAround(self: *const Stage, connection: *const Connection, screen: *const Screen, areas: []const Rect) !void {
        var arena: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena.deinit();
        const count = self.children.items.len;
        var shown: std.ArrayList(xlib.XRectangle) = try .initCapacity(arena.allocator(), count + areas.len);
        var clickable: std.ArrayList(xlib.XRectangle) = try .initCapacity(arena.allocator(), count);
        for (areas) |area| {
            if (area.overlaps(screen.rect)) shown.appendAssumeCapacity(screen.rectangleOf(area));
        }
        for (self.children.items) |*child| {
            if (!child.is_shown or !child.rect.overlaps(screen.rect)) continue;
            shown.appendAssumeCapacity(screen.rectangleOf(child.rect));
            if (!child.is_click_through) clickable.appendAssumeCapacity(screen.rectangleOf(child.rect));
        }
        screen.setShape(connection, xlib.ShapeBounding, shown.items);
        screen.setShape(connection, xlib.ShapeInput, clickable.items);
    }

    /// Saves the compositor from drawing the game beneath the solid thumbnails.
    fn markSolid(self: *const Stage, connection: *const Connection, screen: *const Screen) !void {
        var solid: std.ArrayList(c_ulong) = try .initCapacity(self.allocator, self.children.items.len * 4);
        defer solid.deinit(self.allocator);
        for (self.children.items) |*child| {
            if (!child.is_shown or !child.is_solid or child.opacity < 255 or !child.rect.overlaps(screen.rect)) continue;
            const part = screen.rectangleOf(child.rect);
            solid.appendSliceAssumeCapacity(&.{ @intCast(part.x), @intCast(part.y), part.width, part.height });
        }
        _ = xlib.XChangeProperty(connection.display, screen.window.window, connection.atoms.net_wm_opaque_region, xlib.XA_CARDINAL, 32, xlib.PropModeReplace, std.mem.sliceAsBytes(solid.items).ptr, @intCast(solid.items.len));
    }

    /// Draws every child in `area` again on `screen`, bottom to top.
    fn blend(self: *Stage, connection: *const Connection, screen: *const Screen, area: Rect) void {
        if (!area.overlaps(screen.rect)) return;
        const target = area.clampTo(screen.rect);
        const size = target.size();
        const display = connection.display;
        const scratch = self.scratchOf(connection, size);
        const clear: xlib.XRenderColor = .{};
        xlib.XRenderFillRectangle(display, xlib.PictOpSrc, scratch.picture, &clear, 0, 0, @intCast(size.width), @intCast(size.height));
        for (self.children.items) |*child| {
            if (!child.is_shown or !child.rect.overlaps(target)) continue;
            const part = child.rect.clampTo(target);
            const source = part.relativeTo(child.rect.topLeft());
            const destination = part.relativeTo(target.topLeft());
            const opacity: xlib.XRenderColor = .{ .alpha = @as(c_ushort, child.opacity) * 0x101 };
            const mask: xlib.Picture = if (child.opacity == 255) .none else xlib.XRenderCreateSolidFill(display, &opacity);
            defer if (mask != .none) xlib.XRenderFreePicture(display, mask);
            const pixels = if (child.live_picture != .none) child.live_picture else child.picture;
            xlib.XRenderComposite(display, xlib.PictOpOver, pixels, mask, scratch.picture, source.left, source.top, 0, 0, destination.left, destination.top, @intCast(part.width()), @intCast(part.height()));
        }
        const place = target.relativeTo(screen.rect.topLeft());
        xlib.XRenderComposite(display, xlib.PictOpSrc, scratch.picture, .none, screen.picture, 0, 0, 0, 0, place.left, place.top, @intCast(size.width), @intCast(size.height));
    }

    /// At least `size`, growing the one kept.
    fn scratchOf(self: *Stage, connection: *const Connection, size: Size) Scratch {
        var grown = size;
        if (self.scratch) |*known| {
            if (known.size.width >= size.width and known.size.height >= size.height) return known.*;
            grown = .{ .width = @max(known.size.width, size.width), .height = @max(known.size.height, size.height) };
            known.deinit(connection);
        }
        const pixmap = xlib.XCreatePixmap(connection.display, connection.root.drawable(), @intCast(grown.width), @intCast(grown.height), argb_window.ARGB_DEPTH);
        const scratch: Scratch = .{ .pixmap = pixmap, .picture = xlib.XRenderCreatePicture(connection.display, pixmap.drawable(), self.format, 0, null), .size = grown };
        self.scratch = scratch;
        return scratch;
    }

    /// Names the child a pointer event is for, which X sends to the monitor's window, or to the child itself while a drag has the pointer grabbed.
    fn retarget(self: *Stage, event: *xlib.XEvent) void {
        // An XMotionEvent's fields are the same up to `state`.
        const input = &event.xbutton;
        if (self.screenOf(input.window) == null and self.indexOf(input.window) == null) return;
        self.pointed = input.window;
        // The window manager can take the pointer over, and then no release comes.
        if (event.type != xlib.ButtonRelease and input.state & HELD_BUTTONS == 0) self.held = null;
        const target = self.held orelse self.childAt(.{ .x = input.x_root, .y = input.y_root }) orelse return;
        if (event.type == xlib.ButtonPress) self.held = target;
        if (event.type == xlib.ButtonRelease and heldAfter(input) == 0) {
            self.held = null;
            self.is_layout_stale = true;
        }
        const child = self.childOf(target) orelse return;
        input.window = target;
        input.x = input.x_root - child.rect.left;
        input.y = input.y_root - child.rect.top;
    }

    fn childAt(self: *const Stage, point: Point) ?xlib.Window {
        var from_top = std.mem.reverseIterator(self.children.items);
        while (from_top.next()) |child| {
            if (child.takesClickAt(point)) return child.window;
        }
        return null;
    }
};

/// Null while there are no thumbnails, and without KWin; main thread only.
var g_stage: ?Stage = null;

/// What a thumbnail creates its windows in before it adds them; null where they're popups instead.
pub fn parent(allocator: std.mem.Allocator, connection: *const Connection) ?xlib.Window {
    if (!window_manager.popupsCoverDesktop(connection)) return null;
    if (g_stage == null) {
        g_stage = Stage.init(allocator, connection) catch |err| {
            slog.warn("Failed to make a place for the thumbnails' windows, so they cover the desktop's own menus: {}", .{err});
            return null;
        };
    }
    return g_stage.?.holder;
}

/// `window`: a hidden child of what `parent` returned, to show on the screen at `rect`; `remove` it before it's destroyed.
pub fn add(connection: *const Connection, window: xlib.Window, rect: Rect) !void {
    const stage = if (g_stage) |*made| made else return error.MissingStage;
    var attributes: xlib.XWindowAttributes = undefined;
    if (xlib.XGetWindowAttributes(connection.display, window, &attributes) == 0) return error.GetWindowAttributesFailed;
    const format = xlib.XRenderFindVisualFormat(connection.display, attributes.visual orelse return error.MissingVisual) orelse return error.MissingPictFormat;
    try stage.children.ensureUnusedCapacity(stage.allocator, 1);
    stage.children.appendAssumeCapacity(.{ .window = window, .picture = xlib.XRenderCreatePicture(connection.display, window.drawable(), format, 0, null), .rect = rect, .is_solid = attributes.depth < argb_window.ARGB_DEPTH });
}

/// The last one takes the stage with it.
pub fn remove(connection: *const Connection, window: xlib.Window) void {
    const stage = if (g_stage) |*made| made else return;
    const index = stage.indexOf(window) orelse return;
    const child = stage.children.orderedRemove(index);
    stage.markChildStale(&child);
    stage.is_layout_stale = true;
    if (stage.held == window) stage.held = null;
    xlib.XRenderFreePicture(connection.display, child.picture);
    if (stage.children.items.len > 0) return;
    stage.deinit(connection);
    g_stage = null;
}

/// Over the other children.
pub fn show(connection: *const Connection, window: xlib.Window) void {
    raise(window);
    const stage = if (g_stage) |*made| made else return;
    const child = stage.childOf(window) orelse return;
    if (child.is_shown) return;
    _ = xlib.XMapWindow(connection.display, window);
    child.is_shown = true;
    child.was_shown = true;
    stage.markChildStale(child);
    stage.is_layout_stale = true;
}

pub fn hide(connection: *const Connection, window: xlib.Window) void {
    const stage = if (g_stage) |*made| made else return;
    const child = stage.childOf(window) orelse return;
    if (!child.is_shown) return;
    _ = xlib.XUnmapWindow(connection.display, window);
    stage.markChildStale(child);
    child.is_shown = false;
    stage.is_layout_stale = true;
}

/// Over the other children.
pub fn raise(window: xlib.Window) void {
    const stage = if (g_stage) |*made| made else return;
    const index = stage.indexOf(window) orelse return;
    if (index == stage.children.items.len - 1) return;
    const child = stage.children.orderedRemove(index);
    stage.children.appendAssumeCapacity(child);
    stage.markChildStale(&child);
}

/// To `rect` on the screen.
pub fn moveTo(connection: *const Connection, window: xlib.Window, rect: Rect) void {
    const stage = if (g_stage) |*made| made else return;
    const child = stage.childOf(window) orelse return;
    // Even without a move, as the monitors may have changed.
    stage.is_layout_stale = true;
    if (std.meta.eql(child.rect, rect)) return;
    if (!std.meta.eql(child.rect.size(), rect.size())) _ = xlib.XResizeWindow(connection.display, window, xlib.dimensionOf(rect.width()), xlib.dimensionOf(rect.height()));
    stage.markChildStale(child);
    child.rect = rect;
    stage.markChildStale(child);
}

pub fn isShown(window: xlib.Window) bool {
    const stage = if (g_stage) |*made| made else return false;
    const child = stage.childOf(window) orelse return false;
    return child.is_shown;
}

/// On the screen.
pub fn rectOf(window: xlib.Window) ?Rect {
    const stage = if (g_stage) |*made| made else return null;
    const child = stage.childOf(window) orelse return null;
    return child.rect;
}

pub fn setOpacity(window: xlib.Window, opacity: u8) void {
    const stage = if (g_stage) |*made| made else return;
    const child = stage.childOf(window) orelse return;
    if (child.opacity == opacity) return;
    child.opacity = opacity;
    stage.markChildStale(child);
    stage.is_layout_stale = true;
}

pub fn setClickThrough(window: xlib.Window, is_click_through: bool) void {
    const stage = if (g_stage) |*made| made else return;
    const child = stage.childOf(window) orelse return;
    if (child.is_click_through == is_click_through) return;
    child.is_click_through = is_click_through;
    stage.is_layout_stale = true;
}

/// After drawing in `window`, which shows nothing by itself; ignores a window that isn't on the stage.
pub fn noteDrawn(window: xlib.Window) void {
    const stage = if (g_stage) |*made| made else return;
    const child = stage.childOf(window) orelse return;
    stage.markChildStale(child);
}

/// Shows `picture` as `window`'s pixels until the next call or dropPicture, so it's freed only after one; false for a window that isn't on the stage.
pub fn showPicture(window: xlib.Window, picture: xlib.Picture) bool {
    const stage = if (g_stage) |*made| made else return false;
    const child = stage.childOf(window) orelse return false;
    child.live_picture = picture;
    stage.markChildStale(child);
    return true;
}

/// Goes back to what's drawn in `window` itself.
pub fn dropPicture(window: xlib.Window) void {
    _ = showPicture(window, .none);
}

/// The window X shows `window`'s cursor in, which is a monitor's for one on the stage.
pub fn pointedWindow(window: xlib.Window) xlib.Window {
    const stage = if (g_stage) |*made| made else return window;
    if (stage.childOf(window) == null or stage.screenOf(stage.pointed) == null) return window;
    return stage.pointed;
}

/// The main loop hands it every X event, and gets the pointer's back as if they had come to the thumbnail's own window.
pub fn handleEvent(event: *xlib.XEvent) void {
    const stage = if (g_stage) |*made| made else return;
    switch (event.type) {
        xlib.ButtonPress, xlib.ButtonRelease, xlib.MotionNotify => stage.retarget(event),
        // The server doesn't keep what's drawn while the window is unmapped.
        xlib.Expose => stage.markStale((stage.screenOf(event.xany.window) orelse return).rect),
        xlib.ConfigureNotify => stage.followScreen(stage.screenOf(event.xany.window) orelse return),
        else => {},
    }
}

/// Shows what changed since the last call; the main loop calls it before each wait.
pub fn settle(connection: *const Connection) void {
    const stage = if (g_stage) |*made| made else return;
    stage.settle(connection) catch |err| slog.warn("Failed to show the thumbnails' changes: {}", .{err});
}

fn isMonitor(monitors: []const displays.Monitor, rect: Rect) bool {
    for (monitors) |monitor| {
        if (std.meta.eql(monitor.rect, rect)) return true;
    }
    return false;
}

/// Which of HELD_BUTTONS stay down once `release`'s is up, as its own state still counts that one.
fn heldAfter(release: *const xlib.XButtonEvent) c_uint {
    const down = release.state & HELD_BUTTONS;
    if (release.button > xlib.Button3) return down;
    return down & ~(xlib.Button1Mask << @intCast(release.button - xlib.Button1));
}
