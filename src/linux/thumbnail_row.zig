//! The Linux build's stand-in for ThumbnailSet until App runs there: a row of live thumbnails, each with its character's name and a border that marks the active one.
const std = @import("std");
const fonts = @import("../platform/fonts.zig");
const live_preview = @import("../platform/live_preview.zig");
const window_id = @import("../platform/window_id.zig");
const text = @import("../platform/text.zig");
const xlib = @import("../platform/x11/xlib.zig");
const connection_mod = @import("../platform/x11/connection.zig");
const argb_window = @import("../platform/x11/argb_window.zig");
const popup_window = @import("../platform/x11/popup_window.zig");
const window_manager = @import("../platform/x11/window_manager.zig");
const scout = @import("../clients/scout.zig");
const draw = @import("../thumbnail/draw.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
const LivePreview = live_preview.LivePreview;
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
const PIXEL_COUNT = @as(usize, SIZE.width) * SIZE.height;

const Thumbnail = struct {
    source: WindowId,
    /// The picture's window.
    window: xlib.Window,
    /// Null when the client couldn't be shown, leaving the picture black.
    preview: ?LivePreview,
    /// Null when it couldn't be created, leaving the picture bare.
    overlay: ?ArgbWindow,
    /// The overlay as last drawn, presented again when it's exposed; owned, freed in ThumbnailRow.clear.
    pixels: []u32,
    name_buffer: [MAX_NAME_LENGTH]u8 = undefined,
    name_length: usize = 0,

    fn name(self: *const Thumbnail) []const u8 {
        return self.name_buffer[0..self.name_length];
    }
};

/// Main thread only.
pub const ThumbnailRow = struct {
    allocator: std.mem.Allocator,
    connection: *const Connection,
    name_font: text.CachedFont = .{},
    thumbnails: std.ArrayList(Thumbnail) = .empty,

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
            self.add(client, .{ .x = left, .y = GAP }) catch |err| slog.err("Failed to show a thumbnail for '{s}': {}", .{ client.character_name, err });
        }
        self.drawOverlays(active);
    }

    pub fn drawOverlays(self: *const ThumbnailRow, active: ?WindowId) void {
        for (self.thumbnails.items) |*thumbnail| self.drawOverlay(thumbnail, thumbnail.source == active);
    }

    /// Redraws, follows and activates the clients; the main loop hands it every X event.
    pub fn handleEvent(self: *const ThumbnailRow, event: *const xlib.XEvent) void {
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.preview) |*preview| preview.handleEvent(event);
            const overlay_window = if (thumbnail.overlay) |overlay| overlay.window else xlib.None;
            const window = event.xany.window;
            if (window != thumbnail.window and window != overlay_window) continue;
            switch (event.type) {
                xlib.Expose => {
                    if (window == thumbnail.window) {
                        if (thumbnail.preview) |*preview| preview.draw(self.connection);
                    } else self.present(thumbnail);
                },
                xlib.ButtonPress => window_manager.activate(self.connection, thumbnail.source.toInt()) catch |err| slog.err("Failed to activate '{s}': {}", .{ thumbnail.name(), err }),
                else => {},
            }
        }
    }

    fn add(self: *ThumbnailRow, client: scout.EveWindow, position: popup_window.Position) !void {
        const window = try popup_window.create(self.connection, position, SIZE, "EVE-Maj Preview thumbnail");
        errdefer popup_window.destroy(self.connection, window);
        const preview = LivePreview.start(window, client.window, SIZE) catch |err| blk: {
            slog.warn("Failed to show '{s}' live in its thumbnail: {}", .{ client.character_name, err });
            break :blk null;
        };
        errdefer if (preview) |shown| shown.stop();
        // Created after the picture, so it stacks above it.
        const overlay = ArgbWindow.create(self.connection, position, SIZE, "EVE-Maj Preview thumbnail text") catch |err| blk: {
            slog.warn("Failed to create the text overlay for '{s}': {}", .{ client.character_name, err });
            break :blk null;
        };
        errdefer if (overlay) |created| created.destroy(self.connection);
        const pixels = try self.allocator.alloc(u32, PIXEL_COUNT);
        errdefer self.allocator.free(pixels);

        var thumbnail: Thumbnail = .{ .source = client.window, .window = window, .preview = preview, .overlay = overlay, .pixels = pixels };
        thumbnail.name_length = @min(client.character_name.len, MAX_NAME_LENGTH);
        @memcpy(thumbnail.name_buffer[0..thumbnail.name_length], client.character_name[0..thumbnail.name_length]);
        try self.thumbnails.append(self.allocator, thumbnail);
    }

    fn clear(self: *ThumbnailRow) void {
        for (self.thumbnails.items) |thumbnail| {
            if (thumbnail.overlay) |overlay| overlay.destroy(self.connection);
            if (thumbnail.preview) |preview| preview.stop();
            popup_window.destroy(self.connection, thumbnail.window);
            self.allocator.free(thumbnail.pixels);
        }
        self.thumbnails.clearRetainingCapacity();
    }

    fn drawOverlay(self: *const ThumbnailRow, thumbnail: *const Thumbnail, is_active: bool) void {
        const canvas: pixel_buffer.Canvas = .{ .pixels = thumbnail.pixels.ptr, .width = SIZE.width, .height = SIZE.height };
        @memset(thumbnail.pixels, 0);
        pixel_buffer.drawRectOutline(canvas, 0, 0, SIZE.width, SIZE.height, BORDER_THICKNESS, if (is_active) ACTIVE_BORDER_COLOR else INACTIVE_BORDER_COLOR);
        if (self.name_font.handle) |font| {
            var pen: text.Pen = .init(canvas);
            defer pen.deinit();
            const dimensions = draw.measureText(&pen, font, thumbnail.name());
            draw.fillTextBackground(canvas, NAME_INSET, NAME_INSET, dimensions.width, dimensions.height, NAME_BACKGROUND_COLOR, NAME_CORNER_RADIUS, .full);
            draw.renderText(&pen, font, thumbnail.name(), NAME_INSET, NAME_INSET, NAME_COLOR);
        }
        self.present(thumbnail);
    }

    fn present(self: *const ThumbnailRow, thumbnail: *const Thumbnail) void {
        const overlay = thumbnail.overlay orelse return;
        const canvas: pixel_buffer.Canvas = .{ .pixels = thumbnail.pixels.ptr, .width = SIZE.width, .height = SIZE.height };
        overlay.present(self.connection, canvas) catch |err| slog.warn("Failed to show the text overlay for '{s}': {}", .{ thumbnail.name(), err });
    }
};
