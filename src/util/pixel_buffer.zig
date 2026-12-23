//! Drawing rects, lines, circles, masks and text coverage in a raw 0xAARRGGBB pixel buffer; no I/O.
const std = @import("std");
const geometry = @import("geometry.zig");
const color_mod = @import("color.zig");

const Rect = geometry.Rect;

/// A Mask's steps to the pixel, which caps how deep it can tell apart at about 16 pixels.
const MASK_DEPTH_STEPS: f32 = 16;
/// Where fillMask paints a pixel half covered; fillHoles takes a pixel this deep or more as the shape's.
const EDGE_STEPS: f32 = MASK_DEPTH_STEPS / 2;
/// The squares fillHoles floods in, a sixteenth of the work of flooding pixels.
const HOLE_BLOCK = 4;

pub const Corner = enum { top_left, top_right, bottom_left, bottom_right };

/// Which of a box's corners fillCornersRounded rounds.
pub const Corners = std.EnumSet(Corner);

/// A `width` x `height` buffer of 0xAARRGGBB pixels, rows packed with no padding.
pub const Canvas = struct {
    /// Borrowed.
    pixels: [*]u32,
    width: usize,
    height: usize,
    /// Pixels to a unit, which every function here takes its positions and sizes in, so a larger scale draws the same picture finer.
    scale: u31 = 1,

    /// In units.
    pub fn size(self: Canvas) geometry.Size {
        return .{ .width = @intCast(self.width / self.scale), .height = @intCast(self.height / self.scale) };
    }

    /// For drawing at single pixels.
    pub fn byPixel(self: Canvas) Canvas {
        return .{ .pixels = self.pixels, .width = self.width, .height = self.height };
    }
};

/// A shape built up from discs and bands and then painted as one, so its overlaps don't darken as separate fills would.
pub const Mask = struct {
    allocator: std.mem.Allocator,
    /// By pixel, rows packed, how far in from half a pixel outside the edge in MASK_DEPTH_STEPS, 0 being outside; owned, freed in deinit.
    depth: []u8,
    width: usize,
    height: usize,
    /// The canvas's it's painted on.
    scale: u31 = 1,
    /// The rows touched, so clearing and painting skip the rest.
    top: usize,
    bottom: usize = 0,
    /// One past the rightmost pixel touched; 0 while empty.
    right: usize = 0,
    /// Each row's touched pixels, so shapes far apart don't have the gap between them scanned; owned, freed in deinit.
    row_spans: []RowSpan,

    pub fn init(allocator: std.mem.Allocator, width: usize, height: usize) !Mask {
        const depth = try allocator.alloc(u8, width * height);
        errdefer allocator.free(depth);
        @memset(depth, 0);
        const row_spans = try allocator.alloc(RowSpan, height);
        @memset(row_spans, RowSpan.empty);
        return .{ .allocator = allocator, .depth = depth, .width = width, .height = height, .top = height, .row_spans = row_spans };
    }

    pub fn deinit(self: *Mask) void {
        self.allocator.free(self.depth);
        self.allocator.free(self.row_spans);
    }

    /// Keeps the mask while it fits `canvas`, so a frame needn't make and zero a new one; returns it empty.
    pub fn ensureFits(mask: *?Mask, allocator: std.mem.Allocator, canvas: Canvas) !*Mask {
        if (mask.*) |*kept| {
            if (kept.width == canvas.width and kept.height == canvas.height and kept.scale == canvas.scale) {
                kept.clear();
                return kept;
            }
            kept.deinit();
            mask.* = null;
        }
        mask.* = try .init(allocator, canvas.width, canvas.height);
        mask.*.?.scale = canvas.scale;
        return &mask.*.?;
    }

    pub fn clear(self: *Mask) void {
        if (self.isEmpty()) return;
        for (self.top..self.bottom) |pixel_y| {
            const row = &self.row_spans[pixel_y];
            @memset(self.depth[pixel_y * self.width + row.start .. pixel_y * self.width + row.end], 0);
            row.* = .empty;
        }
        self.top = self.height;
        self.right = 0;
        self.bottom = 0;
    }

    /// An empty mask's bounds run backwards, so check this before looping over them.
    fn isEmpty(self: *const Mask) bool {
        return self.right == 0;
    }

    /// Anti-aliased as fillCircle, and clipped to the mask.
    pub fn addDisc(self: *Mask, center_x: i32, center_y: i32, radius: f32) void {
        self.addBand(center_x, center_y, center_x, center_y, radius);
    }

    /// Everything within `radius` of the line, measured to it so a straight side stays straight.
    pub fn addBand(self: *Mask, from_x: i32, from_y: i32, to_x: i32, to_y: i32, radius: f32) void {
        const line: BandLine = .{
            .start_x = middleOf(from_x, self.scale),
            .start_y = middleOf(from_y, self.scale),
            .delta_x = @floatFromInt((to_x - from_x) * self.scale),
            .delta_y = @floatFromInt((to_y - from_y) * self.scale),
        };
        const pixel_radius = radius * @as(f32, @floatFromInt(self.scale));
        const length_squared = line.delta_x * line.delta_x + line.delta_y * line.delta_y;
        const reach: i32 = @intFromFloat(@ceil(pixel_radius + 1));
        // From here out a pixel's depth is 0, so it needn't be measured.
        const outside_squared = (pixel_radius + 0.5) * (pixel_radius + 0.5);
        const first_y = @min(from_y, to_y) * self.scale - reach;
        const end_y = (@max(from_y, to_y) + 1) * self.scale + reach;

        for (clampedTo(first_y, self.height)..clampedTo(end_y, self.height)) |pixel_y| {
            const y: f32 = @floatFromInt(pixel_y);
            const span = self.rowSpan(line, y, reach);
            if (span.end <= span.start) continue;
            for (span.start..span.end) |pixel_x| {
                const depth = &self.depth[pixel_y * self.width + pixel_x];
                if (depth.* == 255) continue;
                const x: f32 = @floatFromInt(pixel_x);
                const along = if (length_squared == 0) 0 else std.math.clamp(((x - line.start_x) * line.delta_x + (y - line.start_y) * line.delta_y) / length_squared, 0, 1);
                const offset_x = x - (line.start_x + along * line.delta_x);
                const offset_y = y - (line.start_y + along * line.delta_y);
                const distance_squared = offset_x * offset_x + offset_y * offset_y;
                if (distance_squared >= outside_squared) continue;
                const steps = std.math.clamp((pixel_radius + 0.5 - @sqrt(distance_squared)) * MASK_DEPTH_STEPS, 0, 255);
                depth.* = @max(depth.*, @as(u8, @intFromFloat(steps)));
            }
            self.includeRow(pixel_y, span);
        }
    }

    /// Fills every gap the shape closes round, such as a ring of gates' middle; the shape's bands must be over 3 * HOLE_BLOCK pixels wide.
    pub fn fillHoles(self: *Mask, allocator: std.mem.Allocator) !void {
        if (self.isEmpty()) return;
        const grid: BlockGrid = .init(self);
        const reached = try allocator.alloc(bool, grid.columns * grid.rows);
        defer allocator.free(reached);
        @memset(reached, false);
        var pending: std.ArrayList(GridPoint) = .empty;
        defer pending.deinit(allocator);
        // The ring's corner is always outside, and the ring joins up all that is.
        reached[0] = true;
        try pending.append(allocator, .{ .column = 0, .row = 0 });
        while (pending.pop()) |block| {
            for (std.enums.values(Side)) |side| {
                const next = stepped(block, side, grid.columns, grid.rows) orelse continue;
                const index = next.row * grid.columns + next.column;
                if (reached[index] or grid.isInside(next)) continue;
                reached[index] = true;
                try pending.append(allocator, next);
            }
        }
        for (1..grid.rows - 1) |row| {
            for (1..grid.columns - 1) |column| {
                const hole: GridPoint = .{ .column = column, .row = row };
                if (reached[row * grid.columns + column] or grid.isInside(hole)) continue;
                self.fillBlock(&grid, hole);
                // The shape's soft edge toward the hole lies in the blocks round it.
                for (row - 1..row + 2) |near_row| {
                    for (column - 1..column + 2) |near_column| {
                        const near: GridPoint = .{ .column = near_column, .row = near_row };
                        if (grid.isInside(near)) self.fillBlock(&grid, near);
                    }
                }
            }
        }
    }

    fn fillBlock(self: *Mask, grid: *const BlockGrid, block: GridPoint) void {
        const left = (grid.left + @as(i32, @intCast(block.column))) * HOLE_BLOCK;
        const top = (grid.top + @as(i32, @intCast(block.row))) * HOLE_BLOCK;
        const span: RowSpan = .{ .start = clampedTo(left, self.width), .end = clampedTo(left + HOLE_BLOCK, self.width) };
        if (span.end <= span.start) return;
        for (clampedTo(top, self.height)..clampedTo(top + HOLE_BLOCK, self.height)) |pixel_y| {
            @memset(self.depth[pixel_y * self.width + span.start .. pixel_y * self.width + span.end], 255);
            self.includeRow(pixel_y, span);
        }
    }

    fn includeRow(self: *Mask, pixel_y: usize, span: RowSpan) void {
        const row = &self.row_spans[pixel_y];
        row.* = if (row.end == 0) span else .{ .start = @min(row.start, span.start), .end = @max(row.end, span.end) };
        self.top = @min(self.top, pixel_y);
        self.right = @max(self.right, span.end);
        self.bottom = @max(self.bottom, pixel_y + 1);
    }

    /// Which pixels of the row at `y` a band can touch, so a long diagonal doesn't measure its whole bounding box.
    fn rowSpan(self: *const Mask, line: BandLine, y: f32, reach: i32) RowSpan {
        const margin: f32 = @floatFromInt(reach);
        const first = if (line.delta_y == 0) 0 else std.math.clamp((y - margin - line.start_y) / line.delta_y, 0, 1);
        const last = if (line.delta_y == 0) 1 else std.math.clamp((y + margin - line.start_y) / line.delta_y, 0, 1);
        const first_x = line.start_x + first * line.delta_x;
        const last_x = line.start_x + last * line.delta_x;
        return .{
            .start = clampedTo(@intFromFloat(@floor(@min(first_x, last_x)) - margin), self.width),
            .end = clampedTo(@intFromFloat(@ceil(@max(first_x, last_x)) + margin + 1), self.width),
        };
    }
};

/// The line down a band's middle.
const BandLine = struct { start_x: f32, start_y: f32, delta_x: f32, delta_y: f32 };

/// A step from one block of a BlockGrid to the next.
const Side = enum { top, right, bottom, left };

/// A block of a BlockGrid, counted from its corner.
const GridPoint = struct { column: usize, row: usize };

/// A mask's touched pixels in HOLE_BLOCK squares, and a ring of untouched ones round them, so all that's outside the shape joins up.
const BlockGrid = struct {
    /// Borrowed.
    mask: *const Mask,
    /// The ring's column and row, in blocks from the mask's corner; -1 where the shape reaches its side.
    left: i32,
    top: i32,
    /// Across and down, the ring included.
    columns: usize,
    rows: usize,

    /// `mask` must not be empty.
    fn init(mask: *const Mask) BlockGrid {
        var leftmost = mask.right;
        for (mask.row_spans[mask.top..mask.bottom]) |row| {
            if (row.end > 0) leftmost = @min(leftmost, row.start);
        }
        const first_column = leftmost / HOLE_BLOCK;
        const first_row = mask.top / HOLE_BLOCK;
        return .{
            .mask = mask,
            .left = @as(i32, @intCast(first_column)) - 1,
            .top = @as(i32, @intCast(first_row)) - 1,
            .columns = (mask.right - 1) / HOLE_BLOCK - first_column + 3,
            .rows = (mask.bottom - 1) / HOLE_BLOCK - first_row + 3,
        };
    }

    /// By the pixel at its middle; off the mask is outside.
    fn isInside(self: *const BlockGrid, block: GridPoint) bool {
        const x = (self.left + @as(i32, @intCast(block.column))) * HOLE_BLOCK + HOLE_BLOCK / 2;
        const y = (self.top + @as(i32, @intCast(block.row))) * HOLE_BLOCK + HOLE_BLOCK / 2;
        if (x < 0 or y < 0 or x >= @as(i32, @intCast(self.mask.width)) or y >= @as(i32, @intCast(self.mask.height))) return false;
        return @as(f32, @floatFromInt(self.mask.depth[@as(usize, @intCast(y)) * self.mask.width + @as(usize, @intCast(x))])) >= EDGE_STEPS;
    }
};

/// Pixels `start` up to `end` of a row.
const RowSpan = struct {
    start: usize,
    end: usize,

    const empty: RowSpan = .{ .start = 0, .end = 0 };
};

/// A rect's part inside a pixel buffer, and how thick its outline can be.
const ClippedRect = struct {
    left: usize,
    top: usize,
    right: usize,
    bottom: usize,
    thickness: usize,

    fn width(self: ClippedRect) usize {
        return self.right - self.left;
    }

    fn height(self: ClippedRect) usize {
        return self.bottom - self.top;
    }
};

/// A box's part inside a pixel buffer, as pixel indices.
const ClippedBox = struct {
    left: usize,
    top: usize,
    right: usize,
    bottom: usize,

    fn width(self: ClippedBox) usize {
        return self.right - self.left;
    }

    fn height(self: ClippedBox) usize {
        return self.bottom - self.top;
    }
};

/// No-ops if the rect would overrun the buffer's row width or its height.
pub fn fillRect(canvas: Canvas, x: usize, y: usize, rect_width: usize, rect_height: usize, argb: u32) void {
    const width = canvas.width;
    const start_x = x * canvas.scale;
    const end_y = (y + rect_height) * canvas.scale;
    const end_x = (x + rect_width) * canvas.scale;
    if (end_x > width or end_y > canvas.height) return;
    for (y * canvas.scale..end_y) |pixel_y| {
        @memset(canvas.pixels[pixel_y * width + start_x .. pixel_y * width + end_x], argb);
    }
}

/// Clipped to the canvas; an empty box draws nothing.
pub fn fillBox(canvas: Canvas, box: Rect, argb: u32) void {
    const clipped = clippedBox(canvas, box.scaledUp(canvas.scale)) orelse return;
    fillRect(canvas.byPixel(), clipped.left, clipped.top, clipped.width(), clipped.height(), argb);
}

/// Corners anti-aliased as fillCircle; clipped to the canvas, keeping the corners that fall on it.
pub fn fillRoundedBox(canvas: Canvas, box: Rect, radius: usize, argb: u32) void {
    fillRoundedBoxWith(canvas.byPixel(), box.scaledUp(canvas.scale), radius * canvas.scale, .full, argb, argb);
}

/// Like fillRoundedBox, rounding only `corners`, for a translucent `argb` over a premultiplied canvas.
pub fn fillCornersRounded(canvas: Canvas, box: Rect, radius: usize, corners: Corners, argb: u32) void {
    fillRoundedBoxWith(canvas.byPixel(), box.scaledUp(canvas.scale), radius * canvas.scale, corners, color_mod.premultiplyAlpha(argb), argb);
}

/// A rect starting off the canvas is moved onto its edge, not clipped.
pub fn drawRectOutline(canvas: Canvas, x: i32, y: i32, rect_width: usize, rect_height: usize, thickness: usize, color: u32) void {
    const clipped = clipToCanvas(canvas, x, y, rect_width, rect_height, thickness) orelse return;
    const line = clipped.thickness;
    const by_pixel = canvas.byPixel();
    fillRect(by_pixel, clipped.left, clipped.top, clipped.width(), line, color);
    fillRect(by_pixel, clipped.left, clipped.bottom - line, clipped.width(), line, color);
    fillRect(by_pixel, clipped.left, clipped.top, line, clipped.height(), color);
    fillRect(by_pixel, clipped.right - line, clipped.top, line, clipped.height(), color);
}

/// Like drawRectOutline, in dashes `dash` long with gaps as long, each side starting from its top or left corner.
pub fn drawDashedRectOutline(canvas: Canvas, x: i32, y: i32, rect_width: usize, rect_height: usize, thickness: usize, dash: usize, color: u32) void {
    if (dash == 0) return;
    const clipped = clipToCanvas(canvas, x, y, rect_width, rect_height, thickness) orelse return;
    const line = clipped.thickness;
    const by_pixel = canvas.byPixel();
    const pixel_dash = dash * canvas.scale;
    var pixel_x = clipped.left;
    while (pixel_x < clipped.right) : (pixel_x += 2 * pixel_dash) {
        const run = @min(pixel_dash, clipped.right - pixel_x);
        fillRect(by_pixel, pixel_x, clipped.top, run, line, color);
        fillRect(by_pixel, pixel_x, clipped.bottom - line, run, line, color);
    }
    var pixel_y = clipped.top;
    while (pixel_y < clipped.bottom) : (pixel_y += 2 * pixel_dash) {
        const run = @min(pixel_dash, clipped.bottom - pixel_y);
        fillRect(by_pixel, clipped.left, pixel_y, line, run, color);
        fillRect(by_pixel, clipped.right - line, pixel_y, line, run, color);
    }
}

/// A border one unit wide round the whole canvas with `radius` rounded, anti-aliased corners; outside them the desktop shows through.
pub fn drawRoundedFrame(canvas: Canvas, radius: usize, argb: u32) void {
    const pixels = canvas.pixels;
    const width = canvas.width;
    const height = canvas.height;
    const line: usize = canvas.scale;
    const pixel_radius = radius * canvas.scale;
    const corner = if (width < 2 * pixel_radius or height < 2 * pixel_radius) 0 else pixel_radius;
    const by_pixel = canvas.byPixel();
    fillRect(by_pixel, corner, 0, width - 2 * corner, line, argb);
    fillRect(by_pixel, corner, height - line, width - 2 * corner, line, argb);
    fillRect(by_pixel, 0, corner, line, height - 2 * corner, argb);
    fillRect(by_pixel, width - line, corner, line, height - 2 * corner, argb);
    if (corner == 0) return;

    const arc_radius: f32 = @floatFromInt(corner);
    const inner_radius: f32 = @floatFromInt(corner - line);
    for (0..corner) |row| {
        for (0..corner) |column| {
            // From the corner arc's centre to this pixel's centre.
            const offset_x = arc_radius - @as(f32, @floatFromInt(column)) - 0.5;
            const offset_y = arc_radius - @as(f32, @floatFromInt(row)) - 0.5;
            const distance = @sqrt(offset_x * offset_x + offset_y * offset_y);
            const inside_frame = std.math.clamp(arc_radius + 0.5 - distance, 0, 1);
            const inside_border = std.math.clamp(inner_radius + 0.5 - distance, 0, 1);
            for ([_]usize{ row * width + column, row * width + width - 1 - column, (height - 1 - row) * width + column, (height - 1 - row) * width + width - 1 - column }) |index| {
                pixels[index] = framedPixel(pixels[index], argb, inside_border, inside_frame - inside_border);
            }
        }
    }
}

/// The pixels at each end of a `radius` corner's `row`, counted from the edge, whose centres fall outside its arc.
pub fn cornerRowInset(radius: usize, row: usize) usize {
    if (row >= radius) return 0;
    const arc_radius: f32 = @floatFromInt(radius);
    const offset_y = arc_radius - @as(f32, @floatFromInt(row)) - 0.5;
    const half_width = @sqrt(arc_radius * arc_radius - offset_y * offset_y);
    return @intFromFloat(@max(0, @ceil(arc_radius - 0.5 - half_width)));
}

/// Anti-aliased, and clipped to the canvas; only the stretch over it is walked, as a zoomed map runs gates far off it.
pub fn drawLine(canvas: Canvas, from_x: i32, from_y: i32, to_x: i32, to_y: i32, argb: u32) void {
    drawLineExact(canvas, @floatFromInt(from_x), @floatFromInt(from_y), @floatFromInt(to_x), @floatFromInt(to_y), argb);
}

/// drawLine between sub-pixel ends, so short pieces of a curve keep its slope.
pub fn drawLineExact(canvas: Canvas, from_x: f32, from_y: f32, to_x: f32, to_y: f32, argb: u32) void {
    const scale: f32 = @floatFromInt(canvas.scale);
    // From the middle of an end's unit to its first and last pixels.
    const overhang = (scale - 1) / 2;
    const is_steep = @abs(to_y - from_y) > @abs(to_x - from_x);
    // Along the line, the middles of its ends; across it, its first pixel of the `scale` it's wide.
    var start_major = (if (is_steep) from_y else from_x) * scale + overhang;
    var start_minor = (if (is_steep) from_x else from_y) * scale;
    var end_major = (if (is_steep) to_y else to_x) * scale + overhang;
    var end_minor = (if (is_steep) to_x else to_y) * scale;
    if (start_major > end_major) {
        std.mem.swap(f32, &start_major, &end_major);
        std.mem.swap(f32, &start_minor, &end_minor);
    }
    const major_limit: f32 = @floatFromInt(if (is_steep) canvas.height else canvas.width);
    const minor_limit: f32 = @floatFromInt(if (is_steep) canvas.width else canvas.height);
    // Each step also touches the pixel after its own, so a line one short of the edge still shows.
    if (@max(start_minor, end_minor) < -scale or @min(start_minor, end_minor) >= minor_limit) return;
    if (end_major + overhang < 0 or start_major - overhang >= major_limit) return;

    const length = end_major - start_major;
    const gradient: f32 = if (length == 0) 0 else (end_minor - start_minor) / length;
    var major: i32 = @intFromFloat(@max(@ceil(start_major - overhang), 0));
    const last_major: i32 = @intFromFloat(@min(@floor(end_major + overhang), major_limit - 1));
    while (major <= last_major) : (major += 1) {
        const minor = start_minor + gradient * (@as(f32, @floatFromInt(major)) - start_major);
        const floor = @floor(minor);
        const fraction = minor - floor;
        const first: i32 = @intFromFloat(floor);
        const last = first + canvas.scale;
        var across = first;
        while (across <= last) : (across += 1) {
            const coverage = if (across == first) 1 - fraction else if (across == last) fraction else 1;
            blendPixel(canvas, if (is_steep) across else major, if (is_steep) major else across, argb, coverage);
        }
    }
}

/// Anti-aliased, and clipped to the canvas. `argb`'s alpha fades the whole disc.
pub fn fillCircle(canvas: Canvas, center_x: i32, center_y: i32, radius: f32, argb: u32) void {
    drawRing(canvas, center_x, center_y, radius, radius + 1, argb);
}

/// A band `thickness` wide inside `radius`, anti-aliased as fillCircle.
pub fn drawRing(canvas: Canvas, center_x: i32, center_y: i32, radius: f32, thickness: f32, argb: u32) void {
    const scale: f32 = @floatFromInt(canvas.scale);
    const middle_x = middleOf(center_x, canvas.scale);
    const middle_y = middleOf(center_y, canvas.scale);
    const outer_radius = radius * scale;
    const inner_radius = (radius - thickness) * scale;
    const reach: i32 = @intFromFloat(@ceil(outer_radius + 1));
    const end_x = clampedTo((center_x + 1) * canvas.scale + reach, canvas.width);
    const end_y = clampedTo((center_y + 1) * canvas.scale + reach, canvas.height);
    for (clampedTo(center_y * canvas.scale - reach, canvas.height)..end_y) |pixel_y| {
        const offset_y = @as(f32, @floatFromInt(pixel_y)) - middle_y;
        for (clampedTo(center_x * canvas.scale - reach, canvas.width)..end_x) |pixel_x| {
            const offset_x = @as(f32, @floatFromInt(pixel_x)) - middle_x;
            const distance = @sqrt(offset_x * offset_x + offset_y * offset_y);
            const outer = std.math.clamp(outer_radius + 0.5 - distance, 0, 1);
            const inner = std.math.clamp(distance - inner_radius + 0.5, 0, 1);
            blendPixel(canvas, @intCast(pixel_x), @intCast(pixel_y), argb, outer * inner);
        }
    }
}

/// `mask` must fit the canvas.
pub fn fillMask(canvas: Canvas, mask: *const Mask, argb: u32) void {
    if (mask.isEmpty()) return;
    for (mask.top..mask.bottom) |pixel_y| {
        const row = mask.row_spans[pixel_y];
        for (row.start..row.end) |pixel_x| {
            const steps = mask.depth[pixel_y * mask.width + pixel_x];
            if (steps == 0) continue;
            const depth: f32 = @as(f32, @floatFromInt(steps)) / MASK_DEPTH_STEPS;
            blendPixel(canvas, @intCast(pixel_x), @intCast(pixel_y), argb, @min(depth, 1));
        }
    }
}

/// A band `thickness` wide inside the shape's edge, anti-aliased both sides, not drawn where the canvas cuts it off; `mask` must fit the canvas.
pub fn outlineMask(canvas: Canvas, mask: *const Mask, thickness: f32, argb: u32) void {
    if (mask.isEmpty()) return;
    const pixel_thickness = thickness * @as(f32, @floatFromInt(canvas.scale));
    for (mask.top..mask.bottom) |pixel_y| {
        const row = mask.row_spans[pixel_y];
        for (row.start..row.end) |pixel_x| {
            const steps = mask.depth[pixel_y * mask.width + pixel_x];
            if (steps == 0) continue;
            const depth: f32 = @as(f32, @floatFromInt(steps)) / MASK_DEPTH_STEPS;
            const band = @min(depth, 1) * std.math.clamp(pixel_thickness + 1 - depth, 0, 1);
            if (band > 0) blendPixel(canvas, @intCast(pixel_x), @intCast(pixel_y), argb, band);
        }
    }
}

/// Diagonal stripes every `spacing`, through `origin` so they move with what's under them; `mask` must fit the canvas.
pub fn hatchMask(canvas: Canvas, mask: *const Mask, spacing: usize, stripe_width: usize, origin: geometry.Point, argb: u32) void {
    if (mask.isEmpty() or spacing == 0) return;
    const period_pixels: i32 = @intCast(spacing * canvas.scale);
    const stripe_pixels: i32 = @intCast(stripe_width * canvas.scale);
    for (mask.top..mask.bottom) |pixel_y| {
        const row = mask.row_spans[pixel_y];
        for (row.start..row.end) |pixel_x| {
            const steps = mask.depth[pixel_y * mask.width + pixel_x];
            if (steps == 0) continue;
            const diagonal = @as(i32, @intCast(pixel_x + pixel_y)) - (origin.x + origin.y) * canvas.scale;
            if (@mod(diagonal, period_pixels) >= stripe_pixels) continue;
            const depth: f32 = @as(f32, @floatFromInt(steps)) / MASK_DEPTH_STEPS;
            blendPixel(canvas, @intCast(pixel_x), @intCast(pixel_y), argb, @min(depth, 1));
        }
    }
}

/// `coverage` is pixels, rows `width` wide of 0 for none up to 255 for all of `argb`, its corner at `left` and `top`; clipped to the canvas.
pub fn fillCoverage(canvas: Canvas, left: i32, top: i32, coverage: []const u8, width: i32, argb: u32) void {
    for (coverage, 0..) |value, index| {
        if (value == 0) continue;
        const offset: i32 = @intCast(index);
        blendPixel(canvas, left * canvas.scale + @mod(offset, width), top * canvas.scale + @divTrunc(offset, width), argb, @as(f32, @floatFromInt(value)) / 255);
    }
}

/// `pixels` is straight 0xAARRGGBB in rows `width` wide, its corner at `left` and `top`; clipped to the canvas.
pub fn blendImage(canvas: Canvas, left: i32, top: i32, pixels: []const u32, width: i32) void {
    for (pixels, 0..) |pixel, index| {
        const offset: i32 = @intCast(index);
        blendPixel(canvas, left * canvas.scale + @mod(offset, width), top * canvas.scale + @divTrunc(offset, width), pixel, 1);
    }
}

/// What four copies of `coverage` cover together, each shifted `reach` pixels in a different direction; `halo` is `coverage`'s size, rows `width` wide.
pub fn haloCoverage(coverage: []const u8, width: usize, reach: usize, halo: []u8) void {
    const height = coverage.len / width;
    for (0..height) |y| {
        for (0..width) |x| {
            var uncovered: u32 = 255;
            if (x >= reach) uncovered = stillUncovered(uncovered, coverage[y * width + x - reach]);
            if (x + reach < width) uncovered = stillUncovered(uncovered, coverage[y * width + x + reach]);
            if (y >= reach) uncovered = stillUncovered(uncovered, coverage[(y - reach) * width + x]);
            if (y + reach < height) uncovered = stillUncovered(uncovered, coverage[(y + reach) * width + x]);
            halo[y * width + x] = @intCast(255 - uncovered);
        }
    }
}

fn stillUncovered(uncovered: u32, coverage: u8) u32 {
    return (uncovered * (255 - coverage) + 127) / 255;
}

/// `canvas` must have a scale of 1.
/// `fill_argb`: whole pixels.
/// `edge_argb`: blended into the arcs' partly covered pixels.
fn fillRoundedBoxWith(canvas: Canvas, box: Rect, radius: usize, corners: Corners, fill_argb: u32, edge_argb: u32) void {
    if (box.width() <= 0 or box.height() <= 0) return;
    const box_width: usize = @intCast(box.width());
    const box_height: usize = @intCast(box.height());
    const corner_radius = @min(radius, @min(box_width, box_height) / 2);
    const corner: i32 = @intCast(corner_radius);
    const arc_radius: f32 = @floatFromInt(corner_radius);
    for (0..box_height) |row| {
        const y = box.top + @as(i32, @intCast(row));
        if (y < 0) continue;
        if (y >= canvas.height) break;
        const from_edge = @min(row, box_height - 1 - row);
        const is_top = row == from_edge;
        const rounds_left = from_edge < corner_radius and corners.contains(if (is_top) .top_left else .bottom_left);
        const rounds_right = from_edge < corner_radius and corners.contains(if (is_top) .top_right else .bottom_right);
        fillBox(canvas, .{
            .left = box.left + (if (rounds_left) corner else 0),
            .top = y,
            .right = box.right - (if (rounds_right) corner else 0),
            .bottom = y + 1,
        }, fill_argb);
        if (!rounds_left and !rounds_right) continue;
        const offset_y = arc_radius - @as(f32, @floatFromInt(from_edge)) - 0.5;
        for (0..corner_radius) |column| {
            // From the corner arc's centre to this pixel's centre.
            const offset_x = arc_radius - @as(f32, @floatFromInt(column)) - 0.5;
            const coverage = std.math.clamp(arc_radius + 0.5 - @sqrt(offset_x * offset_x + offset_y * offset_y), 0, 1);
            const column_offset: i32 = @intCast(column);
            if (rounds_left) blendPixel(canvas, box.left + column_offset, y, edge_argb, coverage);
            if (rounds_right) blendPixel(canvas, box.right - 1 - column_offset, y, edge_argb, coverage);
        }
    }
}

/// At a pixel, whatever the scale, and over a premultiplied one, so it suits a transparent overlay as well as an opaque canvas; `coverage` is 0 to 1, on top of `argb`'s own alpha.
fn blendPixel(canvas: Canvas, x: i32, y: i32, argb: u32, coverage: f32) void {
    if (x < 0 or y < 0) return;
    const pixel_x: usize = @intCast(x);
    const pixel_y: usize = @intCast(y);
    if (pixel_x >= canvas.width or pixel_y >= canvas.height) return;
    // In 255ths from here, as whole numbers blend faster than floats; +127 rounds each division.
    const alpha: u32 = @intFromFloat(@round(std.math.clamp(coverage, 0, 1) * @as(f32, @floatFromInt(argb >> 24))));
    if (alpha == 0) return;

    const pixel = &canvas.pixels[pixel_y * canvas.width + pixel_x];
    const under_alpha = pixel.* >> 24;
    var blended: u32 = (under_alpha + ((255 - under_alpha) * alpha + 127) / 255) << 24;
    for ([_]u5{ 16, 8, 0 }) |shift| {
        const over = (argb >> shift) & 0xFF;
        const under = (pixel.* >> shift) & 0xFF;
        blended |= ((over * alpha + under * (255 - alpha) + 127) / 255) << shift;
    }
    pixel.* = blended;
}

/// `content` and `border` premultiplied, weighted by how much of the pixel each covers; the rest is clear.
fn framedPixel(content: u32, border: u32, content_weight: f32, border_weight: f32) u32 {
    var out: u32 = 0;
    for ([_]u5{ 24, 16, 8, 0 }) |shift| {
        const content_channel: f32 = @floatFromInt((content >> shift) & 0xFF);
        const border_channel: f32 = @floatFromInt((border >> shift) & 0xFF);
        const channel: u32 = @intFromFloat(@round(std.math.clamp(content_channel * content_weight + border_channel * border_weight, 0, 255)));
        out |= channel << shift;
    }
    return out;
}

/// The next of `columns` x `rows` over to `side`; null past them.
fn stepped(from: GridPoint, side: Side, columns: usize, rows: usize) ?GridPoint {
    return switch (side) {
        .top => if (from.row == 0) null else .{ .column = from.column, .row = from.row - 1 },
        .bottom => if (from.row + 1 >= rows) null else .{ .column = from.column, .row = from.row + 1 },
        .left => if (from.column == 0) null else .{ .column = from.column - 1, .row = from.row },
        .right => if (from.column + 1 >= columns) null else .{ .column = from.column + 1, .row = from.row },
    };
}

/// The pixel position of the middle of a unit's pixels.
fn middleOf(unit: i32, scale: u31) f32 {
    return @as(f32, @floatFromInt(unit * scale)) + @as(f32, @floatFromInt(scale - 1)) / 2;
}

fn clampedTo(value: i32, limit: usize) usize {
    return @intCast(std.math.clamp(value, 0, @as(i32, @intCast(limit))));
}

/// `box` in pixels; null when nothing of it is inside the canvas.
fn clippedBox(canvas: Canvas, box: Rect) ?ClippedBox {
    const left = @max(box.left, 0);
    const top = @max(box.top, 0);
    const right = @min(box.right, @as(i32, @intCast(canvas.width)));
    const bottom = @min(box.bottom, @as(i32, @intCast(canvas.height)));
    if (right <= left or bottom <= top) return null;
    return .{ .left = @intCast(left), .top = @intCast(top), .right = @intCast(right), .bottom = @intCast(bottom) };
}

/// In pixels; null when nothing of the rect is inside the canvas.
fn clipToCanvas(canvas: Canvas, x: i32, y: i32, rect_width: usize, rect_height: usize, thickness: usize) ?ClippedRect {
    const left: usize = @intCast(std.math.clamp(x * canvas.scale, 0, @as(i32, @intCast(canvas.width))));
    const top: usize = @intCast(std.math.clamp(y * canvas.scale, 0, @as(i32, @intCast(canvas.height))));
    const right = @min(canvas.width, left + rect_width * canvas.scale);
    const bottom = @min(canvas.height, top + rect_height * canvas.scale);
    if (right <= left or bottom <= top) return null;
    return .{ .left = left, .top = top, .right = right, .bottom = bottom, .thickness = @min(thickness * canvas.scale, @min(right - left, bottom - top)) };
}

const testing = std.testing;

test "fillRect fills only its rect and skips one that would overrun" {
    var buffer: [4 * 3]u32 = @splat(0);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 4, .height = 3 };
    fillRect(canvas, 1, 1, 2, 1, 7);
    try testing.expectEqualSlices(u32, &.{ 0, 0, 0, 0, 0, 7, 7, 0, 0, 0, 0, 0 }, &buffer);
    fillRect(canvas, 3, 0, 2, 1, 9);
    try testing.expectEqual(0, buffer[3]);
}

test "fillCoverage paints by coverage and clips what falls off the canvas" {
    var buffer: [3 * 2]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 3, .height = 2 };
    fillCoverage(canvas, 1, 0, &.{ 255, 0, 0, 255 }, 2, 0xFFFFFFFF);
    try testing.expectEqualSlices(u32, &.{ 0xFF000000, 0xFFFFFFFF, 0xFF000000, 0xFF000000, 0xFF000000, 0xFFFFFFFF }, &buffer);
    fillCoverage(canvas, 2, 1, &.{ 0, 255 }, 2, 0xFFFF0000);
    try testing.expectEqual(0xFFFFFFFF, buffer[5]);
}

test "blendImage blends each pixel by its own alpha and clips what falls off the canvas" {
    var buffer: [2 * 2]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 2, .height = 2 };
    blendImage(canvas, 1, 0, &.{ 0xFFFFFFFF, 0xFFFF0000, 0x80FFFFFF, 0x00FFFFFF }, 2);
    try testing.expectEqualSlices(u32, &.{ 0xFF000000, 0xFFFFFFFF, 0xFF000000, 0xFF808080 }, &buffer);
}

test "a halo covers a pixel's four neighbours but not the pixel or its corners" {
    var coverage: [3 * 3]u8 = @splat(0);
    coverage[4] = 255;
    var halo: [3 * 3]u8 = undefined;
    haloCoverage(&coverage, 3, 1, &halo);
    try testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255, 0, 255, 0, 255, 0 }, &halo);
}

test "halo copies overlapping a pixel cover it as draws stacked on one another do" {
    const coverage = [_]u8{ 128, 0, 128 };
    var halo: [3]u8 = undefined;
    haloCoverage(&coverage, 3, 1, &halo);
    try testing.expectEqual(192, halo[1]);
}

test "fillBox clips a box hanging off each edge to the part on the canvas" {
    var buffer: [4 * 3]u32 = @splat(0);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 4, .height = 3 };
    fillBox(canvas, .{ .left = -2, .top = -5, .right = 1, .bottom = 1 }, 1);
    fillBox(canvas, .{ .left = 3, .top = 2, .right = 9, .bottom = 9 }, 2);
    try testing.expectEqualSlices(u32, &.{ 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2 }, &buffer);
}

test "fillBox draws nothing for a box off the canvas, empty or inside out" {
    var buffer: [4 * 3]u32 = @splat(0);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 4, .height = 3 };
    fillBox(canvas, .{ .left = -4, .top = 0, .right = 0, .bottom = 3 }, 1);
    fillBox(canvas, .{ .left = 0, .top = 3, .right = 4, .bottom = 6 }, 1);
    fillBox(canvas, .{ .left = 2, .top = 1, .right = 2, .bottom = 2 }, 1);
    fillBox(canvas, .{ .left = 3, .top = 2, .right = 1, .bottom = 0 }, 1);
    for (buffer) |pixel| try testing.expectEqual(0, pixel);
}

test "fillRoundedBox softens its corners alike and fills its middle" {
    var buffer: [6 * 6]u32 = @splat(0xFF000000);
    fillRoundedBox(.{ .pixels = &buffer, .width = 6, .height = 6 }, .{ .left = 0, .top = 0, .right = 6, .bottom = 6 }, 3, 0xFFFFFFFF);
    try testing.expectEqual(0xFF000000, buffer[0]);
    try testing.expect(buffer[1] != 0xFF000000 and buffer[1] != 0xFFFFFFFF);
    try testing.expectEqual(buffer[1], buffer[4]);
    try testing.expectEqual(buffer[1], buffer[5 * 6 + 1]);
    try testing.expectEqual(0xFFFFFFFF, buffer[3 * 6 + 3]);
}

test "fillRoundedBox clipped at the canvas keeps the corners left on it" {
    var whole: [6 * 6]u32 = @splat(0xFF000000);
    fillRoundedBox(.{ .pixels = &whole, .width = 6, .height = 6 }, .{ .left = 0, .top = 0, .right = 6, .bottom = 6 }, 3, 0xFFFFFFFF);
    // The same box three pixels left and up, so only its bottom-right quarter lands.
    var clipped: [3 * 3]u32 = @splat(0xFF000000);
    fillRoundedBox(.{ .pixels = &clipped, .width = 3, .height = 3 }, .{ .left = -3, .top = -3, .right = 3, .bottom = 3 }, 3, 0xFFFFFFFF);
    for (0..3) |y| {
        try testing.expectEqualSlices(u32, whole[(y + 3) * 6 + 3 .. (y + 3) * 6 + 6], clipped[y * 3 .. y * 3 + 3]);
    }
}

test "fillCornersRounded rounds only the corners asked for" {
    var buffer: [6 * 6]u32 = @splat(0);
    fillCornersRounded(.{ .pixels = &buffer, .width = 6, .height = 6 }, .{ .left = 0, .top = 0, .right = 6, .bottom = 6 }, 3, .initOne(.bottom_right), 0xFFFFFFFF);
    try testing.expectEqual(0xFFFFFFFF, buffer[0]);
    try testing.expectEqual(0xFFFFFFFF, buffer[5]);
    try testing.expectEqual(0xFFFFFFFF, buffer[5 * 6]);
    try testing.expectEqual(0, buffer[5 * 6 + 5]);
}

test "fillCornersRounded fills a translucent colour premultiplied, as GDI's layered windows expect" {
    var buffer: [4 * 4]u32 = @splat(0);
    fillCornersRounded(.{ .pixels = &buffer, .width = 4, .height = 4 }, .{ .left = 0, .top = 0, .right = 4, .bottom = 4 }, 1, .full, 0x80FFFFFF);
    try testing.expectEqual(0x80808080, buffer[1 * 4 + 1]);
}

test "drawRectOutline moves a rect starting off the buffer onto its edge" {
    var buffer: [4 * 4]u32 = @splat(0);
    drawRectOutline(.{ .pixels = &buffer, .width = 4, .height = 4 }, -1, -1, 3, 3, 1, 5);
    try testing.expectEqualSlices(u32, &.{ 5, 5, 5, 0, 5, 0, 5, 0, 5, 5, 5, 0, 0, 0, 0, 0 }, &buffer);
}

test "drawLine lands exactly on a straight run and stays inside the canvas" {
    var buffer: [4 * 3]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 4, .height = 3 };
    drawLine(canvas, -2, 1, 9, 1, 0xFFFFFFFF);
    try testing.expectEqualSlices(u32, &.{ 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF }, buffer[4..8]);
    try testing.expectEqual(0xFF000000, buffer[0]);
    try testing.expectEqual(0xFF000000, buffer[8]);
}

test "drawLine splits a diagonal step's coverage between two pixels" {
    var buffer: [3 * 3]u32 = @splat(0xFF000000);
    drawLine(.{ .pixels = &buffer, .width = 3, .height = 3 }, 0, 0, 2, 1, 0xFFFFFFFF);
    try testing.expectEqual(0xFFFFFFFF, buffer[0]);
    try testing.expectEqual(0xFF808080, buffer[1]);
    try testing.expectEqual(0xFF808080, buffer[3 + 1]);
}

test "fillCircle fills its centre, leaves its corners and clips at the edge" {
    var buffer: [9 * 9]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 9, .height = 9 };
    fillCircle(canvas, 4, 4, 3, 0xFFFFFFFF);
    try testing.expectEqual(0xFFFFFFFF, buffer[4 * 9 + 4]);
    try testing.expectEqual(0xFF000000, buffer[0]);
    fillCircle(canvas, -1, -1, 2, 0xFFFFFFFF);
    try testing.expectEqual(0xFFFFFFFF, buffer[0]);
}

test "drawing over a transparent pixel leaves it as see-through as the colour" {
    var buffer = [_]u32{0};
    fillCircle(.{ .pixels = &buffer, .width = 1, .height = 1 }, 0, 0, 2, 0x80FFFFFF);
    try testing.expectEqual(0x80808080, buffer[0]);
}

test "drawRing leaves the middle untouched" {
    var buffer: [11 * 11]u32 = @splat(0xFF000000);
    drawRing(.{ .pixels = &buffer, .width = 11, .height = 11 }, 5, 5, 4, 2, 0xFFFFFFFF);
    try testing.expectEqual(0xFF000000, buffer[5 * 11 + 5]);
    try testing.expectEqual(0xFFFFFFFF, buffer[5 * 11 + 8]);
}

test "a translucent colour blends with what's under it" {
    var buffer = [_]u32{0xFF000000};
    fillCircle(.{ .pixels = &buffer, .width = 1, .height = 1 }, 0, 0, 2, 0x80FFFFFF);
    try testing.expectEqual(0xFF808080, buffer[0]);
}

test "overlapping discs in a mask paint no darker than one" {
    var mask: Mask = try .init(testing.allocator, 12, 7);
    defer mask.deinit();
    mask.addDisc(4, 3, 3);
    mask.addDisc(7, 3, 3);
    var buffer: [12 * 7]u32 = @splat(0xFF000000);
    fillMask(.{ .pixels = &buffer, .width = 12, .height = 7 }, &mask, 0x80FFFFFF);
    try testing.expectEqual(0xFF808080, buffer[3 * 12 + 5]);
    try testing.expectEqual(0xFF808080, buffer[3 * 12 + 2]);
}

test "a mask's band joins its ends with no gap" {
    var mask: Mask = try .init(testing.allocator, 40, 9);
    defer mask.deinit();
    mask.addBand(2, 4, 37, 4, 2);
    for (2..38) |pixel_x| try testing.expect(mask.depth[4 * 40 + pixel_x] >= MASK_DEPTH_STEPS);
    try testing.expectEqual(0, mask.depth[0]);
}

test "a disc at a band's end adds nothing to it" {
    var band_only: Mask = try .init(testing.allocator, 40, 30);
    defer band_only.deinit();
    var with_disc: Mask = try .init(testing.allocator, 40, 30);
    defer with_disc.deinit();
    band_only.addBand(8, 9, 31, 22, 6.5);
    with_disc.addBand(8, 9, 31, 22, 6.5);
    with_disc.addDisc(8, 9, 6.5);
    with_disc.addDisc(31, 22, 6.5);
    try testing.expectEqualSlices(u8, band_only.depth, with_disc.depth);
}

test "a band's side is the same depth all along, with no scallops" {
    var mask: Mask = try .init(testing.allocator, 60, 30);
    defer mask.deinit();
    mask.addBand(5, 15, 55, 15, 9);
    for (6..54) |pixel_x| {
        try testing.expectEqual(mask.depth[6 * 60 + 6], mask.depth[6 * 60 + pixel_x]);
    }
}

test "a diagonal band measures the same to either side and reaches its far end" {
    var mask: Mask = try .init(testing.allocator, 50, 50);
    defer mask.deinit();
    mask.addBand(5, 5, 44, 44, 6);
    try testing.expectEqual(mask.depth[20 * 50 + 28], mask.depth[28 * 50 + 20]);
    try testing.expect(mask.depth[44 * 50 + 44] > 0);
    try testing.expectEqual(0, mask.depth[5 * 50 + 44]);
}

test "clearing a mask empties all it touched, and a disc off it touches nothing" {
    var mask: Mask = try .init(testing.allocator, 8, 8);
    defer mask.deinit();
    mask.addDisc(-20, 3, 2);
    try testing.expectEqual(0, mask.right);
    mask.addDisc(3, 3, 2);
    mask.clear();
    for (mask.depth) |depth| try testing.expectEqual(0, depth);
    try testing.expectEqual(0, mask.right);
}

test "ensureFits keeps a mask of the same size, emptied, and remakes one of another" {
    var buffer: [8 * 8]u32 = undefined;
    const canvas: Canvas = .{ .pixels = &buffer, .width = 8, .height = 8 };
    var kept: ?Mask = null;
    defer if (kept) |*mask| mask.deinit();
    const first = try Mask.ensureFits(&kept, testing.allocator, canvas);
    first.addDisc(3, 3, 2);
    const depth = first.depth.ptr;
    const second = try Mask.ensureFits(&kept, testing.allocator, canvas);
    try testing.expectEqual(depth, second.depth.ptr);
    for (second.depth) |value| try testing.expectEqual(0, value);
    const resized = try Mask.ensureFits(&kept, testing.allocator, .{ .pixels = &buffer, .width = 6, .height = 4 });
    try testing.expectEqual(6 * 4, resized.depth.len);
}

test "a mask with nothing in it clears and paints as nothing" {
    var mask: Mask = try .init(testing.allocator, 4, 3);
    defer mask.deinit();
    var buffer: [4 * 3]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 4, .height = 3 };
    mask.clear();
    fillMask(canvas, &mask, 0xFFFFFFFF);
    outlineMask(canvas, &mask, 2, 0xFFFFFFFF);
    for (buffer) |pixel| try testing.expectEqual(0xFF000000, pixel);
}

test "outlineMask marks the edge, leaves the middle, and skips where the canvas cuts the shape" {
    var mask: Mask = try .init(testing.allocator, 15, 15);
    defer mask.deinit();
    mask.addDisc(7, 7, 5);
    var buffer: [15 * 15]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 15, .height = 15 };
    outlineMask(canvas, &mask, 1, 0xFFFFFFFF);
    try testing.expectEqual(0xFF000000, buffer[7 * 15 + 7]);
    try testing.expect(buffer[7 * 15 + 12] != 0xFF000000);

    mask.clear();
    @memset(&buffer, 0xFF000000);
    mask.addDisc(0, 7, 5);
    outlineMask(canvas, &mask, 1, 0xFFFFFFFF);
    try testing.expectEqual(0xFF000000, buffer[7 * 15]);
}

test "fillHoles fills a frame's middle and leaves its outside and its outer soft edge" {
    var mask: Mask = try .init(testing.allocator, 120, 100);
    defer mask.deinit();
    mask.addBand(20, 15, 100, 15, 8);
    mask.addBand(100, 15, 100, 85, 8);
    mask.addBand(100, 85, 20, 85, 8);
    mask.addBand(20, 85, 20, 15, 8);
    const outer_fringe = mask.depth[50 * 120 + 108];
    try testing.expect(outer_fringe > 0 and outer_fringe < MASK_DEPTH_STEPS);
    try mask.fillHoles(testing.allocator);
    try testing.expectEqual(255, mask.depth[50 * 120 + 60]);
    try testing.expectEqual(255, mask.depth[50 * 120 + 92]);
    try testing.expectEqual(0, mask.depth[50 * 120 + 5]);
    try testing.expectEqual(outer_fringe, mask.depth[50 * 120 + 108]);
    mask.clear();
    for (mask.depth) |depth| try testing.expectEqual(0, depth);
}

test "hatchMask stripes the shape diagonally, through its origin, and leaves the rest" {
    var mask: Mask = try .init(testing.allocator, 12, 12);
    defer mask.deinit();
    mask.addBand(2, 6, 10, 6, 4);
    var buffer: [12 * 12]u32 = @splat(0xFF000000);
    const canvas: Canvas = .{ .pixels = &buffer, .width = 12, .height = 12 };
    hatchMask(canvas, &mask, 4, 1, .{ .x = 1, .y = 0 }, 0xFFFFFFFF);
    try testing.expectEqual(0xFFFFFFFF, buffer[6 * 12 + 3]);
    try testing.expectEqual(0xFFFFFFFF, buffer[5 * 12 + 4]);
    try testing.expectEqual(0xFF000000, buffer[6 * 12 + 4]);
    try testing.expectEqual(0xFF000000, buffer[0]);
}

test "drawRoundedFrame borders the buffer and clears outside its corners" {
    var buffer: [8 * 8]u32 = @splat(0xFFFFFFFF);
    drawRoundedFrame(.{ .pixels = &buffer, .width = 8, .height = 8 }, 3, 0xFF000000);
    try testing.expectEqual(0, buffer[0]);
    try testing.expectEqual(0xFF000000, buffer[4]);
    try testing.expectEqual(0xFFFFFFFF, buffer[4 * 8 + 4]);
}

test "drawRoundedFrame blends a corner's edge rather than stepping it" {
    var buffer: [16 * 16]u32 = @splat(0xFFFFFFFF);
    drawRoundedFrame(.{ .pixels = &buffer, .width = 16, .height = 16 }, 6, 0xFF000000);
    const edge_alpha = buffer[3] >> 24;
    try testing.expect(edge_alpha > 0 and edge_alpha < 255);
}

test "cornerRowInset leaves out the most at the edge row and nothing past the radius" {
    const insets = [_]usize{ 5, 3, 2, 1, 1, 0, 0, 0, 0 };
    for (insets, 0..) |inset, row| try testing.expectEqual(inset, cornerRowInset(8, row));
    try testing.expectEqual(0, cornerRowInset(0, 0));
}

test "at twice the scale straight edges land on the same units, two pixels to each" {
    const size = 12;
    var single: [size * size]u32 = @splat(0);
    var double: [4 * size * size]u32 = @splat(0);
    const canvases = [_]Canvas{
        .{ .pixels = &single, .width = size, .height = size },
        .{ .pixels = &double, .width = 2 * size, .height = 2 * size, .scale = 2 },
    };
    for (canvases) |canvas| {
        try testing.expectEqual(geometry.Size{ .width = size, .height = size }, canvas.size());
        fillRect(canvas, 0, 0, size, 2, 0xFF000001);
        fillBox(canvas, .{ .left = -3, .top = 3, .right = 2, .bottom = 5 }, 0xFF000002);
        drawRectOutline(canvas, 3, 3, 5, 4, 1, 0xFF000003);
        drawDashedRectOutline(canvas, 2, 8, 10, 4, 1, 2, 0xFF000004);
        drawLine(canvas, 10, 3, 10, 6, 0xFF000005);
    }
    for (double, 0..) |pixel, index| {
        const x = index % (2 * size);
        const y = index / (2 * size);
        try testing.expectEqual(single[y / 2 * size + x / 2], pixel);
    }
}

test "at twice the scale a disc and a mask cover four times the pixels round the same unit" {
    const size = 24;
    var single: [size * size]u32 = @splat(0);
    var double: [4 * size * size]u32 = @splat(0);
    const canvases = [_]Canvas{
        .{ .pixels = &single, .width = size, .height = size },
        .{ .pixels = &double, .width = 2 * size, .height = 2 * size, .scale = 2 },
    };
    var kept: ?Mask = null;
    defer if (kept) |*mask| mask.deinit();
    var inks: [2]f32 = undefined;
    for (canvases, &inks) |canvas, *ink| {
        fillCircle(canvas, 6, 6, 4, 0xFFFFFFFF);
        const mask = try Mask.ensureFits(&kept, testing.allocator, canvas);
        mask.addBand(6, 17, 17, 17, 3);
        fillMask(canvas, mask, 0xFFFFFFFF);
        ink.* = 0;
        for (canvas.pixels[0 .. canvas.width * canvas.height]) |pixel| ink.* += @floatFromInt(pixel >> 24);
    }
    try testing.expectApproxEqRel(4 * inks[0], inks[1], 0.02);
    // The middle's two pixels each way are as far from either edge.
    const row = double[12 * 2 * size ..][0 .. 2 * size];
    try testing.expectEqual(row[12 - 8], row[13 + 8]);
    try testing.expectEqual(0xFFFFFFFF, row[12]);
}

test "at twice the scale a rounded frame's border is two pixels wide" {
    var buffer: [16 * 16]u32 = @splat(0xFFFFFFFF);
    drawRoundedFrame(.{ .pixels = &buffer, .width = 16, .height = 16, .scale = 2 }, 3, 0xFF000000);
    try testing.expectEqual(0, buffer[0]);
    try testing.expectEqual(0xFF000000, buffer[16 + 8]);
    try testing.expectEqual(0xFFFFFFFF, buffer[2 * 16 + 8]);
}
