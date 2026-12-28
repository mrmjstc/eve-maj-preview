//! A normal panel window's title bar, drawn in its client area to match the configuration window's: the app's mark, the title and, unless the OS draws them, the window's buttons; main thread only.
const std = @import("std");
const panel_window = @import("../platform/panel_window.zig");
const text = @import("../platform/text.zig");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const window_event = @import("../platform/window_event.zig");
const geometry = @import("../util/geometry.zig");
const double_click_mod = @import("double_click.zig");
const glyphs = @import("glyphs.zig");
const panel_chrome = @import("panel_chrome.zig");
const app_mark = @import("../app_mark.zig");
const palette = @import("../palette.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const Rect = geometry.Rect;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const PanelWindow = panel_window.PanelWindow;
const Writer = panel_chrome.Writer;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("title_bar");

pub const HEIGHT = palette.TITLE_BAR_HEIGHT;
const MARK_SIZE = app_mark.SIZE;
/// Drawn from the full-size art where a unit is two pixels.
const HAS_FULL_MARK = panel_window.CONTENT_SCALE == app_mark.FULL_SIZE / app_mark.SIZE;
const Mark = if (HAS_FULL_MARK) app_mark.FullMark else app_mark.Mark;
/// Between the mark and the title, and between the title and the buttons.
const GAP = 8;
/// The configuration window's brand name's size.
const FONT_SIZE = 14;

pub const Button = enum { minimize, maximize, close };

/// What an event did to the title bar.
pub const Reaction = struct {
    /// The bar took the event, so the window doesn't handle it.
    is_handled: bool = false,
    needs_redraw: bool = false,
    /// A press on the bar's background, for the owner to drag the window by; except on Windows, which drags its caption itself.
    starts_drag: bool = false,
};

/// Where the mark and title go.
const Place = struct {
    left: i32,
    right: i32,
    /// They're centred in this much of the bar, from its top.
    line_height: i32,
};

pub const TitleBar = struct {
    font: text.CachedFont = panel_window.UNMADE_FONT,
    /// Straight 0xAARRGGBB; null if it couldn't be unpacked, and the bar then shows without it.
    mark: ?Mark,
    hovered: ?Button = null,
    /// Held down; the window has the mouse captured until it's let go.
    pressed: ?Button = null,
    /// Presses on the bar's background, where a double click maximizes.
    double_click: double_click_mod.DoubleClick = .{},

    pub fn init() TitleBar {
        const mark = (if (HAS_FULL_MARK) app_mark.unpackFull() else app_mark.unpack()) catch |err| blk: {
            slog.warn("Failed to unpack the app's mark, so the title bar goes without: {}", .{err});
            break :blk null;
        };
        return .{ .mark = mark };
    }

    pub fn deinit(self: *TitleBar, allocator: std.mem.Allocator) void {
        self.font.deinit(allocator);
    }

    pub fn ensureFont(self: *TitleBar, allocator: std.mem.Allocator) !void {
        try self.font.ensure(allocator, "title bar", palette.SEMIBOLD_FACE, FONT_SIZE, .regular);
    }

    /// For a bar whose window is replaced, as the old one's pointer events stop with it.
    pub fn forgetPointer(self: *TitleBar) void {
        self.hovered = null;
        self.pressed = null;
    }

    /// What a frame of the bar depends on besides its title and width.
    pub fn hash(self: *const TitleBar, hasher: *std.hash.Wyhash, panel: *const PanelWindow) void {
        const state = [_]u8{ buttonCode(self.hovered), buttonCode(self.pressed), @intFromBool(panel.isMaximized()) };
        hasher.update(&state);
    }

    /// The client area's input, before the window's own handling.
    pub fn handleEvent(self: *TitleBar, panel: *const PanelWindow, event: WindowEvent) Reaction {
        switch (event) {
            .pointer_move => |point| return .{ .needs_redraw = self.setHovered(buttonAt(panel.clientSize().width, point)) },
            // The cursor can leave the client area for the maximize button.
            .pointer_leave => return .{ .needs_redraw = !isButton(self.hovered, .maximize) and self.setHovered(null) },
            .left_press => |point| {
                if (point.y >= HEIGHT) return .{};
                const button = buttonAt(panel.clientSize().width, point) orelse {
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
                if (isButton(buttonAt(panel.clientSize().width, point), button)) click(panel, button);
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
        const canvas = bitmap.canvas();
        const width = canvas.size().width;
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = 0, .right = width, .bottom = HEIGHT - 1 }, palette.CHROME);
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = HEIGHT - 1, .right = width, .bottom = HEIGHT }, palette.DIVIDER);
        const place = placeOf(width, panel.systemButtons());
        if (self.mark) |*mark| pixel_buffer.blendImage(canvas, place.left, @divTrunc(place.line_height - MARK_SIZE, 2), mark, MARK_SIZE * panel_window.CONTENT_SCALE);
        if (!panel_window.HAS_SYSTEM_BUTTONS) {
            const is_maximized = panel.isMaximized();
            for (std.enums.values(Button)) |button| self.drawButton(canvas, width, button, is_maximized);
        }

        writer.select(self.font.font() orelse return);
        const text_left = place.left + MARK_SIZE + GAP;
        const text_top = @divTrunc(place.line_height - writer.lineHeight(), 2);
        _ = writer.drawFitted(title, text_left, text_top, palette.TEXT, place.right - text_left);
    }

    /// Whether the hover changed.
    pub fn setHovered(self: *TitleBar, button: ?Button) bool {
        if (buttonCode(self.hovered) == buttonCode(button)) return false;
        self.hovered = button;
        return true;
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
};

/// Always null where the OS has buttons of its own; `width` is the window's client area's.
pub fn buttonAt(width: i32, point: geometry.Point) ?Button {
    if (panel_window.HAS_SYSTEM_BUTTONS) return null;
    if (point.y < 0 or point.y >= HEIGHT) return null;
    for (std.enums.values(Button)) |button| {
        if (buttonBox(width, button).containsPoint(point)) return button;
    }
    return null;
}

pub fn isButton(found: ?Button, button: Button) bool {
    const present = found orelse return false;
    return present == button;
}

/// Clear of `system_buttons`, at the bar's left end and level with them, or else of the bar's own at its right.
fn placeOf(width: i32, system_buttons: ?Rect) Place {
    const buttons = system_buttons orelse return .{
        .left = palette.PADDING_X,
        .right = buttonBox(width, .minimize).left - GAP,
        .line_height = HEIGHT,
    };
    return .{
        // As far past them as they are from the window's edge, then as the configuration window's brand is.
        .left = buttons.right + buttons.left + palette.PADDING_X + GAP,
        .right = width - palette.PADDING_X,
        .line_height = buttons.top + buttons.bottom,
    };
}

fn click(panel: *const PanelWindow, button: Button) void {
    switch (button) {
        .minimize => panel.minimize(),
        .maximize => panel.toggleMaximized(),
        .close => panel.requestClose(),
    }
}

/// Flush with the bar's top and the window's right edge, close last.
fn buttonBox(width: i32, button: Button) Rect {
    const from_right: i32 = switch (button) {
        .minimize => 3,
        .maximize => 2,
        .close => 1,
    };
    const left = width - from_right * palette.CAPTION_BUTTON_WIDTH;
    return .fromSized(.{ .left = left, .top = 0, .width = palette.CAPTION_BUTTON_WIDTH, .height = HEIGHT });
}

/// 0 for none, so a hash or comparison never reads a null's undefined payload.
fn buttonCode(button: ?Button) u8 {
    const found = button orelse return 0;
    return @as(u8, @backingInt(found)) + 1;
}

const testing = std.testing;

test "the title sits between the mark and the bar's own buttons" {
    const place = placeOf(760, null);
    try testing.expectEqual(palette.PADDING_X, place.left);
    try testing.expectEqual(760 - 3 * palette.CAPTION_BUTTON_WIDTH - GAP, place.right);
    try testing.expectEqual(HEIGHT, place.line_height);
}

test "the title follows the system's buttons and lines up with them" {
    const place = placeOf(760, .{ .left = 9, .top = 9, .right = 69, .bottom = 23 });
    try testing.expectEqual(98, place.left);
    try testing.expectEqual(760 - palette.PADDING_X, place.right);
    try testing.expectEqual(32, place.line_height);
}
