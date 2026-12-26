//! Draws a thumbnail's overlay, and the hover zoom's copy of it, skipping a redraw when nothing it shows has changed.
const std = @import("std");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const window = @import("window.zig");
const overlay = @import("overlay.zig");
const look = @import("look.zig");
const overlay_tools = @import("overlay_tools.zig");
const hover_zoom_mod = @import("hover_zoom.zig");
const roster = @import("../clients/roster.zig");

const Config = config_mod.Config;
const ThumbnailWindow = window.ThumbnailWindow;

/// What every overlay is drawn with, and the hover zoom, whose text is redrawn whenever its thumbnail's is.
pub const Renderer = struct {
    tools: overlay_tools.Tools,
    hover_zoom: hover_zoom_mod.HoverZoom = .{},

    pub fn init(allocator: std.mem.Allocator) Renderer {
        return .{ .tools = .init(allocator) };
    }

    pub fn deinit(self: *Renderer) void {
        self.hover_zoom.deinit(self.tools.allocator);
        self.tools.deinit();
    }

    /// `readings` come from the thumbnail's client.
    pub fn render(self: *Renderer, config: *const Config, thumbnail: *ThumbnailWindow, readings: roster.Readings, marks: look.Marks, active_source: ?window_id.WindowId) !void {
        const settings = overlay.createRenderSettings(config, thumbnail, readings, marks, active_source);

        if (thumbnail.render_cache.settings) |cached| {
            if (look.renderSettingsEqual(cached, settings)) return;
            if (look.renderSettingsOnlyVisibilityChanged(cached, settings)) {
                thumbnail.show(settings.shows_thumbnail);
                thumbnail.render_cache.settings = settings;
                return;
            }
        }

        thumbnail.show(settings.shows_thumbnail);
        if (settings.shows_thumbnail) {
            try overlay.renderThumbnailOverlay(&self.tools, thumbnail, settings, config);
            self.hover_zoom.renderOverlay(&self.tools, thumbnail, settings, config);
        }

        // Only settings the overlay was drawn with, or showing it again would skip the redraw and show stale content.
        thumbnail.render_cache.settings = if (settings.shows_thumbnail) settings else null;
    }
};
