//! macOS's side of the configuration window: knots' window on the app's own run loop, whose input reaches the host first through an event monitor.
const native = @import("native.zig");
const displays = @import("displays.zig");
const key_codes = @import("key_codes.zig");
const own_window = @import("own_window.zig");
const dialog_window = @import("../dialog_window.zig");
const mailbox_mod = @import("../mailbox.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Input = dialog_window.Input;
const Mailbox = mailbox_mod.Mailbox;
const Route = dialog_window.Route;
const slog = log.Scoped("dialog_window");

/// Over each message.
const APP_NAME = "EVE-Maj Preview";
/// The window's timer IDs sit here in the main loop, above the app's and the panels' own.
const TIMER_ID_BASE: usize = 1 << 24;

pub const HOOKS_KNOTS_LOOP = false;
pub const REPORTS_MOVE_END = false;

pub const DialogWindow = struct {
    route: Route,
    /// Its window number; null until attach and after detach.
    window: ?usize = null,
    /// Where it's moved once attached, as knots centers it as it's made.
    placement: ?geometry.Point = null,
    /// For the window's timers; null until attach.
    mailbox: ?Mailbox = null,

    pub fn init(route: Route) DialogWindow {
        return .{ .route = route };
    }

    /// Always false, as the window is placed by attach.
    pub fn beginPlacement(self: *DialogWindow, position: geometry.Point) bool {
        self.placement = position;
        return false;
    }

    pub fn endPlacement(_: *const DialogWindow) void {}

    /// `raw_window` is an NSWindow; without `position`, it goes where beginPlacement was given.
    pub fn attach(self: *DialogWindow, raw_window: usize, position: ?geometry.Point, mailbox: ?Mailbox) void {
        g_window = self;
        self.mailbox = mailbox;
        native.maj_app_set_in_dock(true);
        const window = native.maj_dialog_attach(@ptrFromInt(raw_window), onInput);
        if (window == 0) {
            slog.err("Failed to find the configuration window's number, so it can't be moved", .{});
            return;
        }
        self.window = window;
        const point = position orelse self.placement orelse return;
        self.placement = null;
        own_window.moveTo(window, point, null);
    }

    pub fn detach(self: *DialogWindow) void {
        native.maj_dialog_detach();
        native.maj_app_set_in_dock(false);
        self.window = null;
        g_window = null;
    }

    /// Nothing to style, as macOS draws the frame.
    pub fn styleFrame(_: *const DialogWindow, _: u32) void {}

    pub fn drawsOwnFrame(_: *const DialogWindow) bool {
        return false;
    }

    pub fn requestClose(self: *const DialogWindow) void {
        if (self.window != null) native.maj_dialog_request_close();
    }

    pub fn pickerOwner(self: *const DialogWindow) ?window_id.WindowId {
        return .fromInt(self.window orelse return null);
    }

    pub fn setAlwaysOnTop(_: *const DialogWindow, is_enabled: bool) void {
        // Without the permissions it would cover the window asking for them, and System Settings.
        const has_permissions = native.maj_permission_is_granted(.screen_recording) and native.maj_permission_is_granted(.accessibility);
        native.maj_dialog_set_topmost(is_enabled and has_permissions);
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
        native.maj_window_take_keyboard(self.window orelse return);
    }

    pub fn widen(self: *const DialogWindow, change: i32) void {
        const window = self.window orelse return;
        const rect = own_window.rect(window) orelse {
            slog.warn("Failed to read the configuration window's size", .{});
            return;
        };
        const width = rect.width() + geometry.scalePixels(change, geometry.dpiToScale(displays.DPI));
        const bounds = if (displays.forRect(rect)) |monitor| monitor.rect else rect;
        const left = @max(bounds.left, @min(rect.left, bounds.right - width));
        own_window.moveTo(window, .{ .x = left, .y = rect.top }, .{ .width = width, .height = rect.height() });
    }

    pub fn topLeft(self: *const DialogWindow) ?geometry.Point {
        const rect = own_window.rect(self.window orelse return null) orelse {
            slog.warn("Failed to read the configuration window's position", .{});
            return null;
        };
        return rect.topLeft();
    }

    /// Never called, as HOOKS_KNOTS_LOOP is off.
    pub fn filterEvent(_: *DialogWindow, _: *const anyopaque) bool {
        return false;
    }
};

/// Main thread only; the attached window.
var g_window: ?*DialogWindow = null;

pub fn showError(message: [*:0]const u8) void {
    slog.err("Failed to run the configuration window: {s}", .{message});
    native.maj_app_alert(APP_NAME, message);
}

pub fn showStartError(err: anyerror) void {
    slog.err("Failed to start the configuration window: {}", .{err});
    showError("The settings window couldn't start. The log has the details.");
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

fn onInput(kind: native.DialogKind, value: i32) callconv(.c) bool {
    const window = g_window orelse return false;
    const input = decode(kind, value) orelse return false;
    return window.route.handle(window.route.context, input);
}

/// What a hotkey field records, as Windows reports it, with the generic modifiers its messages carry; null for a key or button without a code.
fn decode(kind: native.DialogKind, value: i32) ?Input {
    return switch (kind) {
        .key_down => .{ .capture = .{ .key_down = .{ .key = key_codes.genericVk(key_codes.vkFor(@intCast(value)) orelse return null), .is_extended = false } } },
        .key_up => .{ .capture = .{ .key_up = .{ .key = key_codes.genericVk(key_codes.vkFor(@intCast(value)) orelse return null), .is_fake_shift = false } } },
        .button_up => .{ .capture = .{ .button_up = key_codes.buttonVk(value) orelse return null } },
        .wheel => .{ .capture = .{ .wheel = @intCast(value) } },
        .focus_lost => .{ .event = .focus_lost },
        .close_requested => .{ .event = .close_requested },
    };
}
