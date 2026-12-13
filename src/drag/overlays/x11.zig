//! X11's drag overlays: none yet, so a drag shows no ghosts or hint and snaps to no ghost.
const std = @import("std");
const window_id = @import("../../platform/window_id.zig");
const config_mod = @import("../../config.zig");
const font_cache = @import("../../thumbnail/font_cache.zig");
const ghost_groups = @import("../ghost_groups.zig");

const Config = config_mod.Config;
const FontCache = font_cache.FontCache;
const GhostGroup = ghost_groups.GhostGroup;

pub const DragOverlays = struct {
    pub fn init(_: std.mem.Allocator) DragOverlays {
        return .{};
    }

    pub fn deinit(_: *DragOverlays) void {}

    pub fn show(_: *DragOverlays, _: *FontCache, _: *const Config, _: window_id.OwnWindow, _: ?[]const u8) void {}

    pub fn hide(_: *DragOverlays) void {}

    pub fn ghostGroups(_: *const DragOverlays) ?[]const GhostGroup {
        return null;
    }
};
