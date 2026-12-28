//! Points, sizes, rectangles and DPI scaling in pixels; the structs match Win32's POINT, SIZE and RECT.
const std = @import("std");

/// The logical DPI everything else is scaled from.
pub const DEFAULT_DPI: u32 = 96;

pub const Point = extern struct {
    x: i32,
    y: i32,

    /// The whole unit of `scale` pixels it's in.
    pub fn scaledDown(self: Point, scale: u31) Point {
        return .{ .x = @divFloor(self.x, scale), .y = @divFloor(self.y, scale) };
    }
};

pub const Size = extern struct {
    width: i32,
    height: i32,

    pub fn scaledUp(self: Size, scale: u31) Size {
        return .{ .width = self.width * scale, .height = self.height * scale };
    }

    /// The whole units of `scale` pixels that fit it.
    pub fn scaledDown(self: Size, scale: u31) Size {
        return .{ .width = @divFloor(self.width, scale), .height = @divFloor(self.height, scale) };
    }
};

/// A rect given by its top-left corner and its size, for Rect.fromSized.
pub const SizedRect = struct {
    left: i32,
    top: i32,
    width: i32,
    height: i32,
};

/// `right` and `bottom` exclusive.
pub const Rect = extern struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,

    pub fn fromSized(sized: SizedRect) Rect {
        return .{ .left = sized.left, .top = sized.top, .right = sized.left + sized.width, .bottom = sized.top + sized.height };
    }

    pub fn width(self: Rect) i32 {
        return self.right - self.left;
    }

    pub fn height(self: Rect) i32 {
        return self.bottom - self.top;
    }

    pub fn size(self: Rect) Size {
        return .{ .width = self.width(), .height = self.height() };
    }

    pub fn topLeft(self: Rect) Point {
        return .{ .x = self.left, .y = self.top };
    }

    pub fn center(self: Rect) Point {
        return .{ .x = self.left + @divTrunc(self.width(), 2), .y = self.top + @divTrunc(self.height(), 2) };
    }

    pub fn containsPoint(self: Rect, point: Point) bool {
        return point.x >= self.left and point.x < self.right and point.y >= self.top and point.y < self.bottom;
    }

    pub fn overlaps(self: Rect, other: Rect) bool {
        return self.left < other.right and other.left < self.right and self.top < other.bottom and other.top < self.bottom;
    }

    pub fn overlapsAny(self: Rect, others: []const Rect) bool {
        for (others) |other| {
            if (self.overlaps(other)) return true;
        }
        return false;
    }

    pub fn contains(self: Rect, other: Rect) bool {
        return other.left >= self.left and other.top >= self.top and other.right <= self.right and other.bottom <= self.bottom;
    }

    /// The smallest rect holding both.
    pub fn enclosing(self: Rect, other: Rect) Rect {
        return .{
            .left = @min(self.left, other.left),
            .top = @min(self.top, other.top),
            .right = @max(self.right, other.right),
            .bottom = @max(self.bottom, other.bottom),
        };
    }

    /// The same rect with `origin` as its 0,0.
    pub fn relativeTo(self: Rect, origin: Point) Rect {
        return .{ .left = self.left - origin.x, .top = self.top - origin.y, .right = self.right - origin.x, .bottom = self.bottom - origin.y };
    }

    /// A negative `amount` grows it.
    pub fn inset(self: Rect, amount: i32) Rect {
        return .{ .left = self.left + amount, .top = self.top + amount, .right = self.right - amount, .bottom = self.bottom - amount };
    }

    /// Each edge down to the whole unit of `scale` pixels it's in.
    pub fn scaledDown(self: Rect, scale: u31) Rect {
        return .{
            .left = @divFloor(self.left, scale),
            .top = @divFloor(self.top, scale),
            .right = @divFloor(self.right, scale),
            .bottom = @divFloor(self.bottom, scale),
        };
    }

    /// From the origin, so it moves as well as grows.
    pub fn scaledUp(self: Rect, scale: u31) Rect {
        return .{ .left = self.left * scale, .top = self.top * scale, .right = self.right * scale, .bottom = self.bottom * scale };
    }

    pub fn clampTo(self: Rect, bounds: Rect) Rect {
        return .{
            .left = std.math.clamp(self.left, bounds.left, bounds.right),
            .top = std.math.clamp(self.top, bounds.top, bounds.bottom),
            .right = std.math.clamp(self.right, bounds.left, bounds.right),
            .bottom = std.math.clamp(self.bottom, bounds.top, bounds.bottom),
        };
    }
};

pub fn dpiToScale(dpi: u32) f32 {
    return @as(f32, @floatFromInt(dpi)) / @as(f32, @floatFromInt(DEFAULT_DPI));
}

/// From logical (96-DPI) pixels, rounded to nearest; one too large for an i32 becomes the largest.
pub fn scalePixels(value: i32, scale: f32) i32 {
    if (scale == 1.0) return value;
    return std.math.lossyCast(i32, @round(@as(f32, @floatFromInt(value)) * scale));
}

/// To the nearest point of the line from `start` to `end`, which may be the same point.
pub fn distanceToSegment(point: @Vector(2, f32), start: @Vector(2, f32), end: @Vector(2, f32)) f32 {
    const segment = end - start;
    const length_squared = @reduce(.Add, segment * segment);
    const along = if (length_squared == 0) 0 else std.math.clamp(@reduce(.Add, (point - start) * segment) / length_squared, 0, 1);
    const offset = point - (start + segment * @as(@Vector(2, f32), @splat(along)));
    return @sqrt(@reduce(.Add, offset * offset));
}

const testing = std.testing;

const TEST_RECT: Rect = .{ .left = 10, .top = 20, .right = 110, .bottom = 70 };

test "width, height and center measure from the left and top edges" {
    try testing.expectEqual(100, TEST_RECT.width());
    try testing.expectEqual(50, TEST_RECT.height());
    try testing.expectEqual(Size{ .width = 100, .height = 50 }, TEST_RECT.size());
    try testing.expectEqual(Point{ .x = 10, .y = 20 }, TEST_RECT.topLeft());
    try testing.expectEqual(Point{ .x = 60, .y = 45 }, TEST_RECT.center());
}

test "fromSized builds the rect that topLeft and size read back" {
    const rect: Rect = .fromSized(.{ .left = 10, .top = 20, .width = 100, .height = 50 });
    try testing.expectEqual(TEST_RECT, rect);
}

test "containsPoint excludes the right and bottom edges" {
    try testing.expect(TEST_RECT.containsPoint(.{ .x = 10, .y = 20 }));
    try testing.expect(TEST_RECT.containsPoint(.{ .x = 109, .y = 69 }));
    try testing.expect(!TEST_RECT.containsPoint(.{ .x = 110, .y = 50 }));
    try testing.expect(!TEST_RECT.containsPoint(.{ .x = 50, .y = 70 }));
    try testing.expect(!TEST_RECT.containsPoint(.{ .x = 9, .y = 50 }));
}

test "rects that only share an edge don't overlap" {
    try testing.expect(!TEST_RECT.overlaps(.{ .left = 110, .top = 20, .right = 150, .bottom = 70 }));
    try testing.expect(!TEST_RECT.overlaps(.{ .left = 10, .top = 0, .right = 110, .bottom = 20 }));
    try testing.expect(TEST_RECT.overlaps(.{ .left = 109, .top = 69, .right = 150, .bottom = 90 }));
    try testing.expect(TEST_RECT.overlaps(.{ .left = 0, .top = 0, .right = 200, .bottom = 200 }));
}

test "overlapsAny finds one overlapping rect among several" {
    const clear = [_]Rect{ .{ .left = 200, .top = 0, .right = 250, .bottom = 50 }, .{ .left = 0, .top = 100, .right = 50, .bottom = 150 } };
    try testing.expect(!TEST_RECT.overlapsAny(&clear));
    try testing.expect(TEST_RECT.overlapsAny(&(clear ++ [_]Rect{.{ .left = 100, .top = 60, .right = 120, .bottom = 80 }})));
    try testing.expect(!TEST_RECT.overlapsAny(&.{}));
}

test "contains takes a rect flush with its edges, not one past them" {
    try testing.expect(TEST_RECT.contains(TEST_RECT));
    try testing.expect(TEST_RECT.contains(.{ .left = 50, .top = 30, .right = 110, .bottom = 70 }));
    try testing.expect(!TEST_RECT.contains(.{ .left = 50, .top = 30, .right = 111, .bottom = 70 }));
    try testing.expect(!TEST_RECT.contains(.{ .left = 0, .top = 0, .right = 200, .bottom = 200 }));
}

test "enclosing takes in both rects, and relativeTo moves one without resizing it" {
    const first: Rect = .{ .left = 10, .top = 40, .right = 50, .bottom = 60 };
    const second: Rect = .{ .left = 30, .top = 20, .right = 90, .bottom = 50 };
    const both = first.enclosing(second);
    try testing.expectEqual(Rect{ .left = 10, .top = 20, .right = 90, .bottom = 60 }, both);
    try testing.expectEqual(Rect{ .left = 0, .top = 20, .right = 40, .bottom = 40 }, first.relativeTo(both.topLeft()));
}

test "inset shrinks every side and a negative amount grows it" {
    try testing.expectEqual(Rect{ .left = 15, .top = 25, .right = 105, .bottom = 65 }, TEST_RECT.inset(5));
    try testing.expectEqual(Rect{ .left = 8, .top = 18, .right = 112, .bottom = 72 }, TEST_RECT.inset(-2));
}

test "clampTo pulls each edge inside the bounds" {
    const bounds: Rect = .{ .left = 0, .top = 0, .right = 100, .bottom = 60 };
    try testing.expectEqual(Rect{ .left = 10, .top = 20, .right = 100, .bottom = 60 }, TEST_RECT.clampTo(bounds));
}

test "distanceToSegment measures to the line's middle, past its ends and to a lone point" {
    try testing.expectEqual(3, distanceToSegment(.{ 5, 3 }, .{ 0, 0 }, .{ 10, 0 }));
    try testing.expectEqual(5, distanceToSegment(.{ 13, 4 }, .{ 0, 0 }, .{ 10, 0 }));
    try testing.expectEqual(5, distanceToSegment(.{ 3, 4 }, .{ 0, 0 }, .{ 0, 0 }));
}

test "scalePixels rounds to the nearest pixel" {
    try testing.expectEqual(15, scalePixels(10, dpiToScale(144)));
    try testing.expectEqual(13, scalePixels(10, 1.25));
    try testing.expectEqual(7, scalePixels(7, 1.0));
}

test "scaling up and back down keeps a size, and a point goes to the unit it's in" {
    const size: Size = .{ .width = 7, .height = 3 };
    try testing.expectEqual(Size{ .width = 14, .height = 6 }, size.scaledUp(2));
    try testing.expectEqual(size, size.scaledUp(2).scaledDown(2));
    try testing.expectEqual(Point{ .x = 3, .y = -1 }, (Point{ .x = 7, .y = -1 }).scaledDown(2));
    try testing.expectEqual(Rect{ .left = 20, .top = 40, .right = 220, .bottom = 140 }, TEST_RECT.scaledUp(2));
    try testing.expectEqual(TEST_RECT, TEST_RECT.scaledUp(2).scaledDown(2));
}

test "scalePixels stops at the largest i32" {
    try testing.expectEqual(std.math.maxInt(i32), scalePixels(std.math.maxInt(i32), 1.5));
    try testing.expectEqual(std.math.minInt(i32), scalePixels(std.math.minInt(i32), 1.5));
}
