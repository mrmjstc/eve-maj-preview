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

const scalePixels = geometry.scalePixels;
const dpiToScale = geometry.dpiToScale;
const slog = log.Scoped("layout");

/// How much of a thumbnail, across and down, some monitor must show at its saved place, else it's moved so it can be grabbed.
const GRAB_PIXELS = 50;

/// One active space's grid for a layout pass; sizes are physical pixels.
pub const SpaceCell = struct {
    region: geometry.Rect,
    grid: region_grid.Grid,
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

/// The slots new thumbnails line up in, left to right and then down; physical pixels.
const SpawnRow = struct {
    start: geometry.Point,
    /// Where the settings put the start, which may be off the screen.
    wanted: geometry.Point,
    size: geometry.Size,
    /// From one slot to the next, across and down.
    step: geometry.Size,
    column_count: i32,
    row_count: i32,
    /// The last row's top, pulled up so it isn't off the screen.
    lowest_top: i32,

    fn slotRect(self: *const SpawnRow, slot: i32) geometry.Rect {
        return .fromSized(.{
            .left = self.start.x + @mod(slot, self.column_count) * self.step.width,
            .top = @min(self.start.y + @divTrunc(slot, self.column_count) * self.step.height, self.lowest_top),
            .width = self.size.width,
            .height = self.size.height,
        });
    }

    /// The first slot none of `others` covers, or once they're all covered, the one covered least.
    fn freeSlot(self: *const SpawnRow, others: []const ?geometry.Rect) geometry.Rect {
        var least_covered = self.slotRect(0);
        var least_area = coveredArea(least_covered, others);
        var slot: i32 = 1;
        while (least_area > 0 and slot < self.column_count * self.row_count) : (slot += 1) {
            const rect = self.slotRect(slot);
            const area = coveredArea(rect, others);
            if (area >= least_area) continue;
            least_covered = rect;
            least_area = area;
        }
        return least_covered;
    }
};

/// Read-only view over what thumbnail placement depends on: config, the current thumbnails' names (for the spaces' counts), the desktop and its monitors.
pub const Layout = struct {
    config: *const config_mod.Config,
    /// Borrowed for the pass; one per thumbnail, in the set's order.
    names: []const []const u8,
    /// The spawn row's bounds when no monitor is configured: every monitor together, in physical pixels.
    desktop: geometry.Rect,
    /// The monitors a saved place is checked against; with none, it's used as it is.
    screens: Screens = .{},

    pub fn spaceCounts(self: *const Layout) spaces.SpaceCounts {
        var counts: spaces.SpaceCounts = @splat(0);
        for (self.names) |name| {
            if (spaces.spaceFor(self.config, name)) |space_index| counts[space_index] += 1;
        }
        return counts;
    }

    /// Every active space's grid, sized for `counts` cells; the same for every thumbnail in a pass, so compute it once.
    pub fn spaceCells(self: *const Layout, counts: *const spaces.SpaceCounts) SpaceCells {
        var cells: SpaceCells = @splat(null);
        for (spaces.listed(self.config), 0..) |*space, i| {
            const region = spaces.activeRect(space) orelse continue;
            const grid = region_grid.fittedGrid(region, counts[i], space.spacing, space.spacing, self.regionFitAspectRatio(), self.thumbnailSizeCap(region, space.limit_to_thumbnail_size));
            cells[i] = .{ .region = region, .grid = grid, .direction = space.direction, .spacing = space.spacing };
        }
        return cells;
    }

    /// A hand-placed thumbnail at its saved position, pulled onto a monitor if it's off them all; null if it has none, so it joins the spawn row.
    pub fn savedRect(self: *const Layout, character_name: []const u8, size: geometry.Size) ?geometry.Rect {
        // Absolute physical pixels (see saveThumbnailPosition), so scaling doesn't apply.
        const position = self.savedPosition(character_name) orelse return null;
        const saved: geometry.Rect = .fromSized(.{ .left = position.x, .top = position.y, .width = size.width, .height = size.height });
        // Not saved, so the place comes back once its monitor does.
        if (pulledOnScreen(saved, self.screens.slice())) |shown| {
            slog.info("Saved position of '{s}' ({}, {}) is off every monitor, showing it at ({}, {})", .{ character_name, position.x, position.y, shown.x, shown.y });
            return .fromSized(.{ .left = shown.x, .top = shown.y, .width = size.width, .height = size.height });
        }
        slog.debug("Using saved position for {s}: ({}, {})", .{ character_name, position.x, position.y });
        return saved;
    }

    /// The first slot of the spawn row that no other thumbnail covers, or once they're all covered, the one covered least.
    /// `others`: where the other thumbnails are; null for one that isn't placed yet.
    pub fn spawnRect(self: *const Layout, size: geometry.Size, others: []const ?geometry.Rect, monitor_bounds: ?geometry.Rect, scale: f32) geometry.Rect {
        const row = self.spawnRow(size, monitor_bounds, scale);
        if (!std.meta.eql(row.start, row.wanted)) slog.warn("New thumbnails would start off the screen at ({}, {}), starting them at ({}, {})", .{ row.wanted.x, row.wanted.y, row.start.x, row.start.y });
        const rect = row.freeSlot(others);
        slog.debug("Placing a thumbnail in the spawn row at ({}, {}), {} px of it covered", .{ rect.left, rect.top, coveredArea(rect, others) });
        return rect;
    }

    /// spawnRect for a picture, which would fill the log as it's drawn every frame.
    pub fn picturedSpawnRect(self: *const Layout, size: geometry.Size, others: []const ?geometry.Rect, monitor_bounds: ?geometry.Rect, scale: f32) geometry.Rect {
        return self.spawnRow(size, monitor_bounds, scale).freeSlot(others);
    }

    /// Always null for the generic "not logged in" name, which never has a saved position of its own.
    fn savedPosition(self: *const Layout, character_name: []const u8) ?config_mod.Position {
        if (scout.isGenericCharacterName(character_name) or !self.config.display.honor_saved_positions) return null;
        return self.config.characterPosition(character_name);
    }

    fn spawnRow(self: *const Layout, size: geometry.Size, monitor_bounds: ?geometry.Rect, scale: f32) SpawnRow {
        const display = &self.config.display;
        const bounds = monitor_bounds orelse self.desktop;
        // start_x and start_y are monitor-relative when a monitor is configured, absolute otherwise.
        const origin: geometry.Point = if (monitor_bounds) |monitor| monitor.topLeft() else .{ .x = 0, .y = 0 };
        const wanted: geometry.Point = .{ .x = origin.x + scalePixels(display.start_x, scale), .y = origin.y + scalePixels(display.start_y, scale) };

        // Keeps a thumbnail from spawning fully off-screen.
        const clamp_margin = 50;
        const reach = bounds.inset(-clamp_margin);
        const start: geometry.Point = .{ .x = startOnScreen(wanted.x, size.width, reach.left, reach.right), .y = startOnScreen(wanted.y, size.height, reach.top, reach.bottom) };

        const spacing = scalePixels(display.new_thumbnail_spacing, scale);
        const step: geometry.Size = .{ .width = @max(size.width + spacing, 1), .height = @max(size.height + spacing, 1) };
        const lowest_top = @max(reach.bottom - size.height, start.y);
        return .{
            .start = start,
            .wanted = wanted,
            .size = size,
            .step = step,
            .column_count = @max(@divTrunc(bounds.right - start.x, step.width), 1),
            .row_count = @divTrunc(lowest_top - start.y + step.height - 1, step.height) + 1,
            .lowest_top = lowest_top,
        };
    }

    /// Spaces always keep the configured thumbnail's shape.
    fn regionFitAspectRatio(self: *const Layout) f32 {
        return @as(f32, @floatFromInt(self.config.thumbnail.width)) / @as(f32, @floatFromInt(self.config.thumbnail.height));
    }

    /// In physical pixels, scaled for the space's own monitor rather than the app's; null unless `should_limit`.
    fn thumbnailSizeCap(self: *const Layout, region: geometry.Rect, should_limit: bool) ?geometry.Size {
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

/// One axis of a rect kept on a screen: `start` moved the least so `length` fits between `low` and `high`, or to `low` if it's longer.
fn startOnScreen(start: i32, length: i32, low: i32, high: i32) i32 {
    if (length >= high - low) return low;
    return std.math.clamp(start, low, high - length);
}

/// In pixels; where several of `others` overlap, each counts.
fn coveredArea(rect: geometry.Rect, others: []const ?geometry.Rect) i64 {
    var area: i64 = 0;
    for (others) |placed| {
        const covered = rect.clampTo(placed orelse continue);
        area += @as(i64, covered.width()) * covered.height();
    }
    return area;
}

const testing = std.testing;

/// Wide enough for four 200px thumbnails a row at the default 10px start and spacing.
const TEST_BOUNDS: geometry.Rect = .{ .left = 0, .top = 0, .right = 1000, .bottom = 800 };
/// Room for one whole row, and a second only once it's pulled up.
const SHORT_BOUNDS: geometry.Rect = .{ .left = 0, .top = 0, .right = 1000, .bottom = 150 };
const TEST_WIDTH = 200;
const TEST_HEIGHT = 100;
const TEST_SIZE: geometry.Size = .{ .width = TEST_WIDTH, .height = TEST_HEIGHT };

fn testConfig() !config_mod.Config {
    return .defaultsWithProfile(testing.allocator, "Test");
}

fn savePosition(config: *config_mod.Config, character_name: []const u8, x: i32, y: i32) !void {
    (try config.findOrCreateCharacter(character_name)).position = .{ .x = x, .y = y };
}

/// Where a new thumbnail goes on `bounds` with `others` open.
fn spawnAt(config: *const config_mod.Config, others: []const ?geometry.Rect, bounds: geometry.Rect) geometry.Rect {
    const layout: Layout = .{ .config = config, .names = &.{}, .desktop = bounds };
    return layout.spawnRect(TEST_SIZE, others, bounds, 1.0);
}

/// The spawn row's slot on TEST_BOUNDS, at the default start and spacing.
fn slotRect(column: i32, row: i32) geometry.Rect {
    return testRect(10 + column * (TEST_WIDTH + 10), 10 + row * (TEST_HEIGHT + 10));
}

/// Two monitors side by side, the second taller, leaving a gap below the first.
const TEST_SCREENS = [_]geometry.Rect{
    .{ .left = 0, .top = 0, .right = 1920, .bottom = 1080 },
    .{ .left = 1920, .top = 0, .right = 3840, .bottom = 1440 },
};

fn testRect(x: i32, y: i32) geometry.Rect {
    return .fromSized(.{ .left = x, .top = y, .width = TEST_WIDTH, .height = TEST_HEIGHT });
}

test "a saved position is used as it is" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "Saved", 500, 600);
    const layout: Layout = .{ .config = &config, .names = &.{}, .desktop = TEST_BOUNDS };
    try testing.expectEqual(testRect(500, 600), layout.savedRect("Saved", TEST_SIZE));
}

test "the login-screen name never takes a saved position" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "EVE", 500, 600);
    const layout: Layout = .{ .config = &config, .names = &.{}, .desktop = TEST_BOUNDS };
    try testing.expectEqual(null, layout.savedRect("EVE", TEST_SIZE));
}

test "with saved positions not honored, a saved character joins the row" {
    var config = try testConfig();
    defer config.deinit();
    try savePosition(&config, "Saved", 500, 600);
    config.display.honor_saved_positions = false;
    const layout: Layout = .{ .config = &config, .names = &.{}, .desktop = TEST_BOUNDS };
    try testing.expectEqual(null, layout.savedRect("Saved", TEST_SIZE));
}

test "a new thumbnail takes the slot a closed client left, not the one a later client still has" {
    var config = try testConfig();
    defer config.deinit();
    try testing.expectEqual(slotRect(0, 0), spawnAt(&config, &.{}, TEST_BOUNDS));
    try testing.expectEqual(slotRect(0, 0), spawnAt(&config, &.{slotRect(1, 0)}, TEST_BOUNDS));
    try testing.expectEqual(slotRect(1, 0), spawnAt(&config, &.{ slotRect(2, 0), slotRect(0, 0) }, TEST_BOUNDS));
}

test "the spawn row goes round a thumbnail of any size, wherever it was put" {
    var config = try testConfig();
    defer config.deinit();
    // Across the first two slots.
    try testing.expectEqual(slotRect(2, 0), spawnAt(&config, &.{testRect(150, 50)}, TEST_BOUNDS));
    const large: geometry.Rect = .fromSized(.{ .left = 10, .top = 10, .width = 830, .height = 150 });
    try testing.expectEqual(slotRect(0, 2), spawnAt(&config, &.{large}, TEST_BOUNDS));
}

test "placing every thumbnail again gives each a place of its own, clear of the saved ones" {
    var config = try testConfig();
    defer config.deinit();
    var places = [_]?geometry.Rect{ null, slotRect(1, 0), null, null, null };
    for (&places) |*place| {
        if (place.* == null) place.* = spawnAt(&config, &places, TEST_BOUNDS);
    }
    const expected = [_]?geometry.Rect{ slotRect(0, 0), slotRect(1, 0), slotRect(2, 0), slotRect(3, 0), slotRect(0, 1) };
    try testing.expectEqualSlices(?geometry.Rect, &expected, &places);
}

test "a spawn spot past the screen's bottom is pulled back near it" {
    var config = try testConfig();
    defer config.deinit();
    const first_row = [_]?geometry.Rect{ slotRect(0, 0), slotRect(1, 0), slotRect(2, 0), slotRect(3, 0) };
    try testing.expectEqual(testRect(10, SHORT_BOUNDS.bottom - TEST_HEIGHT + 50), spawnAt(&config, &first_row, SHORT_BOUNDS));
}

test "with every slot covered, new thumbnails still spread over them" {
    var config = try testConfig();
    defer config.deinit();
    var places: [10]?geometry.Rect = @splat(null);
    for (&places) |*place| place.* = spawnAt(&config, &places, SHORT_BOUNDS);
    try testing.expectEqual(slotRect(0, 0), places[8]);
    try testing.expectEqual(slotRect(1, 0), places[9]);
}

test "the spawn row starts relative to the chosen monitor" {
    var config = try testConfig();
    defer config.deinit();
    const second_monitor: geometry.Rect = .{ .left = 1920, .top = 0, .right = 2920, .bottom = 800 };
    try testing.expectEqual(testRect(1930, 10), spawnAt(&config, &.{}, second_monitor));
}

test "a spawn row set to start off the screen starts at its edge, with its slots still apart" {
    var config = try testConfig();
    defer config.deinit();
    config.display.start_x = -5000;
    const first = spawnAt(&config, &.{}, TEST_BOUNDS);
    try testing.expectEqual(testRect(-50, 10), first);
    try testing.expectEqual(testRect(-50 + TEST_WIDTH + 10, 10), spawnAt(&config, &.{first}, TEST_BOUNDS));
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
    try testing.expectEqual(testRect(3840 - TEST_WIDTH, 300), layout.savedRect("Saved", TEST_SIZE));
    try testing.expectEqual(5000, config.characterPosition("Saved").?.x);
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
