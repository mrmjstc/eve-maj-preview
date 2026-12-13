//! The enlarged copy of a thumbnail shown while the cursor rests on it.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const input_state = @import("../platform/input_state.zig");
const live_preview_mod = @import("../platform/live_preview.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const window = @import("window.zig");
const overlay = @import("overlay.zig");
const look = @import("look.zig");
const font_cache_mod = @import("font_cache.zig");
const zoom = @import("../layout/zoom.zig");
const monitors = @import("../layout/monitors.zig");
const log = @import("../log.zig");

const LivePreview = live_preview_mod.LivePreview;
const ThumbnailWindow = window.ThumbnailWindow;
const Config = config_mod.Config;
const FontCache = font_cache_mod.FontCache;
const slog = log.Scoped("hover_zoom");

pub const HoverZoom = struct {
    /// The game picture, and the thumbnail's text overlay redrawn at the zoom's size above it; created on first use, then kept hidden between zooms.
    windows: ?thumbnail_windows.Pair = null,
    live_preview: ?LivePreview = null,
    /// The client being shown; null while hidden.
    source_window: ?window_id.WindowId = null,
    /// Screen rect of the zoom while shown.
    rect: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
    render_cache: overlay.RenderCache = .{},

    /// Cheap to repeat on every mouse move: does nothing while `thumbnail` is already shown.
    /// `allocator`: for the windows' first creation only.
    pub fn show(self: *HoverZoom, allocator: std.mem.Allocator, font_cache: *FontCache, thumbnail: *const ThumbnailWindow, config: *const Config) void {
        if (self.source_window == thumbnail.source_window) return;
        self.hide();
        // A blank thumbnail has no picture to enlarge.
        if (thumbnail.live_preview == null) return;

        const windows = self.windows orelse blk: {
            // Click-through, so the thumbnail underneath keeps the mouse and decides when the zoom closes.
            const created: thumbnail_windows.Pair = thumbnail_windows.Pair.create(allocator, .{ .is_click_through = true }) catch |err| {
                slog.err("Failed to create the hover zoom windows: {}", .{err});
                return;
            };
            self.windows = created;
            break :blk created;
        };
        const interaction = &config.interaction;

        const base = thumbnail.windows.screenRect() orelse {
            slog.warn("Failed to read the thumbnail rect to zoom '{s}'", .{thumbnail.character_name});
            return;
        };
        const bounds = monitors.monitorBounds(thumbnail.windows.monitor()).bounds;
        const rect = zoom.zoomedRect(base, interaction.hover_zoom_percent, interaction.hover_zoom_anchor, bounds);
        const size: window.Size = .{ .width = win32.rectWidth(rect), .height = win32.rectHeight(rect) };

        self.live_preview = LivePreview.start(windows.picture(), thumbnail.source_window, size) catch |err| {
            slog.warn("Failed to show the hover zoom preview for '{s}': {}", .{ thumbnail.character_name, err });
            return;
        };

        self.source_window = thumbnail.source_window;
        self.rect = rect;
        windows.showPictureAt(rect);

        // Null before the thumbnail's first render; renderOverlay draws the text then.
        const settings = thumbnail.render_cache.settings orelse return;
        self.drawOverlay(font_cache, thumbnail, settings, config);
    }

    /// Call after any thumbnail's overlay is redrawn; ignores all but the zoomed one.
    pub fn renderOverlay(self: *HoverZoom, font_cache: *FontCache, thumbnail: *const ThumbnailWindow, settings: look.RenderSettings, config: *const Config) void {
        if (self.source_window != thumbnail.source_window) return;
        self.drawOverlay(font_cache, thumbnail, settings, config);
    }

    /// Goes last in a batch that raises thumbnails, so none is composited above the zoom; false once the batch has failed.
    pub fn deferRaise(self: *const HoverZoom, batch: *thumbnail_windows.Batch) bool {
        if (self.source_window == null) return true;
        const windows = if (self.windows) |*created| created else return true;
        return batch.raise(windows);
    }

    pub fn hide(self: *HoverZoom) void {
        // Hidden before unregistering, so the window never shows its empty background.
        if (self.windows) |windows| windows.hide();
        if (self.live_preview) |preview| preview.stop();
        self.live_preview = null;
        self.source_window = null;
    }

    /// X11's: keeps the zoomed preview drawn.
    pub fn handleNativeEvent(self: *HoverZoom, event: live_preview_mod.NativeEvent) void {
        if (self.live_preview) |*preview| preview.handleNativeEvent(event);
    }

    /// Shows the overlay again if `own` is it, after X11 lost it.
    pub fn presentExposed(self: *const HoverZoom, own: thumbnail_windows.OwnWindow) void {
        const windows = if (self.windows) |*created| created else return;
        if (own == windows.picture() or !windows.owns(own)) return;
        const bitmap = if (self.render_cache.bitmap) |*rendered| rendered else return;
        windows.present(bitmap, if (self.render_cache.settings) |settings| settings.overlay_alpha else 255);
    }

    /// Hides the zoom unless the cursor still rests on its live thumbnail; also run per tick, since a hidden or moved thumbnail sends no mouse leave.
    pub fn check(self: *HoverZoom, config: *const Config, thumbnails: []const ThumbnailWindow) void {
        const shown = self.source_window orelse return;
        const interaction = &config.interaction;
        if (!interaction.hover_zoom_enabled or interaction.click_through) return self.hide();
        for (thumbnails) |*thumbnail| {
            if (thumbnail.source_window == shown and thumbnail.live_preview != null and isHovered(thumbnail)) return;
        }
        self.hide();
    }

    pub fn deinit(self: *HoverZoom) void {
        self.hide();
        if (self.windows) |windows| windows.destroy();
        self.windows = null;
        self.render_cache.deinit();
    }

    /// Text keeps the thumbnail's font sizes; only the canvas grows.
    fn drawOverlay(self: *HoverZoom, font_cache: *FontCache, thumbnail: *const ThumbnailWindow, settings: look.RenderSettings, config: *const Config) void {
        const windows = self.windows orelse return;
        const width = win32.rectWidth(self.rect);
        const height = win32.rectHeight(self.rect);
        var zoomed = settings;
        zoomed.overlay_width = width;
        zoomed.overlay_height = height;
        // Its measured text is keyed by font only, and nothing clears it on a rename.
        self.render_cache.invalidate();
        overlay.renderOverlay(font_cache, &self.render_cache, &windows, thumbnail, zoomed, config) catch |err| {
            slog.err("Failed to render the hover zoom overlay for '{s}': {}", .{ thumbnail.character_name, err });
            return;
        };
        // Shown only once drawn, so it never flashes the previous zoom's text.
        if (!windows.isOverlayShown()) windows.showOverlayAt(self.rect);
    }
};

fn isHovered(thumbnail: *const ThumbnailWindow) bool {
    if (thumbnail.is_dragged) return false;
    const cursor = input_state.cursorPosition() orelse return false;
    return thumbnail.containsPoint(cursor);
}
