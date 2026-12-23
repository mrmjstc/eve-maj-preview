//! The C interface of the Objective-C code in native/, under native.h's own names.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

pub const Image = extern struct {
    pixels: [*]const u32,
    width: usize,
    height: usize,
    /// From one row's start to the next, in pixels.
    row_width: usize,

    pub fn fromCanvas(canvas: Canvas) Image {
        return .{ .pixels = canvas.pixels, .width = canvas.width, .height = canvas.height, .row_width = canvas.width };
    }

    /// The part of `canvas` inside `part`, or null if none is.
    pub fn fromPart(canvas: Canvas, part: geometry.Rect) ?Image {
        const left: usize = @intCast(@max(part.left, 0));
        const top: usize = @intCast(@max(part.top, 0));
        const right = @min(@as(usize, @intCast(@max(part.right, 0))), canvas.width);
        const bottom = @min(@as(usize, @intCast(@max(part.bottom, 0))), canvas.height);
        if (left >= right or top >= bottom) return null;
        return .{ .pixels = canvas.pixels + top * canvas.width + left, .width = right - left, .height = bottom - top, .row_width = canvas.width };
    }
};

pub const Deliver = *const fn (is_timer: bool, kind: u32, payload: usize) callconv(.c) void;

pub extern fn maj_app_start(deliver: Deliver) void;
pub extern fn maj_loop_turn(timeout_ms: i32) void;
pub extern fn maj_post(kind: u32, payload: usize) void;
pub extern fn maj_timer_start(id: usize, interval_ms: u32) void;
pub extern fn maj_timer_stop(id: usize) void;
pub extern fn maj_loop_wake() void;

pub const EventKind = enum(u32) {
    pointer_move,
    pointer_leave,
    left_press,
    left_release,
    right_press,
    right_release,
    wheel,
    key_press,
    text_input,
    focus_lost,
    resized,
    move_ended,
    close_requested,
};

pub const Event = extern struct {
    kind: EventKind,
    x: i32,
    y: i32,
    value: i32,
};

pub const Input = *const fn (window: usize, event: Event) callconv(.c) void;

pub const WindowKind = enum(u32) { popup, managed, region };

pub const WindowOptions = extern struct {
    rect: geometry.Rect,
    title: ?[*:0]const u8 = null,
    kind: WindowKind = .popup,
    is_topmost: bool = true,
    is_click_through: bool = false,
    input: ?Input = null,
    source: usize = 0,
};

pub const Cursor = enum(u32) {
    arrow,
    crosshair,
    hand,
    text,
    move,
    help,
    resize_horizontal,
    resize_vertical,
    resize_diagonal_down,
    resize_diagonal_up,
};

pub extern fn maj_window_create(options: WindowOptions) usize;
pub extern fn maj_window_destroy(window: usize) void;
pub extern fn maj_window_is_own(window: usize) bool;
pub extern fn maj_window_source(window: usize) usize;
pub extern fn maj_window_is_shown(window: usize) bool;
pub extern fn maj_window_show(window: usize, is_shown: bool) void;
pub extern fn maj_window_rect(window: usize, rect: *geometry.Rect) bool;
pub extern fn maj_window_set_rect(window: usize, rect: geometry.Rect) void;
pub extern fn maj_window_raise(window: usize) void;
pub extern fn maj_window_set_topmost(window: usize, is_topmost: bool) void;
pub extern fn maj_window_set_click_through(window: usize, is_click_through: bool) void;
pub extern fn maj_window_set_title(window: usize, title: [*:0]const u8) void;
pub extern fn maj_window_set_minimum_size(window: usize, width: i32, height: i32) void;
pub extern fn maj_window_take_keyboard(window: usize) void;
pub extern fn maj_window_minimize(window: usize) void;
pub extern fn maj_window_toggle_maximized(window: usize) void;
pub extern fn maj_window_is_maximized(window: usize) bool;
pub extern fn maj_window_request_close(window: usize) void;
pub extern fn maj_window_buttons(window: usize, rect: *geometry.Rect) bool;
pub extern fn maj_window_refresh_hz(window: usize) u32;
pub extern fn maj_window_present(window: usize, image: Image, opacity: u8) void;
pub extern fn maj_window_show_overlay(window: usize, is_shown: bool) void;
pub extern fn maj_window_is_overlay_shown(window: usize) bool;
pub extern fn maj_window_set_background(window: usize, color: u32) void;
pub extern fn maj_window_set_background_opacity(window: usize, opacity: u8) void;
pub extern fn maj_cursor_set(cursor: Cursor) void;

pub const Screen = extern struct {
    id: u32,
    rect: geometry.Rect,
    work: geometry.Rect,
};

pub extern fn maj_screens(screens: [*]Screen, capacity: usize) usize;
pub extern fn maj_screen_name(id: u32, buffer: [*]u8, capacity: usize) usize;
pub extern fn maj_screen_pixels(id: u32, size: *geometry.Point) bool;
pub extern fn maj_cursor_position(point: *geometry.Point) bool;
pub extern fn maj_double_click_ms() u32;

pub const ClientWindow = extern struct {
    window: usize,
    process_id: i32,
    rect: geometry.Rect,
    is_on_screen: bool,
    has_title: bool,
};

pub const ClientEvent = enum(u32) { renamed, minimized, destroyed };

pub extern fn maj_client_windows(windows: [*]ClientWindow, capacity: usize) usize;
pub extern fn maj_client_window(window: usize, found: *ClientWindow) bool;
pub extern fn maj_client_title(window: usize, buffer: [*]u8, capacity: usize) usize;
pub extern fn maj_client_is_minimized(window: usize) bool;
pub extern fn maj_client_is_full_screen(window: usize) bool;
pub extern fn maj_client_close(window: usize) bool;
pub extern fn maj_client_set_minimized(window: usize, is_minimized: bool) bool;
pub extern fn maj_client_leave_full_screen(window: usize) bool;
pub extern fn maj_client_set_rect(window: usize, top_left: geometry.Point, size: ?*const geometry.Size) bool;
pub extern fn maj_client_activate(window: usize) bool;
pub extern fn maj_foreground_window() usize;
pub extern fn maj_foreground_watch(changed: ?*const fn () callconv(.c) void) bool;
pub extern fn maj_client_reports(report: ?*const fn (event: ClientEvent, window: usize) callconv(.c) void) void;
pub extern fn maj_client_watch(window: usize) bool;
pub extern fn maj_client_unwatch(window: usize) void;
pub extern fn maj_process_path(process_id: i32, buffer: [*]u8, capacity: usize) usize;
pub extern fn maj_process_start_seconds(process_id: i32) i64;

pub extern fn maj_capture_start(destination: usize, source: usize, width: i32, height: i32) bool;
pub extern fn maj_capture_resize(destination: usize, width: i32, height: i32) void;
pub extern fn maj_capture_stop(destination: usize) void;
pub extern fn maj_capture_is_lost(destination: usize) bool;

/// `text` lasts only for the call.
pub const Text = *const fn (text: [*]const u8, length: usize) callconv(.c) void;

pub extern fn maj_instance_claim(path: [*:0]const u8) bool;
pub extern fn maj_instance_send(text: [*:0]const u8) void;
pub extern fn maj_app_commands(command: Text, reopen_text: [*:0]const u8, quit: *const fn (is_logout: bool) callconv(.c) void) void;
pub extern fn maj_app_alert(title: [*:0]const u8, message: [*:0]const u8) void;
pub extern fn maj_app_set_in_dock(is_in_dock: bool) void;

pub const TapKind = enum(u32) { key_down, key_up, button_down, button_up, wheel, reset };

pub const TapEvent = extern struct {
    kind: TapKind,
    code: i32,
    /// virtual_keys.zig's MOD_* flags, which native/input.m gives the same values.
    modifiers: u32,
    is_repeat: bool,
};

pub const TapHandler = *const fn (event: TapEvent) callconv(.c) bool;

pub extern fn maj_tap_start(handler: TapHandler) void;
pub extern fn maj_tap_stop() void;
pub extern fn maj_tap_call(function: *const fn (context: *anyopaque) callconv(.c) void, context: *anyopaque) bool;
pub extern fn maj_tap_enable(is_enabled: bool) bool;
pub extern fn maj_key_is_down(code: u16) bool;
pub extern fn maj_button_is_down(button: u32) bool;
pub extern fn maj_held_modifiers() u32;

pub extern fn maj_tray_show(icon: Image, build: *const fn () callconv(.c) void, picked: *const fn (id: u16) callconv(.c) void) bool;
pub extern fn maj_tray_hide() void;
pub extern fn maj_tray_add_item(id: u16, label: [*]const u8, length: usize, is_checked: bool, is_switch: bool, is_enabled: bool) void;
pub extern fn maj_tray_add_rule() void;
pub extern fn maj_tray_begin_submenu(label: [*]const u8, length: usize) void;
pub extern fn maj_tray_end_submenu() void;

pub const DialogKind = enum(u32) { key_down, key_up, button_up, wheel, focus_lost, close_requested };

pub const DialogInput = *const fn (kind: DialogKind, value: i32) callconv(.c) bool;

pub extern fn maj_dialog_attach(window: *anyopaque, input: DialogInput) usize;
pub extern fn maj_dialog_detach() void;
pub extern fn maj_dialog_set_topmost(is_topmost: bool) void;
pub extern fn maj_dialog_request_close() void;

pub const Permission = enum(u32) { screen_recording, accessibility };

pub const PermissionTexts = extern struct {
    title: [*:0]const u8,
    introduction: [*:0]const u8,
    /// By Permission, as `reasons` is.
    names: [2][*:0]const u8,
    reasons: [2][*:0]const u8,
    stale: [*:0]const u8,
    grant: [*:0]const u8,
    granted: [*:0]const u8,
    restart: [*:0]const u8,
    close: [*:0]const u8,
};

pub extern fn maj_permission_is_granted(permission: Permission) bool;
pub extern fn maj_permissions_show(texts: PermissionTexts, restart: *const fn () callconv(.c) void) void;

const testing = std.testing;

test "a picture's part starts at its own corner and stays inside the picture" {
    var pixels: [12]u32 = undefined;
    for (&pixels, 0..) |*pixel, index| pixel.* = @intCast(index);
    const canvas: Canvas = .{ .pixels = &pixels, .width = 4, .height = 3 };
    const part = Image.fromPart(canvas, .{ .left = 2, .top = 1, .right = 9, .bottom = 3 }).?;
    try testing.expectEqual(6, part.pixels[0]);
    try testing.expectEqual(2, part.width);
    try testing.expectEqual(2, part.height);
    try testing.expectEqual(4, part.row_width);
    try testing.expectEqual(null, Image.fromPart(canvas, .{ .left = 4, .top = 0, .right = 8, .bottom = 3 }));
    try testing.expectEqual(null, Image.fromPart(canvas, .{ .left = -8, .top = 0, .right = 0, .bottom = 3 }));
}
