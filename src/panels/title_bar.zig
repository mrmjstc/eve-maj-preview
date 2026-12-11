//! A normal panel window's title bar, drawn in its client area to match the configuration window's: the app's mark, the title and the window's buttons; main thread only.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const panel_window = @import("../platform/panel_window.zig");
const text = @import("../platform/text.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_event = @import("../platform/window_event.zig");
const double_click_mod = @import("double_click.zig");
const glyphs = @import("glyphs.zig");
const panel_chrome = @import("panel_chrome.zig");
const palette = @import("../palette.zig");
const box = @import("../util/box.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const rgba = @import("../util/rgba.zig");
const log = @import("../log.zig");

const Box = box.Box;
const OverlayBitmap = thumbnail_windows.OverlayBitmap;
const PanelWindow = panel_window.PanelWindow;
const Writer = panel_chrome.Writer;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("title_bar");

pub const HEIGHT = palette.TITLE_BAR_HEIGHT;
/// The configuration window shows this image at half size.
const PACKED_MARK = @embedFile("../assets/icon_36x36.rgba.zlib");
const PACKED_MARK_SIZE = 36;
const MARK_SIZE = PACKED_MARK_SIZE / 2;
/// Between the mark and the title, and between the title and the buttons.
const GAP = 8;
/// The configuration window's brand name's size.
const FONT_SIZE = 14;

pub const Button = enum { minimize, maximize, close };

/// What a frame message did to the title bar.
pub const Outcome = struct {
    /// What the window procedure returns; null leaves the message to the window's own handling.
    result: ?win32.LRESULT = null,
    needs_redraw: bool = false,
};

/// What an event did to the title bar.
pub const Reaction = struct {
    /// The bar took the event, so the window doesn't handle it.
    is_handled: bool = false,
    needs_redraw: bool = false,
    /// A press on the bar's background, for the owner to drag the window by; only on X11, as Windows drags its caption itself.
    starts_drag: bool = false,
};

pub const TitleBar = struct {
    font: text.CachedFont = .{},
    /// Straight 0xAARRGGBB; null if it couldn't be unpacked, which the bar survives without.
    mark: ?[MARK_SIZE * MARK_SIZE]u32,
    hovered: ?Button = null,
    /// Held down; the window has the mouse captured until it's let go.
    pressed: ?Button = null,
    /// A WM_NCMOUSELEAVE is armed, to clear the maximize button's hover.
    is_tracking_frame_leave: bool = false,
    /// Presses on the bar's background, where a double click maximizes.
    double_click: double_click_mod.DoubleClick = .{},

    pub fn init() TitleBar {
        return .{ .mark = unpackMark() };
    }

    pub fn deinit(self: *TitleBar, allocator: std.mem.Allocator) void {
        self.font.deinit(allocator);
    }

    pub fn ensureFont(self: *TitleBar, allocator: std.mem.Allocator) !void {
        try self.font.ensure(allocator, "title bar", palette.SEMIBOLD_FACE, FONT_SIZE, .regular);
    }

    /// What a frame of the bar depends on besides its title and width.
    pub fn hash(self: *const TitleBar, hasher: *std.hash.Wyhash, panel: *const PanelWindow) void {
        const state = [_]u8{ buttonCode(self.hovered), buttonCode(self.pressed), @intFromBool(panel.isMaximized()) };
        hasher.update(&state);
    }

    /// The window frame's messages, before the window's own handling of every message but WM_NCCALCSIZE.
    pub fn handleFrameMessage(self: *TitleBar, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) Outcome {
        switch (msg) {
            win32.WM_NCHITTEST => return .{ .result = hitTest(hwnd, wParam, lParam) },
            win32.WM_NCMOUSEMOVE => {
                // Windows' own button, as hitTest reports it, so Snap Layouts opens over it.
                const is_over_maximize = wParam == @as(win32.WPARAM, @intCast(win32.HTMAXBUTTON));
                if (is_over_maximize and !self.is_tracking_frame_leave) self.is_tracking_frame_leave = win32.trackFrameMouseLeave(hwnd);
                const needs_redraw = self.setHovered(if (is_over_maximize) .maximize else null);
                return .{ .result = if (is_over_maximize) 0 else null, .needs_redraw = needs_redraw };
            },
            win32.WM_NCMOUSELEAVE => {
                self.is_tracking_frame_leave = false;
                return .{ .needs_redraw = isButton(self.hovered, .maximize) and self.setHovered(null) };
            },
            win32.WM_NCLBUTTONDOWN, win32.WM_NCLBUTTONDBLCLK => {
                // Left to Windows, its press would draw its own button.
                if (wParam != @as(win32.WPARAM, @intCast(win32.HTMAXBUTTON))) return .{};
                _ = win32.SetCapture(hwnd);
                self.pressed = .maximize;
                return .{ .result = 0, .needs_redraw = true };
            },
            else => return .{},
        }
    }

    /// The client area's input, before the window's own handling.
    pub fn handleEvent(self: *TitleBar, panel: *const PanelWindow, event: WindowEvent) Reaction {
        switch (event) {
            .pointer_move => |point| return .{ .needs_redraw = self.setHovered(buttonAt(panel.width, point)) },
            // The cursor can leave the client area for the maximize button.
            .pointer_leave => return .{ .needs_redraw = !isButton(self.hovered, .maximize) and self.setHovered(null) },
            .left_press => |point| {
                if (point.y >= HEIGHT) return .{};
                const button = buttonAt(panel.width, point) orelse {
                    if (!self.double_click.isDoubleClick(point)) return .{ .is_handled = true, .starts_drag = true };
                    panel.toggleMaximized();
                    return .{ .is_handled = true };
                };
                panel.capturePointer();
                self.pressed = button;
                return .{ .is_handled = true, .needs_redraw = true };
            },
            .left_release => |point| {
                const button = self.pressed orelse return .{};
                self.pressed = null;
                panel.releasePointer();
                if (isButton(buttonAt(panel.width, point), button)) click(panel, button);
                return .{ .is_handled = true, .needs_redraw = true };
            },
            .capture_lost => {
                if (self.pressed == null) return .{};
                self.pressed = null;
                return .{ .needs_redraw = true };
            },
            .right_press, .right_release, .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested, .timer, .set_cursor, .move_ended, .caption_double_click => return .{},
        }
    }

    /// Over the top HEIGHT rows of `bitmap`, with `title` cut short to clear the buttons.
    pub fn draw(self: *const TitleBar, bitmap: *const OverlayBitmap, writer: *Writer, panel: *const PanelWindow, title: []const u8) void {
        writer.flush();
        const canvas = bitmap.canvas();
        const width: i32 = @intCast(canvas.width);
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = 0, .right = width, .bottom = HEIGHT - 1 }, palette.CHROME);
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = HEIGHT - 1, .right = width, .bottom = HEIGHT }, palette.DIVIDER);
        if (self.mark) |*mark| pixel_buffer.blendImage(canvas, palette.PADDING_X, @divTrunc(HEIGHT - MARK_SIZE, 2), mark, MARK_SIZE);
        const is_maximized = panel.isMaximized();
        for (std.enums.values(Button)) |button| self.drawButton(canvas, width, button, is_maximized);

        writer.select(self.font.handle orelse return);
        const text_left = palette.PADDING_X + MARK_SIZE + GAP;
        const text_top = @divTrunc(HEIGHT - writer.lineHeight(), 2);
        _ = writer.drawFitted(title, text_left, text_top, palette.TEXT, buttonBox(width, .minimize).left - GAP - text_left);
    }

    /// Lit as the configuration window's are: red under the cursor for close, lighter while held for the others.
    fn drawButton(self: *const TitleBar, canvas: pixel_buffer.Canvas, width: i32, button: Button, is_maximized: bool) void {
        const button_box = buttonBox(width, button);
        const is_hovered = isButton(self.hovered, button);
        if (is_hovered) {
            const is_held = isButton(self.pressed, button);
            const fill = if (button == .close) palette.DESTRUCTIVE else if (is_held) palette.SURFACE_ALT else palette.SURFACE;
            pixel_buffer.fillBox(canvas, button_box, fill);
        }
        const glyph: glyphs.Glyph = switch (button) {
            .minimize => .window_minimize,
            .maximize => if (is_maximized) .window_restore else .window_maximize,
            .close => .window_close,
        };
        const left = button_box.left + @divTrunc(palette.CAPTION_BUTTON_WIDTH - glyphs.SIZE, 2);
        const top = @divTrunc(HEIGHT - glyphs.SIZE, 2);
        glyphs.draw(canvas, glyph, left, top, if (is_hovered) palette.TEXT else palette.MUTED);
    }

    /// Whether the hover changed.
    fn setHovered(self: *TitleBar, button: ?Button) bool {
        if (buttonCode(self.hovered) == buttonCode(button)) return false;
        self.hovered = button;
        return true;
    }
};

/// Windows' frame, the bar's buttons, and the rest of the bar to drag the window by.
fn hitTest(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    const frame_hit = panel_window.hitTestFrame(hwnd, wParam, lParam);
    if (frame_hit != win32.HTCLIENT) return frame_hit;
    var point: win32.POINT = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
    _ = win32.ScreenToClient(hwnd, &point);
    if (point.y >= HEIGHT) return win32.HTCLIENT;
    var client: win32.RECT = undefined;
    if (!win32.toBool(win32.GetClientRect(hwnd, &client))) return win32.HTCAPTION;
    const button = buttonAt(client.right, .{ .x = point.x, .y = point.y }) orelse return win32.HTCAPTION;
    return if (button == .maximize) win32.HTMAXBUTTON else win32.HTCLIENT;
}

fn click(panel: *const PanelWindow, button: Button) void {
    switch (button) {
        .minimize => panel.minimize(),
        .maximize => panel.toggleMaximized(),
        .close => panel.requestClose(),
    }
}

/// `width` is the window's client area's.
fn buttonAt(width: i32, point: window_event.Point) ?Button {
    if (point.y < 0 or point.y >= HEIGHT) return null;
    for (std.enums.values(Button)) |button| {
        if (buttonBox(width, button).containsPoint(point.x, point.y)) return button;
    }
    return null;
}

/// Flush with the bar's top and the window's right edge, close last.
fn buttonBox(width: i32, button: Button) Box {
    const from_right: i32 = switch (button) {
        .minimize => 3,
        .maximize => 2,
        .close => 1,
    };
    const left = width - from_right * palette.CAPTION_BUTTON_WIDTH;
    return .{ .left = left, .top = 0, .right = left + palette.CAPTION_BUTTON_WIDTH, .bottom = HEIGHT };
}

fn isButton(found: ?Button, button: Button) bool {
    const present = found orelse return false;
    return present == button;
}

/// 0 for none, so a hash or comparison never reads a null's undefined payload.
fn buttonCode(button: ?Button) u8 {
    const found = button orelse return 0;
    return @as(u8, @backingInt(found)) + 1;
}

fn unpackMark() ?[MARK_SIZE * MARK_SIZE]u32 {
    var pixels: [PACKED_MARK_SIZE * PACKED_MARK_SIZE * 4]u8 = undefined;
    var input: std.Io.Reader = .fixed(PACKED_MARK);
    var decompress: std.compress.flate.Decompress = .init(&input, .zlib, &.{});
    var output: std.Io.Writer = .fixed(&pixels);
    const length = decompress.reader.streamRemaining(&output) catch |err| {
        slog.warn("Failed to unpack the app's mark, so the title bar goes without: {}", .{err});
        return null;
    };
    if (length != pixels.len) {
        slog.warn("Failed to unpack the app's mark, so the title bar goes without: {d} bytes of {d}", .{ length, pixels.len });
        return null;
    }
    var mark: [MARK_SIZE * MARK_SIZE]u32 = undefined;
    rgba.halvedArgb(&pixels, PACKED_MARK_SIZE, &mark);
    return mark;
}
