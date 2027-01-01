//! X11's side of the configuration window: knots' window on a connection of its own, whose events reach the host through knots' event filter, and whose wait runs the app's own loop.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const displays = @import("displays.zig");
const keysyms = @import("keysyms.zig");
const ceiling = @import("ceiling.zig");
const kwin_stack = @import("kwin_stack.zig");
const window_icon = @import("window_icon.zig");
const window_manager = @import("window_manager.zig");
const desktop_notification = @import("../linux/desktop_notification.zig");
const vulkan_packages = @import("../linux/vulkan_packages.zig");
const dialog_window = @import("../dialog_window.zig");
const key_capture = @import("../key_capture.zig");
const mailbox_mod = @import("../mailbox.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const CaptureInput = key_capture.CaptureInput;
const Mailbox = mailbox_mod.Mailbox;
const Route = dialog_window.Route;
const WindowId = window_id.WindowId;
const slog = log.Scoped("dialog_window");

/// The notification's summary, over each message.
const APP_NAME = "EVE-Maj Preview";
/// The window's timer IDs sit here in the main loop, above the app's and the panels' own.
const TIMER_ID_BASE: usize = 1 << 24;
/// The most device pixels a corner is rounded by, which bounds roundCorners' rectangles.
const MAX_CORNER_PIXELS = 32;

pub const HOOKS_KNOTS_LOOP = true;
pub const REPORTS_MOVE_END = false;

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
    placement: ?geometry.Point = null,
    /// For the window's timers; null until attach.
    mailbox: ?Mailbox = null,
    /// The size its corners were last rounded at, so a move doesn't round them again.
    rounded_size: geometry.Size = .{ .width = 0, .height = 0 },
    /// Whether roundCorners last rounded it rather than leaving it square.
    is_rounded: bool = false,

    pub fn init(route: Route) DialogWindow {
        return .{ .route = route };
    }

    /// Always false, as the window is placed by attach.
    pub fn beginPlacement(self: *DialogWindow, position: geometry.Point) bool {
        self.placement = position;
        return false;
    }

    pub fn endPlacement(self: *const DialogWindow) void {
        _ = self;
    }

    /// `raw_window` is an X window; without `position`, it goes where beginPlacement was given.
    pub fn attach(self: *DialogWindow, raw_window: usize, position: ?geometry.Point, mailbox: ?Mailbox) void {
        const window: xlib.Window = @fromBackingInt(raw_window);
        g_window = self;
        self.window = window;
        self.mailbox = mailbox;
        if (displays.windowRect(window)) |rect| {
            self.roundCorners(rect.size());
        } else slog.warn("Failed to read the configuration window's size to round its corners", .{});
        const connection = connection_mod.current() orelse return;
        // knots gets the window's events on its own connection, so the app's asks for the ones kwin_stack needs.
        _ = xlib.XSelectInput(connection.display, window, xlib.PropertyChangeMask);
        window_icon.apply(connection, window);
        const point = position orelse self.placement orelse return;
        self.placement = null;
        window_manager.moveTo(connection, window, point.x, point.y) catch |err| slog.warn("Failed to place the configuration window: {}", .{err});
    }

    pub fn detach(self: *DialogWindow) void {
        ceiling.set(null);
        const window = self.window orelse return;
        self.window = null;
        const connection = connection_mod.current() orelse return;
        // knots destroys the window next, so it can leave the screen already.
        kwin_stack.unmap(connection, window);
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

    /// Through knots' event filter, as the window manager's close does.
    pub fn requestClose(self: *const DialogWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        connection.sendCloseRequest(window) catch |err| slog.warn("Failed to close the knots configuration window: {}", .{err});
    }

    pub fn pickerOwner(self: *const DialogWindow) ?WindowId {
        const window = self.window orelse return null;
        return handles.windowIdOf(window);
    }

    pub fn setAlwaysOnTop(self: *const DialogWindow, is_enabled: bool) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        window_manager.setAbove(connection, window, is_enabled) catch |err| slog.warn("Failed to keep the configuration window on top: {}", .{err});
        ceiling.set(if (is_enabled) window else null);
        if (is_enabled) kwin_stack.add(connection, window, .settings) else kwin_stack.remove(connection, window);
    }

    /// Through the main loop and handleTimer.
    pub fn startTimer(self: *const DialogWindow, id: usize, interval_ms: u32) !void {
        const mailbox = self.mailbox orelse return error.MissingMailbox;
        try mailbox.startTimer(TIMER_ID_BASE + id, interval_ms);
    }

    pub fn stopTimer(self: *const DialogWindow, id: usize) void {
        const mailbox = self.mailbox orelse return;
        mailbox.stopTimer(TIMER_ID_BASE + id);
    }

    pub fn focus(self: *const DialogWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        window_manager.activate(connection, window) catch |err| slog.warn("Failed to bring the configuration window forward: {}", .{err});
    }

    /// Capped to the smallest monitor, as the window manager keeps one size wherever the window is moved.
    pub fn setMinimumSize(self: *const DialogWindow, minimum: geometry.Size) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        const scale = geometry.dpiToScale(displays.dpi());
        var width = geometry.scalePixels(minimum.width, scale);
        var height = geometry.scalePixels(minimum.height, scale);
        var buffer: [displays.MAX_MONITORS]displays.Monitor = undefined;
        for (displays.list(&buffer)) |monitor| {
            width = @min(width, monitor.rect.width());
            height = @min(height, monitor.rect.height());
        }
        const hints: xlib.XSizeHints = .{ .flags = xlib.PMinSize, .min_width = width, .min_height = height };
        xlib.XSetWMNormalHints(connection.display, window, &hints);
        connection.flush();
    }

    pub fn widen(self: *const DialogWindow, change: i32) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        const rect = displays.windowRect(window) orelse {
            slog.warn("Failed to read the configuration window's size", .{});
            return;
        };
        const width = rect.width() + geometry.scalePixels(change, geometry.dpiToScale(displays.dpi()));
        const bounds = if (displays.forRect(rect)) |monitor| monitor.rect else rect;
        const x = @max(bounds.left, @min(rect.left, bounds.right - width));
        _ = xlib.XMoveResizeWindow(connection.display, window, x, rect.top, xlib.dimensionOf(width), xlib.dimensionOf(rect.height()));
        connection.flush();
    }

    pub fn topLeft(self: *const DialogWindow) ?geometry.Point {
        const window = self.window orelse return null;
        const rect = displays.windowRect(window) orelse {
            slog.warn("Failed to read the configuration window's position", .{});
            return null;
        };
        return rect.topLeft();
    }

    pub fn filterEvent(self: *DialogWindow, event: *const anyopaque) bool {
        const window = self.window orelse return false;
        const x_event: *const xlib.XEvent = @ptrCast(@alignCast(event));
        if (x_event.xany.window != window) return false;
        // Left for knots too, which sizes its swapchain on these.
        if (x_event.type == xlib.ConfigureNotify) {
            const size: geometry.Size = .{ .width = x_event.xconfigure.width, .height = x_event.xconfigure.height };
            if (size.width != self.rounded_size.width or size.height != self.rounded_size.height) self.roundCorners(size);
            return false;
        }
        if (x_event.type == xlib.PropertyNotify) {
            const connection = connection_mod.current() orelse return false;
            if (x_event.xproperty.atom == connection.atoms.net_wm_state) self.roundCorners(self.rounded_size);
            return false;
        }
        const route = self.route;
        // Left for knots too, which tracks its own focus.
        if (x_event.type == xlib.FocusOut) {
            _ = route.handle(route.context, .{ .event = .focus_lost });
            return false;
        }
        if (x_event.type == xlib.ClientMessage) {
            const connection = connection_mod.current() orelse return false;
            if (!connection.isCloseRequest(&x_event.xclient)) return false;
            return route.handle(route.context, .{ .event = .close_requested });
        }
        const input = captureInput(x_event) orelse return false;
        return route.handle(route.context, .{ .capture = input });
    }

    /// Clipped like the panels' corners, as the window manager gives the frameless window none; maximized, it stays square.
    fn roundCorners(self: *DialogWindow, size: geometry.Size) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        self.rounded_size = size;
        const scaled_radius = geometry.scalePixels(dialog_window.CORNER_RADIUS, geometry.dpiToScale(displays.dpi()));
        const is_square = window_manager.isMaximized(connection, window) or size.width < 2 * scaled_radius or size.height < 2 * scaled_radius;
        const radius: usize = if (is_square) 0 else @intCast(std.math.clamp(scaled_radius, 0, MAX_CORNER_PIXELS));
        self.is_rounded = radius > 0;

        var rectangles: [2 * MAX_CORNER_PIXELS + 1]xlib.XRectangle = undefined;
        var rectangle_count: usize = 0;
        for (0..radius) |row| {
            const inset = pixel_buffer.cornerRowInset(radius, row);
            const width: c_ushort = @intCast(size.width - @as(i32, @intCast(2 * inset)));
            rectangles[rectangle_count] = .{ .x = @intCast(inset), .y = @intCast(row), .width = width, .height = 1 };
            rectangles[rectangle_count + 1] = .{ .x = @intCast(inset), .y = @intCast(size.height - 1 - @as(i32, @intCast(row))), .width = width, .height = 1 };
            rectangle_count += 2;
        }
        const middle_height = size.height - @as(i32, @intCast(2 * radius));
        rectangles[rectangle_count] = .{ .x = 0, .y = @intCast(radius), .width = @intCast(size.width), .height = @intCast(middle_height) };
        rectangle_count += 1;

        const region = xlib.XFixesCreateRegion(connection.display, &rectangles, @intCast(rectangle_count));
        defer xlib.XFixesDestroyRegion(connection.display, region);
        xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeBounding, 0, 0, region);
        connection.flush();
    }
};

/// Main thread only.
var g_window: ?*DialogWindow = null;
/// Main thread only; null until setLoopWait, which leaves knots polling its own fds alone.
var g_loop_wait: ?LoopWait = null;

/// A desktop notification, as an X11 desktop has no message box the app can rely on; logged too.
pub fn showError(message: [*:0]const u8) void {
    slog.err("Failed to run the configuration window: {s}", .{message});
    // Kept until it's closed, since it says why something the user asked for didn't happen.
    desktop_notification.show(APP_NAME, message, .never);
}

pub fn showStartError(err: anyerror) void {
    showError(startErrorText(err, vulkan_packages.currentFamily()));
}

/// Runs the main loop's turn once setLoopWait has given it; until then, polls knots' own fds.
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

/// What to install or update, as a Linux desktop often has no Vulkan driver until one is; `family`'s own command where it's known.
fn startErrorText(err: anyerror, family: ?vulkan_packages.Family) [*:0]const u8 {
    return switch (err) {
        error.VulkanUnavailable => if (family) |known| switch (known) {
            inline else => |comptime_family| comptime installText("no Vulkan loader is installed. Install it and Mesa's Vulkan drivers with", comptime_family, .{ .includes_loader = true }),
        } else "The settings window couldn't start, as no Vulkan loader is installed. Install your distribution's Vulkan loader and Mesa's Vulkan drivers.",
        error.IncompatibleDriver, error.NoVulkanDevices => if (family) |known| switch (known) {
            inline else => |comptime_family| comptime installText("no Vulkan driver is installed. Install Mesa's with", comptime_family, .{ .includes_loader = false }),
        } else "The settings window couldn't start, as no Vulkan driver is installed. Install your distribution's Mesa Vulkan drivers.",
        error.NoSuitableDevice, error.UnsupportedVulkanVersion => "The settings window couldn't start, as the graphics driver doesn't support Vulkan 1.3. Update it, or install Mesa's Vulkan drivers.",
        else => "The settings window couldn't start. The log has the details.",
    };
}

/// `problem` ends where the command follows.
fn installText(comptime problem: []const u8, comptime family: vulkan_packages.Family, comptime options: struct { includes_loader: bool }) [:0]const u8 {
    const found = vulkan_packages.packages(family);
    const names = if (options.includes_loader) found.loader ++ " " ++ found.driver else found.driver;
    return std.fmt.comptimePrint("The settings window couldn't start, as {s}: {s} {s}", .{ problem, found.command, names });
}

/// What a hotkey field records, as Windows reports it: keys by their US-layout code, the middle and side buttons on release, and the wheel.
fn captureInput(event: *const xlib.XEvent) ?CaptureInput {
    switch (event.type) {
        xlib.KeyPress, xlib.KeyRelease => {
            var key_event = event.xkey;
            const keysym: u32 = @truncate(xlib.XLookupKeysym(&key_event, 0));
            const code = keysyms.modifierVk(keysym) orelse keysyms.vkFor(keysym) orelse return null;
            if (event.type == xlib.KeyPress) return .{ .key_down = .{ .key = code, .is_extended = false } };
            return .{ .key_up = .{ .key = code, .is_fake_shift = false } };
        },
        xlib.ButtonPress => return switch (event.xbutton.button) {
            xlib.Button4 => .{ .wheel = window_event.WHEEL_NOTCH },
            xlib.Button5 => .{ .wheel = -window_event.WHEEL_NOTCH },
            else => null,
        },
        xlib.ButtonRelease => return switch (event.xbutton.button) {
            // The wheel's notches were taken at their press.
            xlib.Button4, xlib.Button5 => null,
            else => .{ .button_up = keysyms.vkForButton(event.xbutton.button) orelse return null },
        },
        else => return null,
    }
}
