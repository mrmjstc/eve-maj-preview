//! The full-screen overlay for dragging out, or adjusting, a screen region for the config dialog.
const std = @import("std");
const ui = @import("ui");
const win32 = @import("../../platform/win32.zig");
const input_state = @import("../../platform/input_state.zig");
const monitor_id = @import("../../platform/monitor_id.zig");
const clock = @import("../../platform/clock.zig");
const fonts = @import("../../platform/fonts.zig");
const region_window = @import("../../platform/region_window.zig");
const text_mod = @import("../../platform/text.zig");
const thumbnail_windows = @import("../../platform/thumbnail_windows.zig");
const vk = @import("../../platform/virtual_keys.zig");
const window_event = @import("../../platform/window_event.zig");
const monitors = @import("../../layout/monitors.zig");
const box = @import("../../util/box.zig");
const color = @import("../../util/color.zig");
const region_math = @import("region_math.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const style = @import("../knots/style.zig");
const palette = @import("../../palette.zig");
const color_convert = @import("../knots/color_convert.zig");
const log = @import("../../log.zig");

const Box = box.Box;
const Cursor = region_window.Cursor;
const OverlayBitmap = thumbnail_windows.OverlayBitmap;
const Pen = text_mod.Pen;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("region_select");

const REDRAW_THROTTLE_MS: u64 = 16;
const BORDER_THICKNESS: usize = 1;
/// Below this, a drag is treated as an accidental click.
const MIN_DRAG_PX: i32 = 10;

const DIM_COLOR: u32 = 0x60000000;
const CLEAR_COLOR: u32 = 0x00000000;
const DEFAULT_BORDER_COLOR: u32 = 0xFF3399FF;
/// Alpha 0 would make the interior click-through, so a click inside a cut-out region would hit the window below.
const HIT_TESTABLE_CLEAR_COLOR: u32 = 0x01000000;
/// Other regions show through the dim a little, outlined in dashes, so a new one can be drawn beside them.
const OTHER_REGION_FILL: u32 = 0x38000000;
const OTHER_REGION_BORDER: u32 = 0xC0FFFFFF;
const OTHER_REGION_DASH: usize = 6;
/// Regions past this aren't shown.
pub const MAX_OTHER_REGIONS = 32;
const HANDLE_HIT_PX: u32 = 6;
const HANDLE_SIZE: i32 = 8;
const HANDLE_COLOR: u32 = 0xFFFFFFFF;
const LABEL_PADDING_X: usize = 10;
const LABEL_PADDING_Y: usize = 4;
const LABEL_CURSOR_OFFSET: i32 = 16;
/// Enough for any monitor's width or height.
const MAX_FIELD_DIGITS = 5;
pub const BUTTON_LABEL_SIZE = 32;
pub const HINT_SIZE = 192;
/// A size field's short name before its number, e.g. "W".
pub const FIELD_PREFIX_SIZE = 16;

// Save/Cancel and the size fields draw like the dialog's primary_button, outline_button and text_input: sizes are dialog px scaled by monitor DPI.
const BUTTON_WIDTH: i32 = 80;
const BUTTON_HEIGHT: i32 = 28;
const BUTTON_GAP: i32 = 8;
const BUTTON_CHAR_WIDTH: i32 = 8;
const BUTTON_TEXT_PADDING: i32 = 12;
const BUTTON_MARGIN: i32 = 8;
/// The dialog theme's radius, which its buttons and boxes use.
const BUTTON_RADIUS: i32 = 6;
const TEXT_FONT_PX: i32 = 12;
/// Save's face, like the dialog's primary buttons; Geist SemiBold is its own face, since GDI won't embolden a variable font.
const STRONG_FACE = fonts.UI_SEMIBOLD_FACE;
const HINT_PADDING: i32 = 10;
const HINT_LINE_GAP: i32 = 4;
// Same per-line padding the thumbnail overlay gives its text runs.
const HINT_LINE_PADDING_X: i32 = 5;
const HINT_LINE_PADDING_Y: i32 = 2;
/// Matches the dialog's accented colour, which form.zig makes 15% toward white.
const BUTTON_LIGHTEN_PERCENT = 15;
const EMPTY_RECT: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };

const Handle = enum { none, move, left, right, top, bottom, top_left, top_right, bottom_left, bottom_right };
const Outline = enum { solid, dashed };
const Button = enum { save, cancel };

const ControlFace = struct {
    fill: u32,
    border: u32,
    text_color: u32,
    radius: usize,
    border_px: usize,
};
const Field = enum { width, height };

/// The size fields sit in a row above Save/Cancel, each the width of the button below it.
const Controls = struct {
    fields: std.EnumArray(Field, win32.RECT),
    buttons: std.EnumArray(Button, win32.RECT),
};

pub const Labels = struct {
    save: [BUTTON_LABEL_SIZE]u8 = fixedText(BUTTON_LABEL_SIZE, "Save"),
    cancel: [BUTTON_LABEL_SIZE]u8 = fixedText(BUTTON_LABEL_SIZE, "Cancel"),
    hint_new: [HINT_SIZE]u8 = fixedText(HINT_SIZE, "Drag to draw the region, then drag its edges to adjust"),
    hint_edit: [HINT_SIZE]u8 = fixedText(HINT_SIZE, "Drag the edges to resize, or the inside to move"),
    hint_confirm: [HINT_SIZE]u8 = fixedText(HINT_SIZE, "Enter or Save to confirm, Esc or right-click to cancel"),
    width_prefix: [FIELD_PREFIX_SIZE]u8 = fixedText(FIELD_PREFIX_SIZE, "W"),
    height_prefix: [FIELD_PREFIX_SIZE]u8 = fixedText(FIELD_PREFIX_SIZE, "H"),
};

pub const Status = enum { success, cancelled, too_small };

/// What a selection shows and starts from.
pub const StartOptions = struct {
    /// The region's outline and Save's colour.
    accent_color: u32,
    /// The size label's text.
    label_color: u32,
    /// The region to adjust; null drags out a new one.
    edit_region: ?win32.RECT,
    /// Copied; shown dashed, and snapped to.
    other_regions: []const win32.RECT,
    labels: Labels,
};

/// One selection's state, replaced whole by `start` so nothing carries over from the last one.
const Session = struct {
    on_finished: ?*const fn () void = null,
    on_result: ?*const fn (Status, win32.RECT) void = null,
    border_color: u32 = DEFAULT_BORDER_COLOR,
    label_color: u32 = 0xFFFFFFFF,
    labels: Labels = .{},
    other_regions: [MAX_OTHER_REGIONS]win32.RECT = undefined,
    other_region_count: usize = 0,
    virtual_screen: win32.RECT = EMPTY_RECT,
    /// The one monitor a selection is confined to, so it can't spill into the gap between monitors of different sizes.
    bounds: win32.RECT = EMPTY_RECT,
    /// The monitor the hint is centred on, the cursor's as the selection started.
    hint_bounds: win32.RECT = EMPTY_RECT,
    ui_scale: f32 = 1.0,
    last_redraw: clock.Ticks = .{},

    is_dragging: bool = false,
    anchor: win32.POINT = .{ .x = 0, .y = 0 },
    current: win32.POINT = .{ .x = 0, .y = 0 },

    is_edit_mode: bool = false,
    edit_rect: win32.RECT = EMPTY_RECT,
    edit_handle: Handle = .none,
    edit_grab: win32.POINT = .{ .x = 0, .y = 0 },
    edit_grab_rect: win32.RECT = EMPTY_RECT,
    hovered_button: ?Button = null,
    pressed_button: ?Button = null,

    field_focus: ?Field = null,
    field_digits: [MAX_FIELD_DIGITS]u8 = undefined,
    field_digit_count: usize = 0,
    /// The focused field still shows the region's size, which the first digit typed replaces.
    is_field_untouched: bool = false,
};

/// The overlay and what it keeps between selections; its window finds it, so it must stay put once started.
pub const Overlay = struct {
    /// For the fonts' names.
    allocator: std.mem.Allocator,
    session: Session = .{},
    window: region_window.RegionWindow = .{},
    bitmap: ?OverlayBitmap = null,
    /// Every text on the overlay but Save's, remade when the scale changes; freed by deinit.
    text_font: text_mod.CachedFont = .{},
    /// Save's text, alongside text_font; freed by deinit.
    strong_font: text_mod.CachedFont = .{},

    pub fn init(allocator: std.mem.Allocator) Overlay {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Overlay) void {
        self.window.deinit();
        if (self.bitmap) |bitmap| bitmap.deinit();
        self.bitmap = null;
        self.text_font.deinit(self.allocator);
        self.strong_font.deinit(self.allocator);
    }

    /// Starts or restarts the overlay; `on_finished` then `on_result` run as it closes, neither if this fails.
    pub fn start(self: *Overlay, options: StartOptions, on_finished: *const fn () void, on_result: *const fn (Status, win32.RECT) void) !void {
        const virtual_screen = monitors.desktopRect();
        const other_region_count = @min(options.other_regions.len, MAX_OTHER_REGIONS);
        self.session = .{
            .on_finished = on_finished,
            .on_result = on_result,
            .border_color = color.withAlpha(options.accent_color, 0xFF),
            .label_color = options.label_color,
            .labels = options.labels,
            .other_region_count = other_region_count,
            .virtual_screen = virtual_screen,
            .bounds = virtual_screen,
            // Sizes the text for the monitor the cursor is on until a region picks one.
            .ui_scale = if (cursorPosition()) |point| dpiScaleAt(point) else 1.0,
        };
        @memcpy(self.session.other_regions[0..other_region_count], options.other_regions[0..other_region_count]);
        self.session.hint_bounds = if (cursorPosition()) |point| self.monitorBoundsAt(point) else virtual_screen;

        // A region that's mostly off the current screens clamps to nothing usable, so fall back to a fresh drag.
        if (options.edit_region) |region| {
            self.session.bounds = self.monitorBoundsAt(win32.rectCenter(win32.clampRect(region, self.session.virtual_screen)));
            const clamped = win32.clampRect(region, self.session.bounds);
            if (isBigEnough(clamped)) self.enterEditMode(clamped);
        }

        try self.window.open(virtual_screen, .{ .context = self, .handle = handleWindowEvent });
        self.ensureBitmap(win32.rectWidth(virtual_screen), win32.rectHeight(virtual_screen));
        self.session.last_redraw = clock.Ticks.now();
        self.redraw();
        self.window.reveal();
    }

    /// Two lines centred on the monitor the selection started on, over everything else.
    fn drawHint(self: *const Overlay, bitmap: *const OverlayBitmap, pen: *Pen) void {
        const font = self.text_font.handle orelse return;
        const lines = [2][]const u8{
            labelText(if (self.session.is_edit_mode) &self.session.labels.hint_edit else &self.session.labels.hint_new),
            labelText(&self.session.labels.hint_confirm),
        };
        var sizes: [2]text_mod.Size = undefined;
        var content_width: i32 = 0;
        for (lines, &sizes) |line, *size| {
            const measured = pen.measure(font, line);
            size.* = .{ .width = measured.width + HINT_LINE_PADDING_X * 2, .height = measured.height + HINT_LINE_PADDING_Y * 2 };
            content_width = @max(content_width, size.width);
        }
        const width = content_width + HINT_PADDING * 2;
        const height = sizes[0].height + sizes[1].height + HINT_LINE_GAP + HINT_PADDING * 2;
        const bounds = self.toLocal(self.session.hint_bounds);
        const left = bounds.left + @divTrunc(win32.rectWidth(bounds) - width, 2);
        const top = bounds.top + @divTrunc(win32.rectHeight(bounds) - height, 2);
        pixel_buffer.fillRect(bitmap.canvas(), @intCast(@max(0, left)), @intCast(@max(0, top)), @intCast(width), @intCast(height), palette.HINT_BACKGROUND);
        var line_top = top + HINT_PADDING;
        for (lines, sizes) |line, size| {
            pen.draw(font, line, left + HINT_PADDING + HINT_LINE_PADDING_X, line_top + HINT_LINE_PADDING_Y, self.session.label_color);
            pen.flush();
            pixel_buffer.fixTextAlphaRect(bitmap.canvas(), left + HINT_PADDING, line_top, @intCast(size.width), @intCast(size.height));
            line_top += size.height + HINT_LINE_GAP;
        }
    }

    fn ensureBitmap(self: *Overlay, width: i32, height: i32) void {
        _ = OverlayBitmap.ensureSize(&self.bitmap, width, height) catch |err| {
            slog.err("Failed to allocate region-select overlay bitmap: {}", .{err});
            return;
        };
    }

    fn normalizedSelection(self: *const Overlay) win32.RECT {
        return win32.clampRect(.{
            .left = @min(self.session.anchor.x, self.session.current.x),
            .top = @min(self.session.anchor.y, self.session.current.y),
            .right = @max(self.session.anchor.x, self.session.current.x),
            .bottom = @max(self.session.anchor.y, self.session.current.y),
        }, self.session.bounds);
    }

    /// Cuts `rect` out of the dim layer, fills it with `fill` and outlines it, clipped to the overlay since fillRect skips a rect that runs past the buffer.
    fn drawRegion(self: *const Overlay, bitmap: *const OverlayBitmap, rect: win32.RECT, fill: u32, border: u32, outline: Outline) void {
        const visible = win32.clampRect(rect, self.session.virtual_screen);
        const signed_width = win32.rectWidth(visible);
        const signed_height = win32.rectHeight(visible);
        if (signed_width <= 0 or signed_height <= 0) return;
        const local_x = visible.left - self.session.virtual_screen.left;
        const local_y = visible.top - self.session.virtual_screen.top;
        const width: usize = @intCast(signed_width);
        const height: usize = @intCast(signed_height);
        pixel_buffer.fillRect(bitmap.canvas(), @intCast(local_x), @intCast(local_y), width, height, fill);
        switch (outline) {
            .solid => pixel_buffer.drawRectOutline(bitmap.canvas(), local_x, local_y, width, height, BORDER_THICKNESS, border),
            .dashed => pixel_buffer.drawDashedRectOutline(bitmap.canvas(), local_x, local_y, width, height, BORDER_THICKNESS, OTHER_REGION_DASH, border),
        }
    }

    fn monitorBoundsAt(self: *const Overlay, point: win32.POINT) win32.RECT {
        const monitor = monitor_id.MonitorId.nearestTo(point) orelse return self.session.virtual_screen;
        return monitor.rect() orelse self.session.virtual_screen;
    }

    /// Switches to adjusting `rect` (edges, handles, Save/Cancel); used for Edit Region and once a fresh drag is released.
    fn enterEditMode(self: *Overlay, rect: win32.RECT) void {
        self.session.edit_rect = rect;
        self.session.is_edit_mode = true;
        self.session.edit_handle = .none;
        self.session.hovered_button = null;
        self.session.pressed_button = null;
        self.session.ui_scale = dpiScaleAt(win32.rectCenter(rect));
    }

    fn drawSizeLabel(self: *const Overlay, bitmap: *const OverlayBitmap, pen: *Pen, selection: win32.RECT) void {
        const font = self.text_font.handle orelse return;

        var text_buffer: [32]u8 = undefined;
        const text = std.mem.print(&text_buffer, "{d} x {d}", .{ win32.rectWidth(selection), win32.rectHeight(selection) }) catch unreachable;

        const text_size = pen.measure(font, text);
        const label_width: i32 = text_size.width + @as(i32, LABEL_PADDING_X * 2);
        const label_height: i32 = text_size.height + @as(i32, LABEL_PADDING_Y * 2);

        const bounds = self.monitorBoundsAt(self.session.current);
        const bounds_center = win32.rectCenter(bounds);
        const is_in_right_half = self.session.current.x >= bounds_center.x;
        const is_in_bottom_half = self.session.current.y >= bounds_center.y;
        var x = if (is_in_right_half) self.session.current.x - LABEL_CURSOR_OFFSET - label_width else self.session.current.x + LABEL_CURSOR_OFFSET;
        var y = if (is_in_bottom_half) self.session.current.y - LABEL_CURSOR_OFFSET - label_height else self.session.current.y + LABEL_CURSOR_OFFSET;
        x = @max(bounds.left, @min(x, bounds.right - label_width));
        y = @max(bounds.top, @min(y, bounds.bottom - label_height));

        const local_x: usize = @intCast(x - self.session.virtual_screen.left);
        const local_y: usize = @intCast(y - self.session.virtual_screen.top);
        pixel_buffer.fillRect(bitmap.canvas(), local_x, local_y, @intCast(label_width), @intCast(label_height), palette.HINT_BACKGROUND);
        const text_x: i32 = @intCast(local_x + LABEL_PADDING_X);
        const text_y: i32 = @intCast(local_y + LABEL_PADDING_Y);
        pen.draw(font, text, text_x, text_y, self.session.label_color);
        pen.flush();
        pixel_buffer.fixTextAlphaRect(bitmap.canvas(), text_x, text_y, @intCast(text_size.width), @intCast(text_size.height));
    }

    fn hitTestEditRect(self: *const Overlay, point: win32.POINT) Handle {
        const rect = self.session.edit_rect;
        const slop: i32 = @intCast(HANDLE_HIT_PX);
        if (point.x < rect.left - slop or point.x > rect.right + slop or point.y < rect.top - slop or point.y > rect.bottom + slop) return .none;

        const distance_left = @abs(point.x - rect.left);
        const distance_right = @abs(point.x - rect.right);
        const distance_top = @abs(point.y - rect.top);
        const distance_bottom = @abs(point.y - rect.bottom);
        const is_near_left = distance_left <= HANDLE_HIT_PX and distance_left <= distance_right;
        const is_near_right = distance_right <= HANDLE_HIT_PX and distance_right < distance_left;
        const is_near_top = distance_top <= HANDLE_HIT_PX and distance_top <= distance_bottom;
        const is_near_bottom = distance_bottom <= HANDLE_HIT_PX and distance_bottom < distance_top;

        if (is_near_top and is_near_left) return .top_left;
        if (is_near_top and is_near_right) return .top_right;
        if (is_near_bottom and is_near_left) return .bottom_left;
        if (is_near_bottom and is_near_right) return .bottom_right;
        if (is_near_left) return .left;
        if (is_near_right) return .right;
        if (is_near_top) return .top;
        if (is_near_bottom) return .bottom;
        return .move;
    }

    /// Points are read from the cursor on the screen, as the overlay spans every monitor; false for an event left to the OS.
    fn handleEvent(self: *Overlay, event: WindowEvent) bool {
        switch (event) {
            .set_cursor => {
                if (self.session.is_edit_mode) {
                    const point = cursorPosition() orelse return true;
                    const cursor: Cursor = if (self.session.edit_handle != .none)
                        cursorForHandle(self.session.edit_handle)
                    else if (self.fieldAt(point) != null)
                        .text
                    else if (self.buttonAt(point) != null or self.session.pressed_button != null)
                        .hand
                    else
                        cursorForHandle(self.hitTestEditRect(point));
                    return self.window.setCursor(cursor);
                }
                // A crosshair, so the whole screen reads as somewhere to drag.
                return self.window.setCursor(.crosshair);
            },
            .left_press => {
                const point = cursorPosition() orelse return true;
                if (self.session.is_edit_mode) {
                    if (self.fieldAt(point)) |field| {
                        if (self.session.field_focus != field) self.focusField(field);
                        self.redraw();
                        return true;
                    }
                    // Save commits a typed value in self.finish(), after the release has been matched to the button it pressed.
                    if (self.buttonAt(point)) |button| {
                        self.session.pressed_button = button;
                        self.window.capturePointer();
                        self.redraw();
                        return true;
                    }
                    self.commitField();
                    const handle = self.hitTestEditRect(point);
                    if (handle == .none) {
                        self.redraw();
                        return true;
                    }
                    self.session.edit_handle = handle;
                    self.session.edit_grab = point;
                    self.session.edit_grab_rect = self.session.edit_rect;
                    self.session.current = point;
                    self.window.capturePointer();
                    self.redraw();
                    return true;
                }
                self.session.bounds = self.monitorBoundsAt(point);
                self.session.ui_scale = dpiScaleAt(point);
                self.session.anchor = self.snapPoint(point);
                self.session.current = self.session.anchor;
                self.session.is_dragging = true;
                self.window.capturePointer();
                self.redraw();
                return true;
            },
            .pointer_move => {
                const point = cursorPosition() orelse return true;
                if (self.session.is_edit_mode and self.session.edit_handle == .none) {
                    const hovered = self.buttonAt(point);
                    if (hovered != self.session.hovered_button) {
                        self.session.hovered_button = hovered;
                        self.redraw();
                    }
                    return true;
                }
                if (!self.session.is_dragging and self.session.edit_handle == .none) return true;
                self.session.current = point;
                if (self.session.is_edit_mode) self.applyEditDrag(point) else self.session.current = self.snapPoint(point);
                self.maybeRedrawThrottled();
                return true;
            },
            .left_release => {
                if (self.session.is_edit_mode) {
                    if (self.session.pressed_button) |pressed| {
                        self.session.pressed_button = null;
                        self.window.releasePointer();
                        const is_released_on_it = if (cursorPosition()) |point| self.buttonAt(point) == pressed else false;
                        if (is_released_on_it) self.finish(pressed == .cancel) else self.redraw();
                        return true;
                    }
                    if (self.session.edit_handle == .none) return true;
                    self.session.edit_handle = .none;
                    self.window.releasePointer();
                    self.redraw();
                    return true;
                }
                if (!self.session.is_dragging) return true;
                // Cleared first so the capture_lost from releasing the capture doesn't read as a cancel.
                self.session.is_dragging = false;
                self.window.releasePointer();
                const selection = self.normalizedSelection();
                if (!isBigEnough(selection)) {
                    self.finish(false);
                    return true;
                }
                self.enterEditMode(selection);
                self.redraw();
                return true;
            },
            .right_press => {
                if (self.session.is_dragging or self.session.edit_handle != .none) self.window.releasePointer();
                self.finish(true);
                return true;
            },
            .key_press => |key| {
                if (self.session.is_edit_mode and self.handleFieldKey(key)) return true;
                if (key == vk.VK_TAB and self.session.is_edit_mode and self.session.edit_handle == .none) {
                    self.focusField(.width);
                    self.redraw();
                    return true;
                }
                if (key == vk.VK_ESCAPE) {
                    if (self.session.is_dragging or self.session.edit_handle != .none) self.window.releasePointer();
                    self.finish(true);
                } else if (key == vk.VK_RETURN and self.session.is_edit_mode) {
                    if (self.session.edit_handle != .none) self.window.releasePointer();
                    self.finish(false);
                }
                return true;
            },
            .capture_lost => {
                // Capture stolen by something else mid-drag (e.g. alt-tab): treat as a cancel so the overlay never gets stuck.
                if (self.session.is_edit_mode) {
                    // The edited rect stays put; only the active drag or button press ends.
                    self.session.edit_handle = .none;
                    self.session.pressed_button = null;
                } else if (self.session.is_dragging) {
                    self.finish(true);
                }
                return true;
            },
            .pointer_leave, .right_release, .wheel, .text_input, .focus_lost, .resized, .paint, .close_requested, .timer, .move_ended, .caption_double_click => return false,
        }
    }

    fn applyEditDrag(self: *Overlay, point: win32.POINT) void {
        const delta_x = point.x - self.session.edit_grab.x;
        const delta_y = point.y - self.session.edit_grab.y;
        const bounds = self.session.bounds;
        var rect = self.session.edit_grab_rect;

        if (self.session.edit_handle == .move) {
            const width = win32.rectWidth(rect);
            const height = win32.rectHeight(rect);
            var left = rect.left + delta_x;
            var top = rect.top + delta_y;
            left += region_math.snapSpanOffset(left, left + width, .x, self.otherRegions(), bounds, region_math.SNAP_DISTANCE_PX);
            top += region_math.snapSpanOffset(top, top + height, .y, self.otherRegions(), bounds, region_math.SNAP_DISTANCE_PX);
            rect.left = std.math.clamp(left, bounds.left, bounds.right - width);
            rect.top = std.math.clamp(top, bounds.top, bounds.bottom - height);
            rect.right = rect.left + width;
            rect.bottom = rect.top + height;
        } else {
            const moves_left = self.session.edit_handle == .left or self.session.edit_handle == .top_left or self.session.edit_handle == .bottom_left;
            const moves_right = self.session.edit_handle == .right or self.session.edit_handle == .top_right or self.session.edit_handle == .bottom_right;
            const moves_top = self.session.edit_handle == .top or self.session.edit_handle == .top_left or self.session.edit_handle == .top_right;
            const moves_bottom = self.session.edit_handle == .bottom or self.session.edit_handle == .bottom_left or self.session.edit_handle == .bottom_right;
            if (moves_left) rect.left = std.math.clamp(self.snapEdge(rect.left + delta_x, .x), bounds.left, rect.right - MIN_DRAG_PX);
            if (moves_right) rect.right = std.math.clamp(self.snapEdge(rect.right + delta_x, .x), rect.left + MIN_DRAG_PX, bounds.right);
            if (moves_top) rect.top = std.math.clamp(self.snapEdge(rect.top + delta_y, .y), bounds.top, rect.bottom - MIN_DRAG_PX);
            if (moves_bottom) rect.bottom = std.math.clamp(self.snapEdge(rect.bottom + delta_y, .y), rect.top + MIN_DRAG_PX, bounds.bottom);
        }
        self.session.edit_rect = rect;
    }

    fn otherRegions(self: *const Overlay) []const win32.RECT {
        return self.session.other_regions[0..self.session.other_region_count];
    }

    fn snapEdge(self: *const Overlay, value: i32, axis: region_math.Axis) i32 {
        return region_math.snapEdge(value, axis, self.otherRegions(), self.session.bounds, region_math.SNAP_DISTANCE_PX);
    }

    fn snapPoint(self: *const Overlay, point: win32.POINT) win32.POINT {
        return .{ .x = self.snapEdge(point.x, .x), .y = self.snapEdge(point.y, .y) };
    }

    fn drawHandle(self: *const Overlay, bitmap: *const OverlayBitmap, center_x: i32, center_y: i32) void {
        const x = std.math.clamp(center_x - @divTrunc(HANDLE_SIZE, 2), self.session.bounds.left, self.session.bounds.right - HANDLE_SIZE);
        const y = std.math.clamp(center_y - @divTrunc(HANDLE_SIZE, 2), self.session.bounds.top, self.session.bounds.bottom - HANDLE_SIZE);
        const size: usize = @intCast(HANDLE_SIZE);
        pixel_buffer.fillRect(bitmap.canvas(), @intCast(x - self.session.virtual_screen.left), @intCast(y - self.session.virtual_screen.top), size, size, HANDLE_COLOR);
    }

    fn drawEditHandles(self: *const Overlay, bitmap: *const OverlayBitmap, rect: win32.RECT) void {
        const center = win32.rectCenter(rect);
        const column_x = [3]i32{ rect.left, center.x, rect.right };
        const row_y = [3]i32{ rect.top, center.y, rect.bottom };
        const is_wide_enough = win32.rectWidth(rect) >= HANDLE_SIZE * 4;
        const is_tall_enough = win32.rectHeight(rect) >= HANDLE_SIZE * 4;

        for (row_y, 0..) |y, row| {
            for (column_x, 0..) |x, column| {
                if (row == 1 and column == 1) continue;
                if (column == 1 and !is_wide_enough) continue;
                if (row == 1 and !is_tall_enough) continue;
                self.drawHandle(bitmap, x, y);
            }
        }
    }

    fn scaled(self: *const Overlay, css_px: i32) i32 {
        return win32.scalePixels(css_px, self.session.ui_scale);
    }

    /// Estimated wide enough for the longer translated label, CJK glyphs counting double, since hit testing lays out without a DC to measure with.
    fn buttonWidthCss(self: *Overlay) i32 {
        var widest: i32 = 0;
        for ([_][]const u8{ labelText(&self.session.labels.save), labelText(&self.session.labels.cancel) }) |label| {
            var units: i32 = 0;
            for (label) |byte| {
                if ((byte & 0xC0) == 0x80) continue;
                units += if (byte >= 0xE0) 2 else 1;
            }
            widest = @max(widest, units);
        }
        return @max(BUTTON_WIDTH, widest * BUTTON_CHAR_WIDTH + 2 * BUTTON_TEXT_PADDING);
    }

    /// Width/Height over Save/Cancel, right-aligned under the region; flips above it, or inside its bottom edge, when there's no room below.
    fn controlRects(self: *Overlay, region: win32.RECT) Controls {
        const width = self.scaled(self.buttonWidthCss());
        const height = self.scaled(BUTTON_HEIGHT);
        const gap = self.scaled(BUTTON_GAP);
        const margin = self.scaled(BUTTON_MARGIN);
        const group_width = width * 2 + gap;
        const group_height = height * 2 + gap;

        const x = @max(self.session.bounds.left + margin, @min(region.right - margin - group_width, self.session.bounds.right - margin - group_width));
        var y = region.bottom + margin;
        if (y + group_height > self.session.bounds.bottom) y = region.top - margin - group_height;
        if (y < self.session.bounds.top) y = @max(self.session.bounds.top, region.bottom - margin - group_height);
        const button_y = y + height + gap;

        return .{
            .fields = .init(.{
                .width = .{ .left = x, .top = y, .right = x + width, .bottom = y + height },
                .height = .{ .left = x + width + gap, .top = y, .right = x + group_width, .bottom = y + height },
            }),
            .buttons = .init(.{
                .save = .{ .left = x, .top = button_y, .right = x + width, .bottom = button_y + height },
                .cancel = .{ .left = x + width + gap, .top = button_y, .right = x + group_width, .bottom = button_y + height },
            }),
        };
    }

    fn buttonAt(self: *Overlay, point: win32.POINT) ?Button {
        if (!self.session.is_edit_mode or self.session.edit_handle != .none) return null;
        const rects = self.controlRects(self.session.edit_rect).buttons;
        for (std.enums.values(Button)) |button| {
            if (win32.rectContains(rects.get(button), point)) return button;
        }
        return null;
    }

    fn fieldAt(self: *Overlay, point: win32.POINT) ?Field {
        if (!self.session.is_edit_mode or self.session.edit_handle != .none) return null;
        const rects = self.controlRects(self.session.edit_rect).fields;
        for (std.enums.values(Field)) |field| {
            if (win32.rectContains(rects.get(field), point)) return field;
        }
        return null;
    }

    fn focusField(self: *Overlay, field: Field) void {
        self.commitField();
        self.session.field_focus = field;
        self.session.is_field_untouched = true;
        self.session.field_digit_count = 0;
    }

    /// Applies what was typed into the focused field, if anything, and unfocuses it.
    fn commitField(self: *Overlay) void {
        const field = self.session.field_focus orelse return;
        self.session.field_focus = null;
        if (self.session.is_field_untouched or self.session.field_digit_count == 0) return;
        // Only ever digits, too few to overflow.
        const length = std.fmt.parseInt(i32, self.session.field_digits[0..self.session.field_digit_count], 10) catch unreachable;
        const axis: region_math.Axis = switch (field) {
            .width => .x,
            .height => .y,
        };
        self.session.edit_rect = region_math.withLength(self.session.edit_rect, axis, length, self.session.bounds, MIN_DRAG_PX);
    }

    /// Whether `key` went to the focused field.
    fn handleFieldKey(self: *Overlay, key: u32) bool {
        const field = self.session.field_focus orelse return false;
        switch (key) {
            '0'...'9', vk.VK_NUMPAD0...vk.VK_NUMPAD0 + 9 => {
                if (self.session.is_field_untouched) self.session.field_digit_count = 0;
                self.session.is_field_untouched = false;
                const digit: u8 = @intCast(if (key >= vk.VK_NUMPAD0) key - vk.VK_NUMPAD0 else key - '0');
                if (self.session.field_digit_count < MAX_FIELD_DIGITS) {
                    self.session.field_digits[self.session.field_digit_count] = '0' + digit;
                    self.session.field_digit_count += 1;
                }
            },
            vk.VK_BACK => {
                self.session.field_digit_count = if (self.session.is_field_untouched) 0 else self.session.field_digit_count -| 1;
                self.session.is_field_untouched = false;
            },
            vk.VK_TAB => self.focusField(switch (field) {
                .width => .height,
                .height => .width,
            }),
            vk.VK_RETURN => self.commitField(),
            // Drops the typed value rather than closing the overlay.
            vk.VK_ESCAPE => self.session.field_focus = null,
            else => return false,
        }
        self.redraw();
        return true;
    }

    /// Logs its own failures, after which the overlay shows no text.
    fn ensureTextFonts(self: *Overlay) void {
        const height_px = self.scaled(TEXT_FONT_PX);
        self.text_font.ensure(self.allocator, "region overlay", fonts.UI_FACE, height_px, .regular) catch return;
        self.strong_font.ensure(self.allocator, "region overlay", STRONG_FACE, height_px, .regular) catch return;
    }

    fn drawButton(self: *const Overlay, bitmap: *const OverlayBitmap, pen: *Pen, rect: win32.RECT, label: []const u8, button: Button) void {
        const font = switch (button) {
            .save => self.strong_font.handle orelse self.text_font.handle,
            .cancel => self.text_font.handle,
        } orelse return;
        const is_hovered = self.session.hovered_button == button or self.session.pressed_button == button;
        const accent = self.session.border_color;
        // Transparent in the dialog, over its footer.
        const fill = paletteArgb(if (is_hovered) style.SURFACE else style.CHROME);

        const face = switch (button) {
            .save => blk: {
                const ink = if (is_hovered) color.lighten(accent, BUTTON_LIGHTEN_PERCENT) else accent;
                break :blk self.controlFace(fill, ink, ink);
            },
            .cancel => self.controlFace(fill, if (is_hovered) accent else paletteArgb(style.BORDER_STRONG), paletteArgb(style.TEXT)),
        };
        drawControlFace(bitmap, pen, self.toLocal(rect), label, font, face);
    }

    /// The buttons' and size fields' shared shape at the current scale.
    fn controlFace(self: *const Overlay, fill: u32, border: u32, text_color: u32) ControlFace {
        return .{
            .fill = fill,
            .border = border,
            .text_color = text_color,
            .radius = @intCast(self.scaled(BUTTON_RADIUS)),
            .border_px = @intCast(@max(1, self.scaled(1))),
        };
    }

    fn drawButtons(self: *Overlay, bitmap: *const OverlayBitmap, pen: *Pen) void {
        if (self.session.edit_handle != .none) return;
        const rects = self.controlRects(self.session.edit_rect).buttons;
        self.drawButton(bitmap, pen, rects.get(.save), labelText(&self.session.labels.save), .save);
        self.drawButton(bitmap, pen, rects.get(.cancel), labelText(&self.session.labels.cancel), .cancel);
    }

    fn drawField(self: *Overlay, bitmap: *const OverlayBitmap, pen: *Pen, rect: win32.RECT, field: Field, length: i32) void {
        const font = self.text_font.handle orelse return;
        const is_focused = self.session.field_focus == field;
        const prefix = labelText(switch (field) {
            .width => &self.session.labels.width_prefix,
            .height => &self.session.labels.height_prefix,
        });
        const caret = if (is_focused) "_" else "";

        // Fits the longest prefix, a space, any i32 and the caret.
        var text_buffer: [FIELD_PREFIX_SIZE + 13]u8 = undefined;
        const text = if (is_focused and !self.session.is_field_untouched)
            std.mem.print(&text_buffer, "{s} {s}{s}", .{ prefix, self.session.field_digits[0..self.session.field_digit_count], caret }) catch unreachable
        else
            std.mem.print(&text_buffer, "{s} {d}{s}", .{ prefix, length, caret }) catch unreachable;

        const face = self.controlFace(paletteArgb(style.SURFACE), if (is_focused) self.session.border_color else paletteArgb(style.BORDER_STRONG), paletteArgb(style.TEXT));
        drawControlFace(bitmap, pen, self.toLocal(rect), text, font, face);
    }

    /// Shown while drawing too, so they follow the region as it's dragged out.
    fn drawFields(self: *Overlay, bitmap: *const OverlayBitmap, pen: *Pen, region: win32.RECT) void {
        const rects = self.controlRects(region).fields;
        self.drawField(bitmap, pen, rects.get(.width), .width, win32.rectWidth(region));
        self.drawField(bitmap, pen, rects.get(.height), .height, win32.rectHeight(region));
    }

    fn toLocal(self: *const Overlay, rect: win32.RECT) win32.RECT {
        return .{
            .left = rect.left - self.session.virtual_screen.left,
            .top = rect.top - self.session.virtual_screen.top,
            .right = rect.right - self.session.virtual_screen.left,
            .bottom = rect.bottom - self.session.virtual_screen.top,
        };
    }

    fn redraw(self: *Overlay) void {
        const bitmap = if (self.bitmap) |*overlay| overlay else return;
        self.ensureTextFonts();
        var pen = thumbnail_windows.penFor(bitmap);
        defer pen.deinit();

        pixel_buffer.fillRect(bitmap.canvas(), 0, 0, bitmap.width, bitmap.height, DIM_COLOR);
        for (self.session.other_regions[0..self.session.other_region_count]) |other| self.drawRegion(bitmap, other, OTHER_REGION_FILL, OTHER_REGION_BORDER, .dashed);

        if (self.session.is_edit_mode) {
            self.drawRegion(bitmap, self.session.edit_rect, HIT_TESTABLE_CLEAR_COLOR, self.session.border_color, .solid);
            self.drawEditHandles(bitmap, self.session.edit_rect);
            self.drawFields(bitmap, &pen, self.session.edit_rect);
            self.drawButtons(bitmap, &pen);
            if (self.session.edit_handle != .none) self.drawSizeLabel(bitmap, &pen, self.session.edit_rect);
        } else if (self.session.is_dragging) {
            const selection = self.normalizedSelection();
            self.drawRegion(bitmap, selection, CLEAR_COLOR, self.session.border_color, .solid);
            if (win32.rectWidth(selection) > 0 and win32.rectHeight(selection) > 0) {
                self.drawSizeLabel(bitmap, &pen, selection);
                self.drawFields(bitmap, &pen, selection);
            }
        }
        self.drawHint(bitmap, &pen);

        self.window.present(bitmap);
    }

    fn maybeRedrawThrottled(self: *Overlay) void {
        const now = clock.Ticks.now();
        if (now.elapsedSince(self.session.last_redraw) < REDRAW_THROTTLE_MS) return;
        self.session.last_redraw = now;
        self.redraw();
    }

    fn finish(self: *Overlay, is_cancelled: bool) void {
        if (is_cancelled) self.session.field_focus = null else self.commitField();
        self.window.hide();
        self.session.is_dragging = false;

        if (self.bitmap) |bitmap| bitmap.deinit();
        self.bitmap = null;

        if (self.session.on_finished) |callback| callback();

        if (is_cancelled) {
            self.report(.cancelled, EMPTY_RECT);
            return;
        }

        const rect = if (self.session.is_edit_mode) self.session.edit_rect else self.normalizedSelection();
        if (!isBigEnough(rect)) {
            self.report(.too_small, EMPTY_RECT);
            return;
        }
        self.report(.success, rect);
    }

    fn report(self: *const Overlay, status: Status, rect: win32.RECT) void {
        if (self.session.on_result) |on_result| on_result(status, rect);
    }
};

/// Zero-padded fixed-size copy of `text` (UTF-8), truncated at a character boundary so a NUL always fits.
pub fn fixedText(comptime size: usize, text: []const u8) [size]u8 {
    var out: [size]u8 = @splat(0);
    var length = @min(text.len, size - 1);
    while (length > 0 and length < text.len and (text[length] & 0xC0) == 0x80) length -= 1;
    @memcpy(out[0..length], text[0..length]);
    return out;
}

/// The text in a fixed-size, NUL-padded label buffer.
fn labelText(buffer: []const u8) []const u8 {
    return std.mem.sliceTo(buffer, 0);
}

fn isBigEnough(rect: win32.RECT) bool {
    return win32.rectWidth(rect) >= MIN_DRAG_PX and win32.rectHeight(rect) >= MIN_DRAG_PX;
}

fn dpiScaleAt(point: win32.POINT) f32 {
    const monitor = monitor_id.MonitorId.nearestTo(point) orelse return 1.0;
    return win32.dpiToScale(monitor.dpi());
}

fn cursorForHandle(handle: Handle) Cursor {
    return switch (handle) {
        .none => .arrow,
        .move => .move,
        .left, .right => .resize_horizontal,
        .top, .bottom => .resize_vertical,
        .top_left, .bottom_right => .resize_diagonal_down,
        .top_right, .bottom_left => .resize_diagonal_up,
    };
}

/// A filled, bordered, rounded control with `label` centred in `font`; `rect` is in bitmap coordinates.
fn drawControlFace(bitmap: *const OverlayBitmap, pen: *Pen, rect: win32.RECT, label: []const u8, font: text_mod.Font, face: ControlFace) void {
    const control: Box = .{ .left = rect.left, .top = rect.top, .right = rect.right, .bottom = rect.bottom };
    pixel_buffer.fillRoundedBox(bitmap.canvas(), control, face.radius, face.border);
    pixel_buffer.fillRoundedBox(bitmap.canvas(), control.inset(@intCast(face.border_px)), face.radius -| face.border_px, face.fill);
    const text_size = pen.measure(font, label);
    const text_x = rect.left + @divTrunc(@max(0, win32.rectWidth(rect) - text_size.width), 2);
    const text_y = rect.top + @divTrunc(@max(0, win32.rectHeight(rect) - text_size.height), 2);
    pen.draw(font, label, text_x, text_y, face.text_color);
    pen.flush();
    pixel_buffer.fixTextAlphaRect(bitmap.canvas(), text_x, text_y, @intCast(text_size.width), @intCast(text_size.height));
}

/// A dialog palette colour for GDI; converted as drawn, since the sRGB maths isn't known to fold at comptime.
fn paletteArgb(palette_color: ui.Color) u32 {
    return color_convert.toArgb(palette_color);
}

fn cursorPosition() ?win32.POINT {
    const point = input_state.cursorPosition() orelse {
        slog.debug("Failed to read the cursor position for the region overlay", .{});
        return null;
    };
    return .{ .x = point.x, .y = point.y };
}

fn handleWindowEvent(context: *anyopaque, event: WindowEvent) bool {
    const self: *Overlay = @ptrCast(@alignCast(context));
    return self.handleEvent(event);
}
