//! X11's panel window: an ARGB window presented from a canvas, override-redirect or the window manager's, with a registry that routes X events and timers to the panel that owns each window.
const std = @import("std");
const xlib = @import("xlib.zig");
const event_decoder = @import("event_decoder.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const argb_window = @import("argb_window.zig");
const popup_window = @import("popup_window.zig");
const displays = @import("displays.zig");
const keysyms = @import("keysyms.zig");
const ceiling = @import("ceiling.zig");
const topmost = @import("topmost.zig");
const kwin_stack = @import("kwin_stack.zig");
const window_manager = @import("window_manager.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const mailbox_mod = @import("../mailbox.zig");
const pointer_capture = @import("../pointer_capture.zig");
const cursor = @import("../cursor.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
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
/// Fits a key press's text.
const KEY_TEXT_MAX = 16;

pub const HAS_NATIVE_FRAME = false;
pub const ABOVE_OVERLAYS_IS_SUPPORTED = false;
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
    /// Borrowed from a PanelClass, which is static; attachOwner finds the class's handler by it.
    class_name: [*:0]const u8,
    is_topmost: bool,
    bitmap: ?OverlayBitmap = null,
    /// The window's width; -1 forces a resize on the first frame.
    width: i32 = -1,
    /// The window's height; like `width`.
    height: i32 = -1,
    /// Where the settings last put the panel, so a drag isn't undone by followPosition until the settings change.
    placed: geometry.Point = .{ .x = 0, .y = 0 },
    /// The last opacity shown, so it's only set again when it changes.
    opacity: u8 = 255,
    is_shown: bool = false,
    /// Kept under the app's other panels.
    is_beneath_overlays: bool = false,
    kind: argb_window.Kind = .popup,
    /// The size the settings last asked a managed window for, so a resize by hand isn't undone until they change; null for the other kinds.
    settled: ?geometry.Size = null,

    /// A popup, or the window manager's to stack where a popup would cover the desktop's own menus.
    pub fn init(instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        _ = instance;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        if (!window_manager.popupsCoverDesktop(connection)) return initPopup(connection, class_name, title, rect, is_topmost);
        var window: ArgbWindow = try .init(connection, rect.topLeft(), rect.size(), title, .overlay);
        errdefer window.deinit(connection);
        try window_manager.prepareOverlay(connection, window.window);
        return .{ .window = window, .class_name = class_name, .is_topmost = is_topmost, .placed = rect.topLeft(), .kind = .overlay };
    }

    pub fn initMenu(instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect) !PanelWindow {
        _ = instance;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        return initPopup(connection, class_name, title, rect, true);
    }

    fn initPopup(connection: *const Connection, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        const window: ArgbWindow = try .init(connection, rect.topLeft(), rect.size(), title, .popup);
        ceiling.keepClear(connection, window.window);
        return .{ .window = window, .class_name = class_name, .is_topmost = is_topmost, .placed = rect.topLeft() };
    }

    /// The window manager's, without its frame; `client_rect` is the whole window.
    pub fn initNative(instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        _ = instance;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        const width = client_rect.width();
        const height = client_rect.height();
        var window: ArgbWindow = try .init(connection, client_rect.topLeft(), .{ .width = width, .height = height }, title, .managed);
        errdefer window.deinit(connection);
        window_manager.removeDecorations(connection, window.window);
        try window_manager.takeCloseRequests(connection, window.window);
        var panel: PanelWindow = .{
            .window = window,
            .class_name = class_name,
            .is_topmost = is_topmost,
            .placed = client_rect.topLeft(),
            .width = width,
            .height = height,
            .kind = .managed,
            .settled = .{ .width = width, .height = height },
        };
        panel.setMinimumSize(1, 1);
        return panel;
    }

    pub fn clientSize(self: *const PanelWindow) geometry.Size {
        return .{ .width = self.width, .height = self.height };
    }

    pub fn setClientSize(self: *PanelWindow, size: geometry.Size) void {
        self.width = size.width;
        self.height = size.height;
    }

    pub fn placedAt(self: *const PanelWindow) geometry.Point {
        return self.placed;
    }

    pub fn setPlaced(self: *PanelWindow, place: geometry.Point) void {
        self.placed = place;
    }

    /// Also sets where the window manager first places the window, as the same hints carry both.
    pub fn setMinimumSize(self: *const PanelWindow, width: i32, height: i32) void {
        const connection = connection_mod.current() orelse return;
        const hints: xlib.XSizeHints = .{ .flags = xlib.PPosition | xlib.PMinSize, .x = self.placed.x, .y = self.placed.y, .min_width = width, .min_height = height };
        xlib.XSetWMNormalHints(connection.display, self.window.window, &hints);
    }

    pub fn minimumOuterSize(_: *const PanelWindow) ?geometry.Size {
        return null;
    }

    pub fn refreshHz(_: *const PanelWindow) ?u32 {
        return null;
    }

    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        const settled = if (self.settled) |*size| size else return;
        if (settled.width == width and settled.height == height) return;
        if (self.isMaximized()) return;
        settled.* = .{ .width = width, .height = height };
        const connection = connection_mod.current() orelse return;
        _ = xlib.XResizeWindow(connection.display, self.window.window, xlib.dimensionOf(width), xlib.dimensionOf(height));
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

    pub fn requestClose(self: *const PanelWindow) void {
        const connection = connection_mod.current() orelse return;
        connection.sendCloseRequest(self.window.window) catch |err| slog.warn("Failed to close a panel: {}", .{err});
    }

    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        const connection = connection_mod.current() orelse return;
        _ = xlib.XStoreName(connection.display, self.window.window, title.ptr);
        _ = xlib.XChangeProperty(connection.display, self.window.window, connection.atoms.net_wm_name, connection.atoms.utf8_string, 8, xlib.PropModeReplace, title.ptr, @intCast(title.len));
    }

    /// Through the window manager.
    pub fn takeKeyboard(self: *const PanelWindow) !void {
        const connection = connection_mod.current() orelse return error.MissingConnection;
        try window_manager.activate(connection, self.window.window);
    }

    pub fn bringForward(self: *const PanelWindow) void {
        const connection = connection_mod.current() orelse return;
        self.raise(connection);
    }

    /// For the owner's paint event, which X11's panels never send, as handleXEvent shows the frame again itself.
    pub fn paint(self: *const PanelWindow) void {
        self.presentAgain();
    }

    pub fn deinit(self: *PanelWindow) void {
        unregister(self.window.window);
        if (self.bitmap) |*bitmap| bitmap.deinit();
        const connection = connection_mod.current() orelse return;
        ceiling.forget(connection, self.window.window);
        kwin_stack.remove(connection, self.window.window);
        self.window.deinit(connection);
    }

    /// Through the registry, which handleXEvent reads.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        const handler = classHandler(self.class_name) orelse return error.MissingClass;
        for (&g_entries) |*slot| {
            if (slot.* != null) continue;
            slot.* = .{ .window = self.window.window, .panel = self, .owner = owner, .handler = handler };
            return;
        }
        return error.TooManyPanels;
    }

    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        self.placed = .{ .x = x, .y = y };
        self.moveTo(x, y);
    }

    /// Keeps `placed`, so followPosition doesn't see a change of settings.
    pub fn moveTo(self: *const PanelWindow, x: i32, y: i32) void {
        const connection = connection_mod.current() orelse return;
        if (self.kind == .overlay and self.is_shown) {
            // XMoveWindow's request would be kept off the taskbar.
            window_manager.moveTo(connection, self.window.window, x, y) catch |err| slog.warn("Failed to move a panel: {}", .{err});
            return;
        }
        _ = xlib.XMoveWindow(connection.display, self.window.window, x, y);
    }

    /// A popup is raised as it turns on, as the window manager doesn't stack it; any other window is kept above by the window manager.
    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        if (self.is_topmost == is_topmost) return;
        self.is_topmost = is_topmost;
        if (self.kind == .popup) return self.raiseTopmost();
        // A hidden one's states are set as it's shown.
        if (!self.is_shown) return;
        const connection = connection_mod.current() orelse return;
        window_manager.setAbove(connection, self.window.window, is_topmost) catch |err| slog.warn("Failed to change whether the panel stays on top: {}", .{err});
        if (!is_topmost) return kwin_stack.remove(connection, self.window.window);
        kwin_stack.add(connection, self.window.window, self.rank());
        kwin_stack.bringForward(connection, self.window.window);
    }

    /// Ignores `is_above`: window managers keep popups above a managed window, so the panel goes under them whichever it is.
    pub fn followAboveOverlays(self: *PanelWindow, is_above: bool) void {
        _ = is_above;
        self.is_beneath_overlays = true;
    }

    /// Every panel draws its own frame here.
    pub fn followSquareFrame(self: *const PanelWindow, border: ?u32) void {
        _ = self;
        _ = border;
    }

    pub fn raiseTopmost(self: *const PanelWindow) void {
        if (!self.is_topmost) return;
        const connection = connection_mod.current() orelse return;
        self.raise(connection);
    }

    /// To the top, or as high as is_beneath_overlays or the window manager lets it.
    fn raise(self: *const PanelWindow, connection: *const Connection) void {
        if (self.kind != .popup) return kwin_stack.bringForward(connection, self.window.window);
        const lowest = if (self.is_beneath_overlays) ceiling.lowestShown(connection, self.window.window) else null;
        if (lowest) |sibling| topmost.putBehind(connection, self.window.window, sibling) else topmost.raise(connection, self.window.window);
    }

    pub fn present(self: *PanelWindow, opacity: u8) void {
        const connection = connection_mod.current() orelse return;
        if (self.opacity != opacity) {
            self.opacity = opacity;
            popup_window.setOpacity(connection, self.window.window, opacity);
        }
        self.presentAgain();
        self.show();
    }

    pub fn hide(self: *PanelWindow) void {
        if (self.bitmap) |*bitmap| bitmap.deinit();
        self.bitmap = null;
        if (!self.is_shown) return;
        self.is_shown = false;
        const connection = connection_mod.current() orelse return;
        kwin_stack.remove(connection, self.window.window);
        _ = xlib.XUnmapWindow(connection.display, self.window.window);
    }

    /// For a managed window, without the window manager's frame.
    pub fn bounds(self: *const PanelWindow) ?geometry.Rect {
        return displays.windowRect(self.window.window) orelse {
            slog.warn("Failed to read the panel's position", .{});
            return null;
        };
    }

    pub fn ownWindow(self: *const PanelWindow) window_id.OwnWindow {
        return handles.ownWindowOf(self.window.window);
    }

    pub fn setClickThrough(self: *const PanelWindow, is_click_through: bool) void {
        const connection = connection_mod.current() orelse return;
        popup_window.setClickThrough(connection, self.window.window, is_click_through);
    }

    pub fn windowId(self: *const PanelWindow) window_id.WindowId {
        return handles.windowIdOf(self.window.window);
    }

    pub fn clientPoint(self: *const PanelWindow, screen: geometry.Point) geometry.Point {
        const rect = self.bounds() orelse return screen;
        return .{ .x = screen.x - rect.left, .y = screen.y - rect.top };
    }

    /// X reports every leave anyway, as the window asks for LeaveNotify.
    pub fn trackPointerLeave(self: *const PanelWindow) bool {
        _ = self;
        return true;
    }

    pub fn capturePointer(self: *const PanelWindow) void {
        pointer_capture.capture(self.ownWindow());
    }

    pub fn releasePointer(self: *const PanelWindow) void {
        _ = self;
        pointer_capture.release();
    }

    /// Through the main loop and handleTimer.
    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        const mailbox = g_mailbox orelse return error.MissingMailbox;
        try mailbox.startTimer(try self.loopTimerId(id), interval_ms);
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        const mailbox = g_mailbox orelse return;
        const timer_id = self.loopTimerId(id) catch |err| {
            slog.warn("Failed to stop a panel's timer: {}", .{err});
            return;
        };
        mailbox.stopTimer(timer_id);
    }

    /// The last frame again, as X keeps no copy of a window's pixels; nothing before the first frame.
    fn presentAgain(self: *const PanelWindow) void {
        const bitmap = if (self.bitmap) |*drawn| drawn else return;
        const connection = connection_mod.current() orelse return;
        // Debug only, as it's per frame; the last frame stays up until the next one.
        self.window.present(connection, bitmap.canvas()) catch |err| slog.debug("Failed to present a panel: {}", .{err});
    }

    /// A managed window stays shown while minimized, as mapping it again would restore it.
    pub fn show(self: *PanelWindow) void {
        if (self.is_shown) return;
        self.is_shown = true;
        const connection = connection_mod.current() orelse return;
        if (self.kind == .popup) {
            self.raise(connection);
            _ = xlib.XMapWindow(connection.display, self.window.window);
            return;
        }
        self.setInitialStates(connection);
        if (self.is_topmost) kwin_stack.add(connection, self.window.window, self.rank());
        const place = if (self.kind == .overlay) self.bounds() else null;
        kwin_stack.map(connection, self.window.window);
        // The window manager picks an overlay's first place itself.
        if (place) |rect| self.moveTo(rect.left, rect.top);
    }

    /// Only the Map is the window manager's to size, so only it is `.managed`.
    fn rank(self: *const PanelWindow) kwin_stack.Rank {
        return if (self.kind == .managed) .map else .panel;
    }

    fn setInitialStates(self: *const PanelWindow, connection: *const Connection) void {
        const window = self.window.window;
        if (self.kind == .overlay) return window_manager.setOverlayStates(connection, window, self.is_topmost);
        window_manager.setInitialStates(connection, window, if (self.is_topmost) &.{connection.atoms.net_wm_state_above} else &.{});
    }

    /// A managed window keeps the size its owner tracks from resized events.
    pub fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        if (self.kind != .managed and (width != self.width or height != self.height)) {
            const connection = connection_mod.current() orelse return error.MissingConnection;
            _ = xlib.XResizeWindow(connection.display, self.window.window, xlib.dimensionOf(width), xlib.dimensionOf(height));
            self.width = width;
            self.height = height;
        }
        return OverlayBitmap.ensureSize(&self.bitmap, width, height);
    }

    /// The event loop's ID for the panel's own timer `id`; attachOwner must have run.
    fn loopTimerId(self: *const PanelWindow, id: usize) !usize {
        if (id >= TIMERS_PER_PANEL) return error.TimerIdTooLarge;
        const slot = slotOf(self.window.window) orelse return error.MissingOwner;
        return loopTimerIdAt(slot, id);
    }
};

/// Main thread only.
var g_classes: [MAX_CLASSES]?Class = @splat(null);
/// Main thread only.
var g_entries: [MAX_PANELS]?Entry = @splat(null);
/// Main thread only; null until setMailbox, which panel timers need.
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
            if (connection.isCloseRequest(&event.xclient)) _ = entry.handler(entry.owner, .close_requested);
            return;
        },
        xlib.ButtonPress => if (panel.kind == .managed and event.xbutton.button == xlib.Button1) {
            if (resizeEdgeAt(panel, event.xbutton.x, event.xbutton.y)) |edge| return startResize(panel, edge, event.xbutton.x_root, event.xbutton.y_root);
        },
        else => {},
    }
    const decoded = event_decoder.fromXEvent(event) orelse return;
    switch (decoded) {
        .paint => return panel.presentAgain(),
        .resized => |size| if (panel.kind == .managed and (size.width != panel.width or size.height != panel.height)) {
            // A resize by hand ends without a word, so it counts as over once the size has settled.
            panel.startTimer(SETTLE_TIMER_ID, SETTLE_DELAY_MS) catch |err| slog.debug("Failed to wait for a panel's resize to end: {}", .{err});
        },
        .pointer_move, .pointer_leave, .left_press, .left_release, .right_press, .right_release, .wheel, .key_press, .text_input, .focus_lost, .close_requested, .capture_lost, .timer, .set_cursor, .move_ended, .caption_double_click => {},
    }
    _ = entry.handler(entry.owner, decoded);
    // X has no WM_SETCURSOR, so the cursor is picked again after each move, unless the move closed the panel.
    if (decoded != .pointer_move or g_entries[slot] == null) return;
    if (!entry.handler(entry.owner, .set_cursor)) cursor.reset(handles.windowIdOf(event.xany.window));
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

pub fn frameInset(_: geometry.Point) i32 {
    return 0;
}

pub fn shownBounds(except: window_id.OwnWindow, buffer: []geometry.Rect) []geometry.Rect {
    const left_out = handles.windowOf(except.windowId());
    var count: usize = 0;
    for (g_entries) |slot| {
        const entry = slot orelse continue;
        if (entry.window == left_out or !entry.panel.is_shown) continue;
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

/// Ends the window's timers too, as DestroyWindow does on Windows; the slot's next panel would get them otherwise.
fn unregister(window: xlib.Window) void {
    const slot = slotOf(window) orelse return;
    g_entries[slot] = null;
    const mailbox = g_mailbox orelse return;
    for (0..TIMERS_PER_PANEL) |id| mailbox.stopTimer(loopTimerIdAt(slot, id));
}

/// `id` must be below TIMERS_PER_PANEL.
fn loopTimerIdAt(slot: usize, id: usize) usize {
    return TIMER_ID_BASE + slot * TIMERS_PER_PANEL + id;
}
