//! The Linux build's stand-in for ThumbnailSet until App runs there: a row of live thumbnails, each with its character's name and a border that marks the active one.
const std = @import("std");
const fonts = @import("../platform/fonts.zig");
const input_state = @import("../platform/input_state.zig");
const live_preview = @import("../platform/live_preview.zig");
const pointer_capture = @import("../platform/pointer_capture.zig");
const text = @import("../platform/text.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_event = @import("../platform/window_event.zig");
const window_id = @import("../platform/window_id.zig");
const xlib = @import("../platform/x11/xlib.zig");
const connection_mod = @import("../platform/x11/connection.zig");
const window_manager = @import("../platform/x11/window_manager.zig");
const scout = @import("../clients/scout.zig");
const draw = @import("../thumbnail/draw.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const Connection = connection_mod.Connection;
const LivePreview = live_preview.LivePreview;
const OverlayBitmap = thumbnail_windows.OverlayBitmap;
const Pair = thumbnail_windows.Pair;
const WindowEvent = window_event.WindowEvent;
const WindowId = window_id.WindowId;
const slog = log.Scoped("thumbnail_row");

const SIZE: live_preview.Size = .{ .width = 384, .height = 216 };
/// Between thumbnails, and between the first and the screen's corner.
const GAP = 8;
const NAME_PIXEL_SIZE = 15;
/// From the overlay's corner to the name's background.
const NAME_INSET = 6;
const BORDER_THICKNESS = 2;
const ACTIVE_BORDER_COLOR = 0xFFE6B450;
const INACTIVE_BORDER_COLOR = 0xFF3A3A3A;
const NAME_COLOR = 0xFFFFFFFF;
/// Premultiplied, as the canvas is.
const NAME_BACKGROUND_COLOR = 0xA0000000;
const NAME_CORNER_RADIUS = 4;
/// Long enough for "EVE - " plus any character name, as the scout keeps them.
const MAX_NAME_LENGTH = 64;

const Thumbnail = struct {
    source: WindowId,
    windows: Pair,
    /// Null when the client couldn't be shown, leaving the picture black.
    preview: ?LivePreview,
    /// The overlay as last drawn, presented again when it's exposed; null until the first draw.
    bitmap: ?OverlayBitmap = null,
    name_buffer: [MAX_NAME_LENGTH]u8 = undefined,
    name_length: usize = 0,

    fn name(self: *const Thumbnail) []const u8 {
        return self.name_buffer[0..self.name_length];
    }
};

/// A right-button drag in progress.
const Drag = struct {
    /// Whichever of the thumbnail's two windows was grabbed.
    grabbed: xlib.Window,
    /// Where the press landed in it.
    offset: window_event.Point,
};

/// Main thread only.
pub const ThumbnailRow = struct {
    allocator: std.mem.Allocator,
    connection: *const Connection,
    name_font: text.CachedFont = .{},
    thumbnails: std.ArrayList(Thumbnail) = .empty,
    drag: ?Drag = null,

    pub fn init(allocator: std.mem.Allocator, connection: *const Connection) !ThumbnailRow {
        var row: ThumbnailRow = .{ .allocator = allocator, .connection = connection };
        errdefer row.name_font.deinit(allocator);
        try row.name_font.ensure(allocator, "thumbnail name", fonts.UI_FACE, NAME_PIXEL_SIZE, .bold);
        return row;
    }

    pub fn deinit(self: *ThumbnailRow) void {
        self.clear();
        self.thumbnails.deinit(self.allocator);
        self.name_font.deinit(self.allocator);
    }

    /// Rebuilt whole, which is fine while clients come and go a few times a session.
    pub fn show(self: *ThumbnailRow, windows: []const scout.EveWindow, active: ?WindowId) void {
        self.clear();
        for (windows, 0..) |client, index| {
            const left: i32 = @intCast(GAP + index * (SIZE.width + GAP));
            self.add(client, left) catch |err| slog.err("Failed to show a thumbnail for '{s}': {}", .{ client.character_name, err });
        }
        self.drawOverlays(active);
    }

    pub fn drawOverlays(self: *ThumbnailRow, active: ?WindowId) void {
        for (self.thumbnails.items) |*thumbnail| self.drawOverlay(thumbnail, thumbnail.source == active);
    }

    /// Redraws, follows, drags and activates the clients; the main loop hands it every X event.
    pub fn handleEvent(self: *ThumbnailRow, event: *const xlib.XEvent) void {
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.preview) |*preview| preview.handleEvent(event);
            const window = event.xany.window;
            if (!thumbnail.windows.owns(window)) continue;
            const decoded = WindowEvent.fromXEvent(event) orelse continue;
            switch (decoded) {
                .paint => {
                    if (window == thumbnail.windows.picture) {
                        if (thumbnail.preview) |*preview| preview.draw(self.connection);
                    } else if (thumbnail.bitmap) |*bitmap| thumbnail.windows.present(bitmap, 255);
                },
                .left_press => {
                    const source = thumbnail_windows.sourceOf(window) orelse thumbnail.source;
                    window_manager.activate(self.connection, source.toInt()) catch |err| slog.err("Failed to activate '{s}': {}", .{ thumbnail.name(), err });
                },
                .right_press => |point| {
                    self.drag = .{ .grabbed = window, .offset = point };
                    pointer_capture.capture(window);
                },
                .pointer_move => self.dragTo(thumbnail, window),
                .right_release => self.endDrag(thumbnail, window),
                .pointer_leave => slog.debug("The pointer left '{s}'", .{thumbnail.name()}),
                .left_release, .wheel, .key_press, .text_input, .focus_lost, .resized, .close_requested, .capture_lost, .timer, .set_cursor, .move_ended, .caption_double_click => {},
            }
        }
    }

    /// The real cursor, as the drag code reads it, not the event's point, which lags behind a moving window.
    fn dragTo(self: *const ThumbnailRow, thumbnail: *const Thumbnail, window: xlib.Window) void {
        const drag = self.drag orelse return;
        if (drag.grabbed != window) return;
        const cursor = input_state.cursorPosition() orelse return;
        thumbnail.windows.moveTo(cursor.x - drag.offset.x, cursor.y - drag.offset.y, null);
    }

    fn endDrag(self: *ThumbnailRow, thumbnail: *const Thumbnail, window: xlib.Window) void {
        const drag = self.drag orelse return;
        if (drag.grabbed != window) return;
        self.drag = null;
        pointer_capture.release();
        const rect = thumbnail.windows.screenRect() orelse return;
        slog.info("Dropped '{s}' at {d},{d} with modifiers {x}", .{ thumbnail.name(), rect.left, rect.top, input_state.heldModifiers() });
    }

    fn add(self: *ThumbnailRow, client: scout.EveWindow, left: i32) !void {
        const windows: Pair = try .create(self.allocator, .{ .title = client.character_name, .x = left, .y = GAP, .size = SIZE, .is_click_through = false, .source = client.window });
        errdefer windows.destroy();
        const preview = LivePreview.start(windows.picture, client.window, SIZE) catch |err| blk: {
            slog.warn("Failed to show '{s}' live in its thumbnail: {}", .{ client.character_name, err });
            break :blk null;
        };
        errdefer if (preview) |shown| shown.stop();
        windows.show(true);

        var thumbnail: Thumbnail = .{ .source = client.window, .windows = windows, .preview = preview };
        thumbnail.name_length = @min(client.character_name.len, MAX_NAME_LENGTH);
        @memcpy(thumbnail.name_buffer[0..thumbnail.name_length], client.character_name[0..thumbnail.name_length]);
        try self.thumbnails.append(self.allocator, thumbnail);
    }

    fn clear(self: *ThumbnailRow) void {
        for (self.thumbnails.items) |thumbnail| {
            if (thumbnail.bitmap) |bitmap| bitmap.deinit();
            if (thumbnail.preview) |preview| preview.stop();
            thumbnail.windows.destroy();
        }
        self.thumbnails.clearRetainingCapacity();
    }

    fn drawOverlay(self: *const ThumbnailRow, thumbnail: *Thumbnail, is_active: bool) void {
        const bitmap = OverlayBitmap.ensureSize(&thumbnail.bitmap, SIZE.width, SIZE.height) catch |err| {
            slog.warn("Failed to make the overlay of '{s}': {}", .{ thumbnail.name(), err });
            return;
        };
        bitmap.clear();
        const canvas = bitmap.canvas();
        pixel_buffer.drawRectOutline(canvas, 0, 0, SIZE.width, SIZE.height, BORDER_THICKNESS, if (is_active) ACTIVE_BORDER_COLOR else INACTIVE_BORDER_COLOR);
        if (self.name_font.handle) |font| {
            var pen = thumbnail_windows.penFor(bitmap);
            defer pen.deinit();
            const dimensions = draw.measureText(&pen, font, thumbnail.name());
            draw.fillTextBackground(canvas, NAME_INSET, NAME_INSET, dimensions.width, dimensions.height, NAME_BACKGROUND_COLOR, NAME_CORNER_RADIUS, .full);
            draw.renderText(&pen, font, thumbnail.name(), NAME_INSET, NAME_INSET, NAME_COLOR);
        }
        thumbnail.windows.present(bitmap, 255);
    }
};
