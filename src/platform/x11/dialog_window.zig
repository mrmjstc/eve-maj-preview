//! X11's side of the configuration window: knots' window on a connection of its own, whose events reach the host through knots' event filter, and whose wait runs the app's own loop.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const keysyms = @import("keysyms.zig");
const ceiling = @import("ceiling.zig");
const window_manager = @import("window_manager.zig");
const win32 = @import("../win32.zig");
const dialog_window = @import("../dialog_window.zig");
const key_capture = @import("../key_capture.zig");
const mailbox_mod = @import("../mailbox.zig");
const vk = @import("../virtual_keys.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const CaptureInput = key_capture.CaptureInput;
const Mailbox = mailbox_mod.Mailbox;
const Route = dialog_window.Route;
const slog = log.Scoped("dialog_window");

/// The window's timer IDs sit here in the main loop, above the app's and the panels' own.
const TIMER_ID_BASE: usize = 1 << 24;
/// One wheel notch, as Windows counts it.
const WHEEL_NOTCH = 120;
/// The panels' palette.WINDOW_RADIUS, in logical pixels.
const CORNER_RADIUS = 8;
/// The most device pixels a corner is rounded by, which bounds roundCorners' rectangles.
const MAX_CORNER_PIXELS = 32;

/// The main loop's turn, which knots' wait runs so the app's own events keep coming while the window is open.
pub const LoopWait = struct {
    context: *anyopaque,
    /// Until one of `fds` is ready or `timeout_ms` passes (-1 for no limit); may return early.
    wait: *const fn (context: *anyopaque, fds: []std.posix.pollfd, timeout_ms: i32) void,
};

pub const DialogWindow = struct {
    route: Route,
    /// knots' window; null until attach.
    window: ?xlib.Window = null,
    /// Where it's moved once attached, as X11 has no hook to place it as it's made.
    placement: ?win32.POINT = null,
    /// For the window's timers; null until attach.
    mailbox: ?Mailbox = null,
    /// The size its corners were last rounded at, so a move doesn't round them again.
    rounded_size: win32.SIZE = .{ .cx = 0, .cy = 0 },
    /// Whether roundCorners last rounded it rather than leaving it square.
    is_rounded: bool = false,

    pub fn init(route: Route) DialogWindow {
        return .{ .route = route };
    }

    /// Always false, as the window is placed by attach.
    pub fn beginPlacement(self: *DialogWindow, position: win32.POINT) bool {
        self.placement = position;
        return false;
    }

    pub fn endPlacement(self: *const DialogWindow) void {
        _ = self;
    }

    /// Once knots has made `raw_window`; `position` is where it goes.
    /// `mailbox`: where the window's timers run.
    pub fn attach(self: *DialogWindow, raw_window: usize, position: ?win32.POINT, mailbox: ?Mailbox) void {
        g_window = self;
        self.window = raw_window;
        self.mailbox = mailbox;
        if (displays.windowRect(raw_window)) |rect| {
            self.roundCorners(.{ .cx = win32.rectWidth(rect), .cy = win32.rectHeight(rect) });
        } else slog.warn("Failed to read the configuration window's size to round its corners", .{});
        const point = position orelse self.placement orelse return;
        self.placement = null;
        const connection = connection_mod.current() orelse return;
        window_manager.moveTo(connection, raw_window, point.x, point.y) catch |err| slog.warn("Failed to place the configuration window: {}", .{err});
    }

    /// Once the window has closed.
    pub fn detach(self: *DialogWindow) void {
        ceiling.set(null);
        self.window = null;
    }

    /// Nothing to style, as the window manager draws no frame; see drawsOwnFrame.
    pub fn styleFrame(self: *const DialogWindow, border_argb: u32) void {
        _ = self;
        _ = border_argb;
    }

    /// While its corners are rounded; maximized, it goes without a border like any window.
    pub fn drawsOwnFrame(self: *const DialogWindow) bool {
        return self.is_rounded;
    }

    /// Arrives as close_requested, through knots' event filter, as the window manager's close does.
    pub fn requestClose(self: *const DialogWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        var event: xlib.XEvent = .{ .xclient = .{
            .type = xlib.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = connection.display,
            .window = window,
            .message_type = connection.atoms.wm_protocols,
            .format = 32,
            .data = .{ @intCast(connection.atoms.wm_delete_window), xlib.CurrentTime, 0, 0, 0 },
        } };
        if (xlib.XSendEvent(connection.display, window, 0, xlib.NoEventMask, &event) == 0) slog.warn("Failed to close the knots configuration window", .{});
        connection.flush();
    }

    pub fn setAlwaysOnTop(self: *const DialogWindow, is_enabled: bool) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        window_manager.setAbove(connection, window, is_enabled) catch |err| slog.warn("Failed to keep the configuration window on top: {}", .{err});
        // Thumbnails and panels would otherwise cover it.
        ceiling.set(if (is_enabled) window else null);
    }

    /// Restarts it if it's running; each firing reaches the route as a timer event with `id`, through the main loop and handleTimer.
    pub fn startTimer(self: *const DialogWindow, id: usize, interval_ms: u32) !void {
        const mailbox = self.mailbox orelse return error.MissingMailbox;
        try mailbox.startTimer(TIMER_ID_BASE + id, interval_ms);
    }

    pub fn stopTimer(self: *const DialogWindow, id: usize) void {
        const mailbox = self.mailbox orelse return;
        mailbox.stopTimer(TIMER_ID_BASE + id);
    }

    /// Restored if it's minimized.
    pub fn focus(self: *const DialogWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        window_manager.activate(connection, window) catch |err| slog.warn("Failed to bring the configuration window forward: {}", .{err});
    }

    /// By `change` logical pixels, keeping its left edge unless that would push it off its monitor.
    pub fn widen(self: *const DialogWindow, change: i32) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        const rect = displays.windowRect(window) orelse {
            slog.warn("Failed to read the configuration window's size", .{});
            return;
        };
        const width = win32.rectWidth(rect) + win32.scalePixels(change, win32.dpiToScale(displays.dpi()));
        const bounds = if (displays.forRect(rect)) |monitor| monitor.rect else rect;
        const x = @max(bounds.left, @min(rect.left, bounds.right - width));
        _ = xlib.XMoveResizeWindow(connection.display, window, x, rect.top, @intCast(@max(width, 1)), @intCast(@max(win32.rectHeight(rect), 1)));
        connection.flush();
    }

    /// Null, logged, if it can't be read.
    pub fn topLeft(self: *const DialogWindow) ?win32.POINT {
        const window = self.window orelse return null;
        const rect = displays.windowRect(window) orelse {
            slog.warn("Failed to read the configuration window's position", .{});
            return null;
        };
        return .{ .x = rect.left, .y = rect.top };
    }

    /// Clipped like the panels' corners, as the window manager gives the frameless window none; maximized, it stays square.
    fn roundCorners(self: *DialogWindow, size: win32.SIZE) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        self.rounded_size = size;
        const scaled_radius = win32.scalePixels(CORNER_RADIUS, win32.dpiToScale(displays.dpi()));
        const is_square = window_manager.isMaximized(connection, window) or size.cx < 2 * scaled_radius or size.cy < 2 * scaled_radius;
        const radius: usize = if (is_square) 0 else @intCast(std.math.clamp(scaled_radius, 0, MAX_CORNER_PIXELS));
        self.is_rounded = radius > 0;

        var rectangles: [2 * MAX_CORNER_PIXELS + 1]xlib.XRectangle = undefined;
        var count: usize = 0;
        for (0..radius) |row| {
            const inset = pixel_buffer.cornerRowInset(radius, row);
            const width: c_ushort = @intCast(size.cx - @as(i32, @intCast(2 * inset)));
            rectangles[count] = .{ .x = @intCast(inset), .y = @intCast(row), .width = width, .height = 1 };
            rectangles[count + 1] = .{ .x = @intCast(inset), .y = @intCast(size.cy - 1 - @as(i32, @intCast(row))), .width = width, .height = 1 };
            count += 2;
        }
        const middle_height = size.cy - @as(i32, @intCast(2 * radius));
        rectangles[count] = .{ .x = 0, .y = @intCast(radius), .width = @intCast(size.cx), .height = @intCast(middle_height) };
        count += 1;

        const region = xlib.XFixesCreateRegion(connection.display, &rectangles, @intCast(count));
        defer xlib.XFixesDestroyRegion(connection.display, region);
        xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeBounding, 0, 0, region);
        connection.flush();
    }
};

/// Main thread only, as is every global here.
var g_window: ?*DialogWindow = null;
/// Null until setLoopWait, which leaves knots polling its own fds alone.
var g_loop_wait: ?LoopWait = null;

/// Logged, as an X11 desktop has no message box the app can rely on.
pub fn showError(message: [*:0]const u8) void {
    slog.err("Failed to run the configuration window: {s}", .{message});
}

/// knots' event filter: `context` is the DialogWindow; whether the route took `event`, an XEvent of knots' connection.
pub fn filterEvent(context: *anyopaque, event: *const anyopaque) bool {
    const self: *DialogWindow = @ptrCast(@alignCast(context));
    const window = self.window orelse return false;
    const x_event: *const xlib.XEvent = @ptrCast(@alignCast(event));
    if (x_event.xany.window != window) return false;
    // Left for knots too, which sizes its swapchain on these.
    if (x_event.type == xlib.ConfigureNotify) {
        const size: win32.SIZE = .{ .cx = x_event.xconfigure.width, .cy = x_event.xconfigure.height };
        if (size.cx != self.rounded_size.cx or size.cy != self.rounded_size.cy) self.roundCorners(size);
        return false;
    }
    if (x_event.type == xlib.PropertyNotify) {
        const connection = connection_mod.current() orelse return false;
        if (x_event.xproperty.atom == connection.atoms.net_wm_state) self.roundCorners(self.rounded_size);
        return false;
    }
    const route = self.route;
    if (x_event.type == xlib.ClientMessage) {
        const connection = connection_mod.current() orelse return false;
        const message = &x_event.xclient;
        if (message.message_type != connection.atoms.wm_protocols or message.data[0] != connection.atoms.wm_delete_window) return false;
        return route.handle(route.context, .{ .event = .close_requested });
    }
    const input = captureInput(x_event) orelse return false;
    return route.handle(route.context, .{ .capture = input });
}

/// knots' wait, run through the main loop's once setLoopWait has given it; `context` is unused.
pub fn waitForKnots(context: *anyopaque, fds: []std.posix.pollfd, timeout_ms: i32) void {
    _ = context;
    const loop_wait = g_loop_wait orelse {
        _ = std.posix.poll(fds, timeout_ms) catch |err| slog.debug("Failed to wait for the configuration window: {}", .{err});
        return;
    };
    loop_wait.wait(loop_wait.context, fds, timeout_ms);
}

/// The main loop's turn, for knots' wait; main thread, before the window opens.
pub fn setLoopWait(loop_wait: ?LoopWait) void {
    g_loop_wait = loop_wait;
}

/// Whether `delivery` was one of the window's timers, which it then hands to the route.
pub fn handleTimer(delivery: mailbox_mod.Delivery) bool {
    const id = switch (delivery) {
        .timer => |timer_id| timer_id,
        .posted => return false,
    };
    if (id < TIMER_ID_BASE) return false;
    const window = g_window orelse return true;
    _ = window.route.handle(window.route.context, .{ .event = .{ .timer = id - TIMER_ID_BASE } });
    return true;
}

/// What a hotkey field records, as Windows reports it: keys by their US-layout code, the middle and side buttons on release, and the wheel.
fn captureInput(event: *const xlib.XEvent) ?CaptureInput {
    switch (event.type) {
        xlib.KeyPress, xlib.KeyRelease => {
            var key_event = event.xkey;
            const keysym: u32 = @truncate(xlib.XLookupKeysym(&key_event, 0));
            const code = modifierVk(keysym) orelse keysyms.vkFor(keysym) orelse return null;
            if (event.type == xlib.KeyPress) return .{ .key_down = .{ .key = code, .is_extended = false } };
            return .{ .key_up = .{ .key = code, .is_fake_shift = false } };
        },
        xlib.ButtonPress => return switch (event.xbutton.button) {
            xlib.Button4 => .{ .wheel = WHEEL_NOTCH },
            xlib.Button5 => .{ .wheel = -WHEEL_NOTCH },
            else => null,
        },
        xlib.ButtonRelease => return switch (event.xbutton.button) {
            2 => .{ .button_up = vk.VK_MBUTTON },
            8 => .{ .button_up = vk.VK_XBUTTON1 },
            9 => .{ .button_up = vk.VK_XBUTTON2 },
            else => null,
        },
        else => return null,
    }
}

/// The generic code Windows reports for a modifier key, either side; null for any other keysym.
fn modifierVk(keysym: u32) ?u32 {
    return switch (keysym) {
        0xffe1, 0xffe2 => vk.VK_SHIFT,
        0xffe3, 0xffe4 => vk.VK_CONTROL,
        0xffe9, 0xffea => vk.VK_MENU,
        0xffeb, 0xffec => vk.VK_LWIN,
        else => null,
    };
}
