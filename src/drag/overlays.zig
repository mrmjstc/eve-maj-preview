//! What a drag shows on screen from start to drop: the ghost outlines of the other saved positions, and the hint box.
const std = @import("std");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const overlay_window = @import("../platform/overlay_window.zig");
const text = @import("../platform/text.zig");
const window_id = @import("../platform/window_id.zig");
const color = @import("../util/color.zig");
const geometry = @import("../util/geometry.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const config_mod = @import("../config.zig");
const draw = @import("../thumbnail/draw.zig");
const font_cache_mod = @import("../thumbnail/font_cache.zig");
const look = @import("../thumbnail/look.zig");
const ghost_groups = @import("ghost_groups.zig");
const monitors = @import("../layout/monitors.zig");
const lang = @import("../lang/lang.zig");
const palette = @import("../palette.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const FontCache = font_cache_mod.FontCache;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const OverlayWindow = overlay_window.OverlayWindow;
const OwnWindow = window_id.OwnWindow;
const slog = log.Scoped("drag_overlays");

pub const GhostGroup = ghost_groups.GhostGroup;

const OUTLINE_THICKNESS = 2;
const HINT_PADDING = 10;
const HINT_LINE_GAP = 4;

pub const DragOverlays = struct {
    ghost: GhostOverlay,
    hint: HintBox = .{},

    pub fn init(allocator: std.mem.Allocator) DragOverlays {
        return .{ .ghost = .init(allocator) };
    }

    pub fn deinit(self: *DragOverlays) void {
        self.ghost.deinit();
        self.hint.deinit();
    }

    /// Once when a drag starts; `dragged_character` is null when `dragging` isn't a thumbnail's, which leaves out the ghosts.
    pub fn show(self: *DragOverlays, font_cache: *FontCache, config: *const Config, dragging: OwnWindow, dragged_character: ?[]const u8) void {
        const nearest = monitors.nearestMonitorBounds(dragging);
        const dpi = monitors.dpiForMonitor(nearest.monitor);
        if (dragged_character) |name| {
            if (config.snapping.show_ghost_position_borders) self.ghost.show(font_cache, dpi, config, name);
        }
        self.hint.show(font_cache, dpi, config, nearest.bounds);
    }

    pub fn hide(self: *DragOverlays) void {
        self.ghost.hide();
        self.hint.hide();
    }

    /// Borrowed, valid until hide; null when the ghosts aren't shown.
    pub fn ghostGroups(self: *const DragOverlays) ?[]const GhostGroup {
        return self.ghost.groups;
    }
};

/// Outlines every other saved position, named, for the length of a drag.
const GhostOverlay = struct {
    allocator: std.mem.Allocator,
    window: OverlayWindow = .{},
    bitmap: ?OverlayBitmap = null,
    /// Set by show for the whole drag, so snapping needn't recompute it every mouse move; null while hidden.
    groups: ?[]GhostGroup = null,

    fn init(allocator: std.mem.Allocator) GhostOverlay {
        return .{ .allocator = allocator };
    }

    fn deinit(self: *GhostOverlay) void {
        self.clearGroups();
        if (self.bitmap) |*bitmap| bitmap.deinit();
        self.window.deinit();
    }

    /// Also run at the start of show, so snapping never reads a stale slice.
    fn clearGroups(self: *GhostOverlay) void {
        const groups = self.groups orelse return;
        ghost_groups.freeGroups(self.allocator, groups);
        self.groups = null;
    }

    /// Once per drag, since the ghosts don't change during it.
    fn show(self: *GhostOverlay, font_cache: *FontCache, dpi: u32, config: *const Config, exclude_character: []const u8) void {
        self.clearGroups();
        const groups = ghost_groups.collect(self.allocator, config, exclude_character) catch |err| {
            slog.err("Failed to collect ghost positions: {}", .{err});
            return;
        };
        self.groups = groups;
        if (groups.len == 0) return self.window.hide();

        var bounds = groups[0].rect;
        for (groups[1..]) |group| {
            bounds.left = @min(bounds.left, group.rect.left);
            bounds.top = @min(bounds.top, group.rect.top);
            bounds.right = @max(bounds.right, group.rect.right);
            bounds.bottom = @max(bounds.bottom, group.rect.bottom);
        }
        if (bounds.width() <= 0 or bounds.height() <= 0) return self.window.hide();

        const font = font_cache.characterNameFont(&config.thumbnail, dpi) catch |err| {
            slog.err("Failed to get the font for the ghost outlines: {}", .{err});
            return;
        };
        const bitmap = OverlayBitmap.ensureSize(&self.bitmap, bounds.width(), bounds.height()) catch |err| {
            slog.err("Failed to allocate the ghost outlines' bitmap: {}", .{err});
            return;
        };
        bitmap.clear();
        var pen = bitmap.pen();
        defer pen.deinit();

        // Reduced alpha, so it reads as a ghost rather than a real thumbnail.
        const outline_color: u32 = color.withAlpha(config.focusedBorderColor(), 0xB0);
        // Labelled as an unfocused thumbnail at full opacity names its character.
        const name_style = look.characterNameStyle(&config.thumbnail, .inactive, null, 255, geometry.dpiToScale(dpi));

        for (groups) |group| {
            const ghost: draw.TextDimensions = .{ .width = @intCast(group.rect.width()), .height = @intCast(group.rect.height()) };
            const local_x = group.rect.left - bounds.left;
            const local_y = group.rect.top - bounds.top;

            const dimensions = draw.measureText(&pen, font, group.names);
            const placed = draw.calculateTextPosition(name_style.position, dimensions, ghost, name_style.offset_x, name_style.offset_y);
            const text_box: geometry.Rect = .fromSized(.{ .left = local_x + placed.x, .top = local_y + placed.y, .width = @intCast(dimensions.width), .height = @intCast(dimensions.height) });
            const free_corners = draw.freeCorners(i32, .{ placed.x, placed.y }, .{ text_box.width(), text_box.height() }, .{ group.rect.width(), group.rect.height() });
            pixel_buffer.fillCornersRounded(bitmap.canvas(), text_box, @intCast(@max(0, name_style.bg_corner_radius)), free_corners, name_style.bg_color);

            pixel_buffer.drawRectOutline(bitmap.canvas(), local_x, local_y, ghost.width, ghost.height, OUTLINE_THICKNESS, outline_color);
            draw.renderText(&pen, font, group.names, text_box.left, text_box.top, name_style.color);
            pen.flush();
            pixel_buffer.fixTextAlphaRect(bitmap.canvas(), text_box.left, text_box.top, dimensions.width, dimensions.height);
        }

        self.window.show(bounds, bitmap);
    }

    fn hide(self: *GhostOverlay) void {
        self.clearGroups();
        self.window.hide();
    }
};

/// Two lines on how dragging works, centred on the dragged window's monitor and static for the drag.
const HintBox = struct {
    window: OverlayWindow = .{},
    bitmap: ?OverlayBitmap = null,

    fn deinit(self: *HintBox) void {
        if (self.bitmap) |*bitmap| bitmap.deinit();
        self.window.deinit();
    }

    fn show(self: *HintBox, font_cache: *FontCache, dpi: u32, config: *const Config, monitor_bounds: geometry.Rect) void {
        const font = font_cache.characterNameFont(&config.thumbnail, dpi) catch |err| {
            slog.err("Failed to get the font for the drag hint: {}", .{err});
            return;
        };
        const lines = [_][]const u8{
            lang.text("Hold Ctrl to move all thumbnails together"),
            lang.text("Turn off dragging from the tray icon or settings"),
        };
        const sizes = self.measure(font, &lines) orelse return;
        var content_width: usize = 0;
        for (sizes) |size| content_width = @max(content_width, size.width);
        const width: i32 = @intCast(content_width + HINT_PADDING * 2);
        const height: i32 = @intCast(sizes[0].height + sizes[1].height + HINT_LINE_GAP + HINT_PADDING * 2);

        const bitmap = OverlayBitmap.ensureSize(&self.bitmap, width, height) catch |err| {
            slog.err("Failed to allocate the drag hint's bitmap: {}", .{err});
            return;
        };
        bitmap.fill(palette.HINT_BACKGROUND);
        var pen = bitmap.pen();
        defer pen.deinit();
        const text_color = color.withAlpha(config.thumbnail.character_name_text.color, 0xFF);
        var line_top: i32 = HINT_PADDING;
        for (lines, sizes) |line, size| {
            draw.renderText(&pen, font, line, HINT_PADDING, line_top, text_color);
            pen.flush();
            pixel_buffer.fixTextAlphaRect(bitmap.canvas(), HINT_PADDING, line_top, size.width, size.height);
            line_top += @as(i32, @intCast(size.height)) + HINT_LINE_GAP;
        }

        const rect: geometry.Rect = .fromSized(.{
            .left = monitor_bounds.left + @divTrunc(monitor_bounds.width() - width, 2),
            .top = monitor_bounds.top + @divTrunc(monitor_bounds.height() - height, 2),
            .width = width,
            .height = height,
        });
        self.window.show(rect, bitmap);
    }

    /// With draw's padding; measured with a pen on the last hint's bitmap, so an unchanged hint doesn't remake it.
    fn measure(self: *HintBox, font: text.Font, lines: *const [2][]const u8) ?[2]draw.TextDimensions {
        const bitmap = if (self.bitmap) |*existing| existing else OverlayBitmap.ensureSize(&self.bitmap, 1, 1) catch |err| {
            slog.err("Failed to allocate the drag hint's bitmap: {}", .{err});
            return null;
        };
        var pen = bitmap.pen();
        defer pen.deinit();
        var sizes: [2]draw.TextDimensions = undefined;
        for (lines, &sizes) |line, *size| size.* = draw.measureText(&pen, font, line);
        return sizes;
    }

    fn hide(self: *const HintBox) void {
        self.window.hide();
    }
};
