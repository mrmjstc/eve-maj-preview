//! Where each thumbnail goes: its thumbnail space's grid, its saved position, or the new-thumbnail row.
const std = @import("std");
const monitor_id = @import("../platform/monitor_id.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const scout = @import("../clients/scout.zig");
const monitors = @import("monitors.zig");
const region_grid = @import("region_grid.zig");
const spaces = @import("spaces.zig");
const log = @import("../log.zig");

const RegionFitGrid = region_grid.RegionFitGrid;
const RegionFitCap = region_grid.RegionFitCap;
const scalePixels = geometry.scalePixels;
const dpiToScale = geometry.dpiToScale;
const slog = log.Scoped("layout");

/// A saved place showing less of the thumbnail than this, each way, on every monitor is pulled back onto one, as it couldn't be grabbed.
const GRAB_PIXELS = 50;

/// One active space's grid for a layout pass; sizes are physical pixels.
pub const SpaceCell = struct {
    region: geometry.Rect,
    grid: RegionFitGrid,
    direction: types.RegionFitDirection,
    spacing: i32,

    pub fn position(self: SpaceCell, rank: usize) config_mod.Position {
        return region_grid.regionFitPositionForGrid(self.region, self.grid, rank, self.direction, self.spacing);
    }
};

/// Indexed like thumbnail_spaces; null for an inactive space.
pub const SpaceCells = [spaces.MAX_SPACES]?SpaceCell;

/// The monitors a pass places thumbnails on, in physical pixels.
pub const Screens = struct {
    rects: [monitor_id.MAX_COUNT]geometry.Rect = undefined,
    count: usize = 0,

    /// Every monitor connected now.
    pub fn current() Screens {
        var screens: Screens = .{};
        screens.count = monitors.monitorRects(&screens.rects).len;
        return screens;
    }

    pub fn slice(self: *const Screens) []const geometry.Rect {
        return self.rects[0..self.count];
    }

    /// The same monitors at the same places, in the same order.
    pub fn eql(self: *const Screens, other: *const Screens) bool {
        return std.mem.eql(u8, std.mem.sliceAsBytes(self.slice()), std.mem.sliceAsBytes(other.slice()));
    }
};

const Axis = enum {
    x,
    y,

    /// How the clamp warning names the axis and its two ends.
    fn words(self: Axis) struct { label: []const u8, low: []const u8, high: []const u8 } {
        return switch (self) {
            .x => .{ .label = "X", .low = "left", .high = "right" },
            .y => .{ .label = "Y", .low = "up", .high = "down" },
        };
    }
};

/// Read-only view over what thumbnail placement depends on: config, the current thumbnails' names (for counts and ranks), the desktop and its monitors.
pub const Layout = struct {
    config: *const config_mod.Config,
    /// Borrowed for the pass; one per thumbnail, in the set's order.
    names: []const []const u8,
    /// The spawn row's bounds when no monitor is configured: every monitor together, in physical pixels.
    desktop: geometry.Rect,
    /// What a saved place must show a thumbnail on; none pulls nothing back.
    screens: Screens = .{},

    /// Always null for the generic "not logged in" name, which never has a saved position of its own.
    fn savedPosition(self: Layout, character_name: []const u8) ?config_mod.Position {
        if (scout.isGenericCharacterName(character_name) or !self.config.display.honor_saved_positions) return null;
        return self.config.characterPosition(character_name);
    }

    /// Ranks this thumbnail's slot in the left-to-right spawn row, which only hand-placed thumbnails with no saved position join.
    fn unpositionedIndex(self: Layout, up_to: usize) usize {
        var count: usize = 0;
        for (self.names[0..@min(up_to, self.names.len)]) |name| {
            if (self.savedPosition(name) != null) continue;
            if (spaces.spaceFor(self.config, name) != null) continue;
            count += 1;
        }
        return count;
    }

    pub fn spaceCounts(self: Layout) spaces.SpaceCounts {
        var counts: spaces.SpaceCounts = @splat(0);
        for (self.names) |name| {
            if (spaces.spaceFor(self.config, name)) |space_index| counts[space_index] += 1;
        }
        return counts;
    }

    /// Every active space's grid, sized for `counts` cells; the same for every thumbnail in a pass, so compute it once.
    pub fn spaceCells(self: Layout, counts: *const spaces.SpaceCounts) SpaceCells {
        var cells: SpaceCells = @splat(null);
        for (spaces.listed(self.config), 0..) |*space, i| {
            const region = shownRegion(spaces.activeRect(space) orelse continue, self.screens.slice());
            const grid = region_grid.calculateRegionFitGrid(region, counts[i], space.spacing, space.spacing, self.regionFitAspectRatio(), self.thumbnailSizeCap(region, space.limit_to_thumbnail_size));
            cells[i] = .{ .region = region, .grid = grid, .direction = space.direction, .spacing = space.spacing };
        }
        return cells;
    }

    /// A hand-placed thumbnail's spot: its saved position, else the next slot in the spawn row.
    pub fn calculateThumbnailPosition(
        self: Layout,
        character_name: []const u8,
        thumbnail_width: i32,
        thumbnail_height: i32,
        index: usize,
        monitor_bounds: ?geometry.Rect,
        scale: f32,
    ) config_mod.Position {
        const display = &self.config.display;

        if (self.savedPosition(character_name)) |saved_position| {
            // Saved positions are absolute physical pixels (see saveThumbnailPosition), so scaling doesn't apply.
            const saved: geometry.Rect = .fromSized(.{ .left = saved_position.x, .top = saved_position.y, .width = thumbnail_width, .height = thumbnail_height });
            // Not saved, so the place comes back once its monitor does.
            if (pulledOnScreen(saved, self.screens.slice())) |shown| {
                slog.info("Saved position of '{s}' ({}, {}) is off every monitor, showing it at ({}, {})", .{ character_name, saved_position.x, saved_position.y, shown.x, shown.y });
                return shown;
            }
            slog.debug("Using saved position for {s}: ({}, {})", .{ character_name, saved_position.x, saved_position.y });
            return .{ .x = saved_position.x, .y = saved_position.y };
        }

        // Wraps to a new row once a row runs out of width, instead of overlapping.
        const slot = @as(i32, @intCast(self.unpositionedIndex(index)));
        const step_x = thumbnail_width + scalePixels(display.new_thumbnail_spacing, scale);
        const step_y = thumbnail_height + scalePixels(display.new_thumbnail_spacing, scale);

        const bounds = monitor_bounds orelse self.desktop;

        // start_x/start_y are monitor-relative when a monitor is configured, absolute otherwise.
        const start_x = scalePixels(display.start_x, scale) + (if (monitor_bounds != null) bounds.left else 0);
        const start_y = scalePixels(display.start_y, scale) + (if (monitor_bounds != null) bounds.top else 0);

        const columns_per_row = @max(@divTrunc(bounds.right - start_x, @max(step_x, 1)), 1);
        const row = @divTrunc(slot, columns_per_row);
        const column = @mod(slot, columns_per_row);
        slog.debug("Thumbnail #{} has no saved position, spawning at unpositioned slot {} (row {}, col {})", .{ index, slot, row, column });

        var position: config_mod.Position = .{ .x = start_x + column * step_x, .y = start_y + row * step_y };

        // Keeps a thumbnail from spawning fully off-screen; only bites once rows overflow the screen's height.
        const clamp_margin = 50;
        const monitor_suffix = if (monitor_bounds != null) " for monitor" else "";
        clampAxisWithWarn(&position.x, bounds.left - clamp_margin, bounds.right - thumbnail_width + clamp_margin, .x, monitor_suffix);
        clampAxisWithWarn(&position.y, bounds.top - clamp_margin, bounds.bottom - thumbnail_height + clamp_margin, .y, monitor_suffix);

        return position;
    }

    /// Spaces always keep the configured thumbnail's shape.
    fn regionFitAspectRatio(self: Layout) f32 {
        return @as(f32, @floatFromInt(self.config.thumbnail.width)) / @as(f32, @floatFromInt(self.config.thumbnail.height));
    }

    /// In physical pixels, scaled for the space's own monitor rather than the app's; null unless `should_limit`.
    fn thumbnailSizeCap(self: Layout, region: geometry.Rect, should_limit: bool) ?RegionFitCap {
        if (!should_limit) return null;
        const scale = dpiToScale(monitors.dpiForMonitor(.nearestTo(region.center())));
        return .{ .width = scalePixels(self.config.thumbnail.width, scale), .height = scalePixels(self.config.thumbnail.height, scale) };
    }
};

/// The cell grid this character's space uses, or null when it's placed by hand.
pub fn cellFor(config: *const config_mod.Config, cells: *const SpaceCells, character_name: []const u8) ?SpaceCell {
    const space_index = spaces.spaceFor(config, character_name) orelse return null;
    return cells[space_index];
}

/// Where `rect` goes to show whole on the monitor nearest its centre, if no monitor shows a GRAB_PIXELS square of it; else null.
pub fn pulledOnScreen(rect: geometry.Rect, screens: []const geometry.Rect) ?config_mod.Position {
    if (screens.len == 0) return null;
    // A thumbnail smaller than the square need only show whole.
    const needed_width = @min(GRAB_PIXELS, rect.width());
    const needed_height = @min(GRAB_PIXELS, rect.height());
    for (screens) |screen| {
        const shown = rect.clampTo(screen);
        if (shown.width() >= needed_width and shown.height() >= needed_height) return null;
    }
    const target = nearestScreen(rect.center(), screens);
    return .{ .x = startOnScreen(rect.left, rect.width(), target.left, target.right), .y = startOnScreen(rect.top, rect.height(), target.top, target.bottom) };
}

/// A space off every monitor is shown on the nearest, cut to fit; not saved, so its place comes back once its monitor does.
fn shownRegion(region: geometry.Rect, screens: []const geometry.Rect) geometry.Rect {
    const position = pulledOnScreen(region, screens) orelse return region;
    const moved: geometry.Rect = .fromSized(.{ .left = position.x, .top = position.y, .width = region.width(), .height = region.height() });
    return moved.clampTo(nearestScreen(region.center(), screens));
}

/// `screens` is non-empty.
fn nearestScreen(point: geometry.Point, screens: []const geometry.Rect) geometry.Rect {
    var nearest = screens[0];
    var nearest_distance: i64 = std.math.maxInt(i64);
    for (screens) |screen| {
        const delta_x: i64 = @max(screen.left - point.x, 0, point.x - (screen.right - 1));
        const delta_y: i64 = @max(screen.top - point.y, 0, point.y - (screen.bottom - 1));
        const distance = delta_x * delta_x + delta_y * delta_y;
        if (distance >= nearest_distance) continue;
        nearest = screen;
        nearest_distance = distance;
    }
    return nearest;
}

/// One axis of pulledOnScreen: `start` moved the least so `length` fits between `low` and `high`, or to `low` if it's longer.
fn startOnScreen(start: i32, length: i32, low: i32, high: i32) i32 {
    if (length >= high - low) return low;
    return std.math.clamp(start, low, high - length);
}

/// `suffix` ends the warning, as " for monitor".
fn clampAxisWithWarn(value: *i32, min: i32, max: i32, axis: Axis, suffix: []const u8) void {
    const words = axis.words();
    if (value.* < min) {
        slog.warn("Thumbnail {s} position {} too far {s}{s}, clamping to {}", .{ words.label, value.*, words.low, suffix, min });
        value.* = min;
    } else if (value.* > max) {
        slog.warn("Thumbnail {s} position {} too far {s}{s}, clamping to {}", .{ words.label, value.*, words.high, suffix, max });
        value.* = max;
    }
}

const testing = std.testing;

/// Wide enough for four 200px thumbnails a row at the default 10px start and spacing.
const TEST_BOUNDS: geometry.Rect = .{ .left = 0, .top = 0, .right = 1000, .bottom = 800 };
const TEST_WIDTH = 200;
const TEST_HEIGHT = 100;

fn testConfig() !config_mod.Config {
    return .defaultsWithProfile(testing.allocator, "Test");
}

fn savePosition(config: *config_mod.Config, character_name: []const u8, x: i32, y: i32) !void {
    (try config.findOrCreateCharacter(character_name)).position = .{ .x = x, .y = y };
}

fn spawnAt(config: *const config_mod.Config, names: []const []const u8, character_name: []const u8, index: usize, bounds: geometry.Rect) config_mod.Position {
    const layout: Layout = .{ .config = config, .names = names, .desktop = bounds };
    return layout.calculateThumbnailPosition(character_name, TEST_WIDTH, TEST_HEIGHT, index, bounds, 1.0);
}

/// Two monitors side by side, the second taller, leaving a gap below the first.
const TEST_SCREENS = [_]geometry.Rect{
    .{ .left = 0, .top = 0, .right = 1920, .bottom = 1080 },
    .{ .left = 1920, .top = 0, .right = 3840, .bottom = 1440 },
};

fn testRect(x: i32, y: i32) geometry.Rect {
    return .fromSized(.{ .left = x, .top = y, .width = TEST_WIDTH, .height = TEST_HEIGHT });
}

test "a saved position wins over the spawn row, and isn't scaled" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "Saved", 500, 600);
    const layout: Layout = .{ .config = &config, .names = &.{}, .desktop = TEST_BOUNDS };
    const position = layout.calculateThumbnailPosition("Saved", TEST_WIDTH, TEST_HEIGHT, 0, TEST_BOUNDS, 2.0);
    try testing.expectEqual(500, position.x);
    try testing.expectEqual(600, position.y);
}

test "the login-screen name never takes a saved position" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "EVE", 500, 600);
    const position = spawnAt(&config, &.{}, "EVE", 0, TEST_BOUNDS);
    try testing.expectEqual(10, position.x);
    try testing.expectEqual(10, position.y);
}

test "with saved positions not honored, a saved character spawns in the row" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "Saved", 500, 600);
    config.display.honor_saved_positions = false;
    const position = spawnAt(&config, &.{}, "Saved", 0, TEST_BOUNDS);
    try testing.expectEqual(10, position.x);
}

test "each unplaced thumbnail takes the next slot, skipping ones with saved positions" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "Saved", 500, 600);
    const names = [_][]const u8{ "First", "Saved", "Second" };
    const position = spawnAt(&config, &names, "Second", 2, TEST_BOUNDS);
    try testing.expectEqual(10 + TEST_WIDTH + 10, position.x);
    try testing.expectEqual(10, position.y);
}

test "the spawn row wraps once it runs out of width" {
    var config = try testConfig();
    defer config.deinit();
    const names = [_][]const u8{ "A", "B", "C", "D", "E" };
    const position = spawnAt(&config, &names, "E", 4, TEST_BOUNDS);
    try testing.expectEqual(10, position.x);
    try testing.expectEqual(10 + TEST_HEIGHT + 10, position.y);
}

test "a spawn spot past the screen's bottom is clamped back near it" {
    var config = try testConfig();
    defer config.deinit();
    const short: geometry.Rect = .{ .left = 0, .top = 0, .right = 1000, .bottom = 150 };
    const names = [_][]const u8{ "A", "B", "C", "D", "E" };
    const position = spawnAt(&config, &names, "E", 4, short);
    try testing.expectEqual(short.bottom - TEST_HEIGHT + 50, position.y);
}

test "the spawn row starts relative to the chosen monitor" {
    var config = try testConfig();
    defer config.deinit();
    const second_monitor: geometry.Rect = .{ .left = 1920, .top = 0, .right = 2920, .bottom = 800 };
    const position = spawnAt(&config, &.{}, "First", 0, second_monitor);
    try testing.expectEqual(1930, position.x);
    try testing.expectEqual(10, position.y);
}

test "a thumbnail that's grabbable on some monitor stays where it was saved" {
    try testing.expectEqual(null, pulledOnScreen(testRect(500, 500), &TEST_SCREENS));
    // Tucked past the right edge on purpose, with more than the grab square still showing.
    try testing.expectEqual(null, pulledOnScreen(testRect(3840 - 60, 100), &TEST_SCREENS));
    // Across the seam between the monitors.
    try testing.expectEqual(null, pulledOnScreen(testRect(1820, 100), &TEST_SCREENS));
}

test "a thumbnail on a monitor that's gone comes back onto the nearest one, as little moved as it can be" {
    const shown = pulledOnScreen(testRect(5000, 300), &TEST_SCREENS).?;
    try testing.expectEqual(3840 - TEST_WIDTH, shown.x);
    try testing.expectEqual(300, shown.y);
}

test "a sliver showing isn't enough to stay put" {
    const shown = pulledOnScreen(testRect(-TEST_WIDTH + 10, 300), &TEST_SCREENS).?;
    try testing.expectEqual(0, shown.x);
    try testing.expectEqual(300, shown.y);
}

test "a thumbnail in the gap below the shorter monitor goes onto the monitor nearest its centre" {
    const shown = pulledOnScreen(testRect(1000, 1200), &TEST_SCREENS).?;
    try testing.expectEqual(1000, shown.x);
    try testing.expectEqual(1080 - TEST_HEIGHT, shown.y);
}

test "with no monitors known, nothing is pulled back" {
    try testing.expectEqual(null, pulledOnScreen(testRect(5000, 300), &.{}));
}

test "a saved position off every monitor is shown on one, without changing what's saved" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "Saved", 5000, 300);
    var layout: Layout = .{ .config = &config, .names = &.{}, .desktop = TEST_BOUNDS };
    layout.screens.count = TEST_SCREENS.len;
    @memcpy(layout.screens.rects[0..TEST_SCREENS.len], &TEST_SCREENS);
    const position = layout.calculateThumbnailPosition("Saved", TEST_WIDTH, TEST_HEIGHT, 0, null, 1.0);
    try testing.expectEqual(3840 - TEST_WIDTH, position.x);
    try testing.expectEqual(5000, config.characterPosition("Saved").?.x);
}

test "a space off every monitor is shown on the nearest one, cut to fit" {
    const left_out: geometry.Rect = .fromSized(.{ .left = 9000, .top = 200, .width = 300, .height = 5000 });
    const shown = shownRegion(left_out, &TEST_SCREENS);
    const nearest = nearestScreen(left_out.center(), &TEST_SCREENS);
    try testing.expectEqual(nearest.right, shown.right);
    try testing.expectEqual(300, shown.width());
    try testing.expectEqual(nearest.top, shown.top);
    try testing.expectEqual(nearest.bottom, shown.bottom);

    const on_screen: geometry.Rect = .fromSized(.{ .left = 10, .top = 10, .width = 300, .height = 300 });
    try testing.expectEqual(on_screen, shownRegion(on_screen, &TEST_SCREENS));
}

test "two monitor lists are the same only with the same monitors at the same places" {
    var first: Screens = .{ .count = TEST_SCREENS.len };
    @memcpy(first.rects[0..TEST_SCREENS.len], &TEST_SCREENS);
    var second = first;
    try testing.expect(first.eql(&second));
    second.rects[1].right += 1;
    try testing.expect(!first.eql(&second));
    second = first;
    second.count = 1;
    try testing.expect(!first.eql(&second));
}
