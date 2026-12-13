//! What a drag shows on screen from start to drop: the ghost outlines of the other saved positions, and the hint box; drawn on Windows only so far.
const std = @import("std");
const builtin = @import("builtin");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const font_cache_mod = @import("../thumbnail/font_cache.zig");
const ghost_groups = @import("ghost_groups.zig");

const Config = config_mod.Config;
const FontCache = font_cache_mod.FontCache;
const OwnWindow = window_id.OwnWindow;

pub const GhostGroup = ghost_groups.GhostGroup;

const impl = switch (builtin.os.tag) {
    .windows => @import("overlays/windows.zig"),
    .linux => @import("overlays/x11.zig"),
    else => @compileError("Unsupported OS"),
};

pub const DragOverlays = struct {
    impl: impl.DragOverlays,

    pub fn init(allocator: std.mem.Allocator) DragOverlays {
        return .{ .impl = .init(allocator) };
    }

    pub fn deinit(self: *DragOverlays) void {
        self.impl.deinit();
    }

    /// Once when a drag starts; `dragged_character` is null when `dragging` isn't a thumbnail's, which leaves out the ghosts.
    pub fn show(self: *DragOverlays, font_cache: *FontCache, config: *const Config, dragging: OwnWindow, dragged_character: ?[]const u8) void {
        self.impl.show(font_cache, config, dragging, dragged_character);
    }

    pub fn hide(self: *DragOverlays) void {
        self.impl.hide();
    }

    /// Borrowed, valid until hide; null when the ghosts aren't shown.
    pub fn ghostGroups(self: *const DragOverlays) ?[]const GhostGroup {
        return self.impl.ghostGroups();
    }
};
