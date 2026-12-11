//! X11's panel window: an override-redirect ARGB window presented from a canvas, with a registry that routes X events and timers to the panel that owns each window.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const argb_window = @import("argb_window.zig");
const popup_window = @import("popup_window.zig");
const thumbnail_windows = @import("thumbnail_windows.zig");
const win32 = @import("../win32.zig");
const fonts = @import("../fonts.zig");
const mailbox_mod = @import("../mailbox.zig");
const pointer_capture = @import("../pointer_capture.zig");
const text = @import("../text.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Mailbox = mailbox_mod.Mailbox;
const OverlayBitmap = thumbnail_windows.OverlayBitmap;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("panel_window");

/// Far past the panels and their menus open at once.
const MAX_PANELS = 16;
const MAX_CLASSES = 8;
/// A panel's timer IDs sit above the app's own, by the panel's registry slot, so the main loop can tell them apart.
const TIMER_ID_BASE: usize = 1 << 20;
const TIMERS_PER_PANEL: usize = 1 << 8;

/// X11 needs nothing to make a window with.
pub const Instance = void;

/// Type-erased, so one registry holds every kind of owner.
const Handler = *const fn (owner: *anyopaque, event: WindowEvent) bool;

const Class = struct {
    name: [*:0]const u8,
    handler: Handler,
};

const Entry = struct {
    window: xlib.Window,
    /// Borrowed; attachOwner's caller keeps it where it is until deinit.
    panel: *const PanelWindow,
    /// Borrowed, like panel.
    owner: *anyopaque,
    handler: Handler,
};

pub const PanelWindow = struct {
    window: ArgbWindow,
    allocator: std.mem.Allocator,
    /// Borrowed from a PanelClass, which is static; attachOwner finds the class's handler by it.
    class_name: [*:0]const u8,
    is_topmost: bool,
    font: text.CachedFont = .{},
    /// A smaller font for headers and secondary text; ensureSmallFont makes it.
    small_font: text.CachedFont = .{},
    bitmap: ?OverlayBitmap = null,
    /// The window's width; -1 forces a resize on the first frame.
    width: i32 = -1,
    /// The window's height; like `width`.
    height: i32 = -1,
    last_signature: ?u64 = null,
    /// Where the settings last put the panel, so a drag isn't undone by followPosition until the settings change.
    placed: win32.POINT = .{ .x = 0, .y = 0 },
    /// The last opacity shown, so it's only set again when it changes.
    opacity: u8 = 255,
    is_shown: bool = false,

    /// Hidden until its first present.
    pub fn init(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: win32.RECT, is_topmost: bool) !PanelWindow {
        _ = instance;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        const window: ArgbWindow = try .create(connection, .{ .x = rect.left, .y = rect.top }, .{ .width = rect.right - rect.left, .height = rect.bottom - rect.top }, title);
        return .{ .window = window, .allocator = allocator, .class_name = class_name, .is_topmost = is_topmost, .placed = .{ .x = rect.left, .y = rect.top } };
    }

    pub fn deinit(self: *PanelWindow) void {
        unregister(self.window.window);
        if (self.bitmap) |bitmap| bitmap.deinit();
        self.font.deinit(self.allocator);
        self.small_font.deinit(self.allocator);
        const connection = connection_mod.current() orelse return;
        self.window.destroy(connection);
    }

    /// Routes the window's input to `owner`, through its class's handler; call once `owner` and the panel are where they stay.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        const handler = classHandler(self.class_name) orelse return error.MissingClass;
        for (&g_entries) |*slot| {
            if (slot.* != null) continue;
            slot.* = .{ .window = self.window.window, .panel = self, .owner = owner, .handler = handler };
            return;
        }
        return error.TooManyPanels;
    }

    /// Moves the panel when its configured position changes.
    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        if (self.placed.x == x and self.placed.y == y) return;
        self.dragTo(x, y);
    }

    /// Moves the panel under the user's drag; followPosition then sees the saved position as reached.
    pub fn dragTo(self: *PanelWindow, x: i32, y: i32) void {
        self.placed = .{ .x = x, .y = y };
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMoveWindow(connection.display, self.window.window, x, y);
    }

    /// Raised as it turns on, since the window manager doesn't stack the app's own windows.
    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        if (self.is_topmost == is_topmost) return;
        self.is_topmost = is_topmost;
        self.raiseTopmost();
    }

    pub fn raiseTopmost(self: *const PanelWindow) void {
        if (!self.is_topmost) return;
        const connection = connection_mod.current() orelse return;
        _ = xlib.XRaiseWindow(connection.display, self.window.window);
    }

    pub fn ensureFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        try self.font.ensure(self.allocator, context, name, size, weight);
    }

    pub fn ensureSmallFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        try self.small_font.ensure(self.allocator, context, name, size, weight);
    }

    /// Whether `signature` matches the last frame shown, so there's nothing to redraw; keeps the window shown either way.
    pub fn isUnchanged(self: *PanelWindow, signature: u64) bool {
        if (self.bitmap == null or self.last_signature != signature) return false;
        self.show();
        return true;
    }

    /// Sizes the window and its bitmap to `width`×`height`, and returns the bitmap cleared for drawing.
    pub fn beginFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        const bitmap = try self.sizeFrame(width, height);
        bitmap.clear();
        return bitmap;
    }

    /// Like beginFrame, filled with `argb` rather than cleared.
    pub fn beginFrameFilled(self: *PanelWindow, width: i32, height: i32, argb: u32) !*OverlayBitmap {
        const bitmap = try self.sizeFrame(width, height);
        @memset(bitmap.pixels, argb);
        return bitmap;
    }

    /// Shows the frame drawn since beginFrame; `signature` identifies it for isUnchanged.
    pub fn present(self: *PanelWindow, opacity: u8, signature: u64) void {
        self.last_signature = signature;
        const connection = connection_mod.current() orelse return;
        if (self.opacity != opacity) {
            self.opacity = opacity;
            popup_window.setOpacity(connection, self.window.window, opacity);
        }
        self.represent();
        self.show();
    }

    pub fn hide(self: *PanelWindow) void {
        if (!self.is_shown) return;
        self.is_shown = false;
        const connection = connection_mod.current() orelse return;
        _ = xlib.XUnmapWindow(connection.display, self.window.window);
    }

    /// Null, logged, if the window's position can't be read; an override-redirect window's geometry is already the screen's.
    pub fn bounds(self: *const PanelWindow) ?win32.RECT {
        const connection = connection_mod.current() orelse return null;
        var root: xlib.Window = undefined;
        var x: c_int = 0;
        var y: c_int = 0;
        var width: c_uint = 0;
        var height: c_uint = 0;
        var border_width: c_uint = 0;
        var depth: c_uint = 0;
        if (xlib.XGetGeometry(connection.display, self.window.window, &root, &x, &y, &width, &height, &border_width, &depth) == 0) {
            slog.warn("Failed to read the panel's position", .{});
            return null;
        }
        return .{ .left = x, .top = y, .right = x + @as(i32, @intCast(width)), .bottom = y + @as(i32, @intCast(height)) };
    }

    /// Null, logged, if the window's position can't be read.
    pub fn topLeft(self: *const PanelWindow) ?win32.POINT {
        const rect = self.bounds() orelse return null;
        return .{ .x = rect.left, .y = rect.top };
    }

    pub fn ownWindow(self: *const PanelWindow) xlib.Window {
        return self.window.window;
    }

    pub fn recordKey(self: *const PanelWindow) usize {
        return self.window.window;
    }

    pub fn setClickThrough(self: *const PanelWindow, is_click_through: bool) void {
        const connection = connection_mod.current() orelse return;
        popup_window.setClickThrough(connection, self.window.window, is_click_through);
    }

    pub fn windowId(self: *const PanelWindow) window_id.WindowId {
        return .fromInt(self.window.window);
    }

    /// `screen` in the window's own pixels.
    pub fn clientPoint(self: *const PanelWindow, screen: window_event.Point) window_event.Point {
        const top_left = self.topLeft() orelse return screen;
        return .{ .x = screen.x - top_left.x, .y = screen.y - top_left.y };
    }

    /// X reports every leave anyway, as the window asks for LeaveNotify.
    pub fn trackPointerLeave(self: *const PanelWindow) bool {
        _ = self;
        return true;
    }

    pub fn capturePointer(self: *const PanelWindow) void {
        pointer_capture.capture(self.window.window);
    }

    pub fn releasePointer(self: *const PanelWindow) void {
        _ = self;
        pointer_capture.release();
    }

    /// Restarts the timer if it's running; each firing arrives as a timer event with `id`, through the main loop and handleTimer.
    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        const mailbox = g_mailbox orelse return error.MissingMailbox;
        try mailbox.startTimer(try self.loopTimerId(id), interval_ms);
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        const mailbox = g_mailbox orelse return;
        mailbox.stopTimer(self.loopTimerId(id) catch return);
    }

    /// The last frame again, as X keeps no copy of a window's pixels; nothing before the first frame.
    fn represent(self: *const PanelWindow) void {
        const bitmap = if (self.bitmap) |*drawn| drawn else return;
        const connection = connection_mod.current() orelse return;
        // Debug only, as it's per frame; the last frame stays up until the next one.
        self.window.present(connection, bitmap.canvas()) catch |err| slog.debug("Failed to present a panel: {}", .{err});
    }

    fn show(self: *PanelWindow) void {
        if (self.is_shown) return;
        self.is_shown = true;
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMapRaised(connection.display, self.window.window);
    }

    fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        if (width != self.width or height != self.height) {
            const connection = connection_mod.current() orelse return error.MissingConnection;
            _ = xlib.XResizeWindow(connection.display, self.window.window, @intCast(@max(width, 1)), @intCast(@max(height, 1)));
            self.width = width;
            self.height = height;
        }
        return OverlayBitmap.ensureSize(&self.bitmap, width, height);
    }

    /// Its slot in the registry, which attachOwner must have filled.
    fn loopTimerId(self: *const PanelWindow, id: usize) !usize {
        if (id >= TIMERS_PER_PANEL) return error.TimerIdTooLarge;
        const slot = slotOf(self.window.window) orelse return error.MissingOwner;
        return TIMER_ID_BASE + slot * TIMERS_PER_PANEL + id;
    }
};

/// Main thread only, as is every global here.
var g_classes: [MAX_CLASSES]?Class = @splat(null);
var g_entries: [MAX_PANELS]?Entry = @splat(null);
/// Null until setMailbox, which panel timers need.
var g_mailbox: ?Mailbox = null;

/// Records `handle` for the panels of `class_name`, which attachOwner then routes their input to.
pub fn PanelClass(comptime Owner: type, comptime class_name: [*:0]const u8, comptime handle: fn (*Owner, WindowEvent) bool) type {
    return struct {
        pub fn register(instance: Instance) !void {
            _ = instance;
            if (classHandler(class_name) != null) return;
            for (&g_classes) |*slot| {
                if (slot.* != null) continue;
                slot.* = .{ .name = class_name, .handler = handleErased };
                return;
            }
            return error.TooManyClasses;
        }

        fn handleErased(owner: *anyopaque, event: WindowEvent) bool {
            return handle(@ptrCast(@alignCast(owner)), event);
        }
    };
}

/// Where panel timers go; main thread, before any panel starts one.
pub fn setMailbox(mailbox: ?Mailbox) void {
    g_mailbox = mailbox;
}

/// Hands a panel window's input to its owner, and shows an exposed one again; the main loop hands it every X event.
pub fn handleXEvent(event: *const xlib.XEvent) void {
    const slot = slotOf(event.xany.window) orelse return;
    const entry = g_entries[slot] orelse return;
    const decoded = WindowEvent.fromXEvent(event) orelse return;
    if (decoded == .paint) return entry.panel.represent();
    _ = entry.handler(entry.owner, decoded);
}

/// Whether `delivery` was a panel's timer, which it then hands to its owner.
pub fn handleTimer(delivery: mailbox_mod.Delivery) bool {
    const id = switch (delivery) {
        .timer => |timer_id| timer_id,
        .posted => return false,
    };
    if (id < TIMER_ID_BASE) return false;
    const slot = (id - TIMER_ID_BASE) / TIMERS_PER_PANEL;
    if (slot >= MAX_PANELS) return false;
    const entry = g_entries[slot] orelse return true;
    _ = entry.handler(entry.owner, .{ .timer = (id - TIMER_ID_BASE) % TIMERS_PER_PANEL });
    return true;
}

/// The shown panels' rects, but `except`'s; as many as `buffer` holds.
pub fn shownBounds(except: xlib.Window, buffer: []win32.RECT) []win32.RECT {
    var count: usize = 0;
    for (g_entries) |slot| {
        const entry = slot orelse continue;
        if (entry.window == except or !entry.panel.is_shown) continue;
        if (count == buffer.len) break;
        buffer[count] = entry.panel.bounds() orelse continue;
        count += 1;
    }
    return buffer[0..count];
}

fn classHandler(class_name: [*:0]const u8) ?Handler {
    for (g_classes) |slot| {
        const class = slot orelse continue;
        if (std.mem.orderZ(u8, class.name, class_name) == .eq) return class.handler;
    }
    return null;
}

fn slotOf(window: xlib.Window) ?usize {
    for (g_entries, 0..) |slot, index| {
        const entry = slot orelse continue;
        if (entry.window == window) return index;
    }
    return null;
}

fn unregister(window: xlib.Window) void {
    const slot = slotOf(window) orelse return;
    g_entries[slot] = null;
}
