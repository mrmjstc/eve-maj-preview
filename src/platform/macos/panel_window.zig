//! macOS's panel window: a borderless popup or an ordinary window whose title bar the panel draws, with a registry that routes input and timers to the panel that owns each window.
const std = @import("std");
const displays = @import("displays.zig");
const native = @import("native.zig");
const own_window = @import("own_window.zig");
const window_input = @import("window_input.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const mailbox_mod = @import("../mailbox.zig");
const pointer_capture = @import("../pointer_capture.zig");
const cursor = @import("../cursor.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Mailbox = mailbox_mod.Mailbox;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("panel_window");

/// Far past the panels and their menus open at once.
const MAX_PANELS = 16;
const MAX_CLASSES = 8;
/// A panel's timer IDs sit above the app's own, by the panel's registry slot, so the main loop can tell them apart.
const TIMER_ID_BASE: usize = 1 << 20;
const TIMERS_PER_PANEL: usize = 1 << 8;
/// The configuration window's timers start here.
const TIMER_ID_END: usize = TIMER_ID_BASE + MAX_PANELS * TIMERS_PER_PANEL;

/// A unit is a point, so a panel is the size its settings say on every screen and sharp on a Retina one.
pub const CONTENT_SCALE = displays.PIXELS_PER_POINT;
pub const HAS_NATIVE_FRAME = true;
pub const HAS_SYSTEM_BUTTONS = true;
pub const ABOVE_OVERLAYS_IS_SUPPORTED = false;
pub const Instance = void;

/// Type-erased, so one registry holds every kind of owner.
const Handler = *const fn (owner: *anyopaque, event: WindowEvent) bool;

const Class = struct {
    name: [*:0]const u8,
    handler: Handler,
};

const Entry = struct {
    window: usize,
    /// Borrowed; attachOwner's caller keeps it where it is until deinit.
    panel: *const PanelWindow,
    /// Borrowed, like panel.
    owner: *anyopaque,
    handler: Handler,
};

pub const PanelWindow = struct {
    window: usize,
    /// Borrowed from a PanelClass, which is static; attachOwner finds the class's handler by it.
    class_name: [*:0]const u8,
    is_topmost: bool,
    bitmap: ?OverlayBitmap = null,
    /// The window's width; -1 forces a resize on the first frame.
    width: i32 = -1,
    /// The window's height; like `width`.
    height: i32 = -1,
    /// Where the settings last put the panel, so a drag isn't undone by followPosition until the settings change.
    placed: geometry.Point,
    is_shown: bool = false,
    /// The size the settings last asked a managed window for, so a resize by hand isn't undone until they change; null for a popup.
    settled: ?geometry.Size = null,

    pub fn init(_: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        const window = try own_window.create(.{ .rect = rect, .title = title, .is_topmost = is_topmost, .input = onInput });
        return .{ .window = window, .class_name = class_name, .is_topmost = is_topmost, .placed = rect.topLeft() };
    }

    /// The title bar holds only the system's buttons; `client_rect` is the whole window.
    pub fn initNative(_: Instance, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        const window = try own_window.create(.{ .rect = client_rect, .title = title, .kind = .managed, .is_topmost = is_topmost, .input = onInput });
        return .{
            .window = window,
            .class_name = class_name,
            .is_topmost = is_topmost,
            .placed = client_rect.topLeft(),
            .width = client_rect.width(),
            .height = client_rect.height(),
            .settled = client_rect.size(),
        };
    }

    pub fn deinit(self: *PanelWindow) void {
        if (slotOf(self.window)) |slot| g_entries[slot] = null;
        if (self.bitmap) |*bitmap| bitmap.deinit();
        native.maj_window_destroy(self.window);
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

    pub fn setMinimumSize(self: *const PanelWindow, width: i32, height: i32) void {
        native.maj_window_set_minimum_size(self.window, width, height);
    }

    pub fn minimumOuterSize(_: *const PanelWindow) ?geometry.Size {
        return null;
    }

    pub fn refreshHz(self: *const PanelWindow) ?u32 {
        const hz = native.maj_window_refresh_hz(self.window);
        return if (hz == 0) null else hz;
    }

    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        const settled = if (self.settled) |*size| size else return;
        if (settled.width == width and settled.height == height) return;
        if (self.isMaximized()) return;
        settled.* = .{ .width = width, .height = height };
        own_window.resize(self.window, settled.*);
    }

    pub fn isShown(self: *const PanelWindow) bool {
        return self.is_shown;
    }

    pub fn isMaximized(self: *const PanelWindow) bool {
        return native.maj_window_is_maximized(self.window);
    }

    pub fn minimize(self: *const PanelWindow) void {
        native.maj_window_minimize(self.window);
    }

    pub fn toggleMaximized(self: *const PanelWindow) void {
        native.maj_window_toggle_maximized(self.window);
    }

    pub fn requestClose(self: *const PanelWindow) void {
        native.maj_window_request_close(self.window);
    }

    pub fn systemButtons(self: *const PanelWindow) ?geometry.Rect {
        var found: geometry.Rect = undefined;
        return if (native.maj_window_buttons(self.window, &found)) found else null;
    }

    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        native.maj_window_set_title(self.window, title.ptr);
    }

    pub fn takeKeyboard(self: *const PanelWindow) !void {
        native.maj_window_take_keyboard(self.window);
    }

    pub fn bringForward(self: *const PanelWindow) void {
        native.maj_window_raise(self.window);
    }

    /// Nothing to do, as AppKit keeps the last frame shown.
    pub fn paint(_: *const PanelWindow) void {}

    /// Through the registry, which onInput reads.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        const handler = classHandler(self.class_name) orelse return error.MissingClass;
        for (&g_entries) |*slot| {
            if (slot.* != null) continue;
            slot.* = .{ .window = self.window, .panel = self, .owner = owner, .handler = handler };
            return;
        }
        return error.TooManyPanels;
    }

    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        self.dragTo(x, y);
    }

    pub fn dragTo(self: *PanelWindow, x: i32, y: i32) void {
        self.placed = .{ .x = x, .y = y };
        self.moveTo(x, y);
    }

    /// Keeps `placed`, so followPosition doesn't see a change of settings.
    pub fn moveTo(self: *const PanelWindow, x: i32, y: i32) void {
        own_window.moveTo(self.window, .{ .x = x, .y = y }, null);
    }

    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        if (self.is_topmost == is_topmost) return;
        self.is_topmost = is_topmost;
        native.maj_window_set_topmost(self.window, is_topmost);
    }

    /// Does nothing, as every topmost window shares a level.
    pub fn followAboveOverlays(_: *const PanelWindow, _: bool) void {}

    pub fn raiseTopmost(self: *const PanelWindow) void {
        if (self.is_topmost) native.maj_window_raise(self.window);
    }

    pub fn present(self: *PanelWindow, opacity: u8) void {
        const bitmap = if (self.bitmap) |*drawn| drawn else return;
        native.maj_window_present(self.window, .fromCanvas(bitmap.canvas()), opacity);
        self.show();
    }

    /// A minimized window counts as shown, as showing it again would restore it.
    pub fn show(self: *PanelWindow) void {
        if (self.is_shown) return;
        self.is_shown = true;
        own_window.show(self.window, true);
    }

    pub fn hide(self: *PanelWindow) void {
        if (self.bitmap) |*bitmap| bitmap.deinit();
        self.bitmap = null;
        if (!self.is_shown) return;
        self.is_shown = false;
        own_window.show(self.window, false);
    }

    pub fn bounds(self: *const PanelWindow) ?geometry.Rect {
        return own_window.rect(self.window) orelse {
            slog.warn("Failed to read the panel's position", .{});
            return null;
        };
    }

    pub fn ownWindow(self: *const PanelWindow) window_id.OwnWindow {
        return .fromInt(self.window);
    }

    pub fn windowId(self: *const PanelWindow) window_id.WindowId {
        return .fromInt(self.window);
    }

    pub fn setClickThrough(self: *const PanelWindow, is_click_through: bool) void {
        native.maj_window_set_click_through(self.window, is_click_through);
    }

    pub fn clientPoint(self: *const PanelWindow, screen: geometry.Point) geometry.Point {
        const rect = self.bounds() orelse return screen;
        return .{ .x = screen.x - rect.left, .y = screen.y - rect.top };
    }

    /// AppKit reports every leave anyway.
    pub fn trackPointerLeave(_: *const PanelWindow) bool {
        return true;
    }

    pub fn capturePointer(self: *const PanelWindow) void {
        pointer_capture.capture(self.ownWindow());
    }

    pub fn releasePointer(_: *const PanelWindow) void {
        pointer_capture.release();
    }

    /// Through the main loop and handleTimer.
    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        const mailbox = g_mailbox orelse return error.MissingMailbox;
        try mailbox.startTimer(try self.loopTimerId(id), interval_ms);
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        const mailbox = g_mailbox orelse return;
        mailbox.stopTimer(self.loopTimerId(id) catch return);
    }

    /// A managed window keeps the size its owner tracks from resized events.
    pub fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        if (self.settled == null and (width != self.width or height != self.height)) {
            own_window.resize(self.window, .{ .width = width, .height = height });
            self.width = width;
            self.height = height;
        }
        return OverlayBitmap.ensureSize(&self.bitmap, width, height);
    }

    /// The event loop's ID for the panel's own timer `id`; attachOwner must have run.
    fn loopTimerId(self: *const PanelWindow, id: usize) !usize {
        if (id >= TIMERS_PER_PANEL) return error.TimerIdTooLarge;
        const slot = slotOf(self.window) orelse return error.MissingOwner;
        return TIMER_ID_BASE + slot * TIMERS_PER_PANEL + id;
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
        pub fn register(_: Instance) !void {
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

/// Whether `delivery` was a panel's timer, which it then hands to its owner.
pub fn handleTimer(delivery: mailbox_mod.Delivery) bool {
    const id = switch (delivery) {
        .timer => |timer_id| timer_id,
        .posted => return false,
    };
    if (id < TIMER_ID_BASE or id >= TIMER_ID_END) return false;
    const entry = g_entries[(id - TIMER_ID_BASE) / TIMERS_PER_PANEL] orelse return true;
    _ = entry.handler(entry.owner, .{ .timer = (id - TIMER_ID_BASE) % TIMERS_PER_PANEL });
    return true;
}

pub fn frameInset(_: geometry.Point) i32 {
    return 0;
}

pub fn shownBounds(except: window_id.OwnWindow, buffer: []geometry.Rect) []geometry.Rect {
    var count: usize = 0;
    for (g_entries) |slot| {
        const entry = slot orelse continue;
        if (entry.window == except.toInt() or !entry.panel.is_shown) continue;
        if (count == buffer.len) break;
        buffer[count] = entry.panel.bounds() orelse continue;
        count += 1;
    }
    return buffer[0..count];
}

fn onInput(window: usize, event: native.Event) callconv(.c) void {
    const decoded = window_input.receive(window, event) orelse return;
    const slot = slotOf(window) orelse return;
    const entry = g_entries[slot] orelse return;
    _ = entry.handler(entry.owner, decoded);
    switch (decoded) {
        // AppKit doesn't ask for the cursor, so it's picked again after each move, unless the move closed the panel.
        .pointer_move => {
            if (g_entries[slot] == null) return;
            if (!entry.handler(entry.owner, .set_cursor)) cursor.reset(.fromInt(window));
        },
        .pointer_leave => cursor.reset(.fromInt(window)),
        else => {},
    }
}

fn classHandler(class_name: [*:0]const u8) ?Handler {
    for (g_classes) |slot| {
        const class = slot orelse continue;
        if (std.mem.orderZ(u8, class.name, class_name) == .eq) return class.handler;
    }
    return null;
}

fn slotOf(window: usize) ?usize {
    for (g_entries, 0..) |slot, index| {
        const entry = slot orelse continue;
        if (entry.window == window) return index;
    }
    return null;
}
