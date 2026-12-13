//! X11's panel window: an ARGB window presented from a canvas, override-redirect or the window manager's, with a registry that routes X events and timers to the panel that owns each window.
const std = @import("std");
const xlib = @import("xlib.zig");
const event_decoder = @import("event_decoder.zig");
const connection_mod = @import("connection.zig");
const argb_window = @import("argb_window.zig");
const popup_window = @import("popup_window.zig");
const displays = @import("displays.zig");
const keysyms = @import("keysyms.zig");
const ceiling = @import("ceiling.zig");
const window_manager = @import("window_manager.zig");
const win32 = @import("../win32.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const fonts = @import("../fonts.zig");
const mailbox_mod = @import("../mailbox.zig");
const pointer_capture = @import("../pointer_capture.zig");
const cursor = @import("../cursor.zig");
const text = @import("../text.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Mailbox = mailbox_mod.Mailbox;
const ResizeEdge = window_manager.ResizeEdge;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("panel_window");

/// Far past the panels and their menus open at once.
const MAX_PANELS = 16;
const MAX_CLASSES = 8;
/// A panel's timer IDs sit above the app's own, by the panel's registry slot, so the main loop can tell them apart.
const TIMER_ID_BASE: usize = 1 << 20;
const TIMERS_PER_PANEL: usize = 1 << 8;
/// The last of a panel's timer IDs, kept back for the settle after a resize, as X11 says nothing when one ends.
const SETTLE_TIMER_ID: usize = TIMERS_PER_PANEL - 1;
const SETTLE_DELAY_MS = 300;
/// How far in from a managed window's edge a press resizes it, as the window manager draws no frame there.
const RESIZE_BORDER_PX = 6;
/// _MOTIF_WM_HINTS' flag saying its decorations field is set, here to none.
const MOTIF_HINTS_DECORATIONS = 1 << 1;
/// Fits a key press's text.
const KEY_TEXT_MAX = 16;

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
    kind: argb_window.Kind = .popup,
    /// The size the settings last asked a managed window for, so a resize by hand isn't undone until they change; null for a popup.
    settled: ?window_event.Size = null,

    /// Hidden until its first present.
    pub fn init(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: win32.RECT, is_topmost: bool) !PanelWindow {
        _ = instance;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        const window: ArgbWindow = try .create(connection, .{ .x = rect.left, .y = rect.top }, .{ .width = rect.right - rect.left, .height = rect.bottom - rect.top }, title, .popup);
        ceiling.keepClear(connection, window.window);
        return .{ .window = window, .allocator = allocator, .class_name = class_name, .is_topmost = is_topmost, .placed = .{ .x = rect.left, .y = rect.top } };
    }

    /// The window manager's window, on the taskbar, without its frame, as the panel draws its own title bar; `client_rect` is the whole window.
    pub fn initNative(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: win32.RECT, is_topmost: bool) !PanelWindow {
        _ = instance;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        const width = client_rect.right - client_rect.left;
        const height = client_rect.bottom - client_rect.top;
        const window: ArgbWindow = try .create(connection, .{ .x = client_rect.left, .y = client_rect.top }, .{ .width = width, .height = height }, title, .managed);
        errdefer window.destroy(connection);
        const atoms = connection.atoms;
        // Flags, functions, decorations, input mode and status, as Motif's window managers read them; every EWMH one does too.
        const motif_hints = [5]c_ulong{ MOTIF_HINTS_DECORATIONS, 0, 0, 0, 0 };
        _ = xlib.XChangeProperty(connection.display, window.window, atoms.motif_wm_hints, atoms.motif_wm_hints, 32, xlib.PropModeReplace, std.mem.sliceAsBytes(&motif_hints).ptr, motif_hints.len);
        const protocols = [_]xlib.Atom{atoms.wm_delete_window};
        if (xlib.XSetWMProtocols(connection.display, window.window, &protocols, protocols.len) == 0) return error.SetProtocolsFailed;
        var panel: PanelWindow = .{
            .window = window,
            .allocator = allocator,
            .class_name = class_name,
            .is_topmost = is_topmost,
            .placed = .{ .x = client_rect.left, .y = client_rect.top },
            .width = width,
            .height = height,
            .kind = .managed,
            .settled = .{ .width = width, .height = height },
        };
        panel.setMinimumSize(1, 1);
        if (is_topmost) window_manager.setAbove(connection, window.window, true) catch |err| slog.warn("Failed to keep the panel on top: {}", .{err});
        return panel;
    }

    /// Kept to while the user resizes a managed window; also where the window manager first places it.
    pub fn setMinimumSize(self: *const PanelWindow, width: i32, height: i32) void {
        const connection = connection_mod.current() orelse return;
        const hints: xlib.XSizeHints = .{ .flags = xlib.PPosition | xlib.PMinSize, .x = self.placed.x, .y = self.placed.y, .min_width = width, .min_height = height };
        xlib.XSetWMNormalHints(connection.display, self.window.window, &hints);
    }

    /// Resizes a managed window when its configured size changes; a maximized one waits until it's restored.
    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        const settled = if (self.settled) |*size| size else return;
        if (settled.width == width and settled.height == height) return;
        if (self.isMaximized()) return;
        settled.* = .{ .width = width, .height = height };
        const connection = connection_mod.current() orelse return;
        _ = xlib.XResizeWindow(connection.display, self.window.window, @intCast(@max(width, 1)), @intCast(@max(height, 1)));
    }

    pub fn isShown(self: *const PanelWindow) bool {
        return self.is_shown;
    }

    pub fn isMaximized(self: *const PanelWindow) bool {
        const connection = connection_mod.current() orelse return false;
        return window_manager.isMaximized(connection, self.window.window);
    }

    pub fn minimize(self: *const PanelWindow) void {
        const connection = connection_mod.current() orelse return;
        window_manager.minimize(connection, self.window.window) catch |err| slog.warn("Failed to minimize a panel: {}", .{err});
    }

    pub fn toggleMaximized(self: *const PanelWindow) void {
        const connection = connection_mod.current() orelse return;
        window_manager.toggleMaximized(connection, self.window.window) catch |err| slog.warn("Failed to maximize or restore a panel: {}", .{err});
    }

    /// Arrives as close_requested, once this event is handled, as the window manager's close does.
    pub fn requestClose(self: *const PanelWindow) void {
        const connection = connection_mod.current() orelse return;
        var event: xlib.XEvent = .{ .xclient = .{
            .type = xlib.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = connection.display,
            .window = self.window.window,
            .message_type = connection.atoms.wm_protocols,
            .format = 32,
            .data = .{ @intCast(connection.atoms.wm_delete_window), xlib.CurrentTime, 0, 0, 0 },
        } };
        if (xlib.XSendEvent(connection.display, self.window.window, 0, xlib.NoEventMask, &event) == 0) slog.warn("Failed to close a panel", .{});
    }

    /// As the taskbar shows it.
    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XStoreName(connection.display, self.window.window, title.ptr);
        _ = xlib.XChangeProperty(connection.display, self.window.window, connection.atoms.net_wm_name, connection.atoms.utf8_string, 8, xlib.PropModeReplace, title.ptr, @intCast(title.len));
    }

    /// Brings a managed window forward with the keyboard, through the window manager.
    pub fn takeKeyboard(self: *const PanelWindow) !void {
        const connection = connection_mod.current() orelse return error.MissingConnection;
        try window_manager.activate(connection, self.window.window);
    }

    /// For the owner's paint event, which X11's panels never send, as handleXEvent shows the frame again itself.
    pub fn paint(self: *const PanelWindow) void {
        self.represent();
    }

    pub fn deinit(self: *PanelWindow) void {
        unregister(self.window.window);
        if (self.bitmap) |bitmap| bitmap.deinit();
        self.font.deinit(self.allocator);
        self.small_font.deinit(self.allocator);
        const connection = connection_mod.current() orelse return;
        ceiling.forget(connection, self.window.window);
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

    /// A popup is raised as it turns on, as the window manager doesn't stack it; a managed window is kept above by the window manager.
    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        if (self.is_topmost == is_topmost) return;
        self.is_topmost = is_topmost;
        switch (self.kind) {
            .popup => self.raiseTopmost(),
            .managed => {
                const connection = connection_mod.current() orelse return;
                window_manager.setAbove(connection, self.window.window, is_topmost) catch |err| slog.warn("Failed to change whether the panel stays on top: {}", .{err});
            },
        }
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
        bitmap.fill(argb);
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

    /// On the screen, as a managed window sits inside the window manager's own; null, logged, if it can't be read.
    pub fn bounds(self: *const PanelWindow) ?win32.RECT {
        return displays.windowRect(self.window.window) orelse {
            slog.warn("Failed to read the panel's position", .{});
            return null;
        };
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

    /// A managed window stays shown while minimized, as mapping it again would restore it.
    fn show(self: *PanelWindow) void {
        if (self.is_shown) return;
        self.is_shown = true;
        const connection = connection_mod.current() orelse return;
        switch (self.kind) {
            .popup => _ = xlib.XMapRaised(connection.display, self.window.window),
            .managed => _ = xlib.XMapWindow(connection.display, self.window.window),
        }
    }

    /// A managed window keeps the size its owner tracks from resized events.
    fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        if (self.kind == .popup and (width != self.width or height != self.height)) {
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
    const panel = entry.panel;
    switch (event.type) {
        xlib.KeyPress => return deliverKeyPress(entry, event),
        xlib.ClientMessage => {
            const connection = connection_mod.current() orelse return;
            const message = &event.xclient;
            if (message.message_type == connection.atoms.wm_protocols and message.data[0] == connection.atoms.wm_delete_window) _ = entry.handler(entry.owner, .close_requested);
            return;
        },
        xlib.ButtonPress => if (panel.kind == .managed and event.xbutton.button == xlib.Button1) {
            if (resizeEdgeAt(panel, event.xbutton.x, event.xbutton.y)) |edge| return startResize(panel, edge, event.xbutton.x_root, event.xbutton.y_root);
        },
        else => {},
    }
    const decoded = event_decoder.fromXEvent(event) orelse return;
    switch (decoded) {
        .paint => return panel.represent(),
        .resized => |size| if (panel.kind == .managed and (size.width != panel.width or size.height != panel.height)) {
            // A resize by hand ends without a word, so it counts as over once the size has settled.
            panel.startTimer(SETTLE_TIMER_ID, SETTLE_DELAY_MS) catch |err| slog.debug("Failed to wait for a panel's resize to end: {}", .{err});
        },
        else => {},
    }
    _ = entry.handler(entry.owner, decoded);
    // X has no WM_SETCURSOR, so the cursor is picked again after each move, unless the move closed the panel.
    if (decoded != .pointer_move or g_entries[slot] == null) return;
    if (!entry.handler(entry.owner, .set_cursor)) cursor.reset(.fromInt(event.xany.window));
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
    const panel_timer_id = (id - TIMER_ID_BASE) % TIMERS_PER_PANEL;
    if (panel_timer_id == SETTLE_TIMER_ID) {
        entry.panel.stopTimer(SETTLE_TIMER_ID);
        _ = entry.handler(entry.owner, .move_ended);
        return true;
    }
    _ = entry.handler(entry.owner, .{ .timer = panel_timer_id });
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

/// The key, as Windows' code for it, then each character it typed, as WM_KEYDOWN and WM_CHAR come.
fn deliverKeyPress(entry: Entry, event: *const xlib.XEvent) void {
    var key_event = event.xkey;
    // Unshifted, as Windows reports the key rather than what Shift makes of it.
    const keysym: u32 = @truncate(xlib.XLookupKeysym(&key_event, 0));
    if (keysyms.vkFor(keysym)) |code| _ = entry.handler(entry.owner, .{ .key_press = code });
    var typed: [KEY_TEXT_MAX]u8 = undefined;
    const length = xlib.XLookupString(&key_event, &typed, typed.len, null, null);
    // Latin-1, which is each code unit's own value.
    for (typed[0..@intCast(@max(length, 0))]) |byte| _ = entry.handler(entry.owner, .{ .text_input = byte });
}

/// Null away from a managed window's edges, or while it's maximized.
fn resizeEdgeAt(panel: *const PanelWindow, x: i32, y: i32) ?ResizeEdge {
    if (panel.isMaximized()) return null;
    const is_left = x < RESIZE_BORDER_PX;
    const is_right = x >= panel.width - RESIZE_BORDER_PX;
    const is_top = y < RESIZE_BORDER_PX;
    const is_bottom = y >= panel.height - RESIZE_BORDER_PX;
    if (is_top) return if (is_left) .top_left else if (is_right) .top_right else .top;
    if (is_bottom) return if (is_left) .bottom_left else if (is_right) .bottom_right else .bottom;
    if (is_left) return .left;
    if (is_right) return .right;
    return null;
}

fn startResize(panel: *const PanelWindow, edge: ResizeEdge, screen_x: i32, screen_y: i32) void {
    const connection = connection_mod.current() orelse return;
    window_manager.startResize(connection, panel.window.window, edge, screen_x, screen_y) catch |err| slog.warn("Failed to resize a panel: {}", .{err});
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
