//! Which part of a list taller than its room shows, and where its scrollbar sits; no I/O.
const std = @import("std");
const window_event = @import("../platform/window_event.zig");
const geometry = @import("../util/geometry.zig");

const Point = geometry.Point;
const Rect = geometry.Rect;

/// How far a wheel notch scrolls, in pixels.
const NOTCH_DISTANCE: i32 = 60;
const THUMB_WIDTH: i32 = 4;
/// Between the thumb and the edges of its panel or card.
const THUMB_MARGIN: i32 = 2;
/// Long enough to grab, however long the list.
const MIN_THUMB_HEIGHT: i32 = 24;
/// The strip along the edge that takes a press, wider than the thumb and within the rows' own padding.
const GRAB_WIDTH: i32 = 11;

/// In the panel's pixels.
pub const View = struct {
    top: i32,
    bottom: i32,
    /// The scrollbar is against this edge.
    right: i32,
    /// Every row's and heading's, with any gap round them.
    content_height: i32,
    /// How much of the list is above the view.
    offset: i32 = 0,

    pub const empty: View = .{ .top = 0, .bottom = 0, .right = 0, .content_height = 0 };

    pub fn height(self: View) i32 {
        return self.bottom - self.top;
    }

    pub fn canScroll(self: View) bool {
        return self.maxOffset() > 0;
    }

    /// `y` counted from the list's own top; null outside the view.
    pub fn contentY(self: View, y: i32) ?i32 {
        return if (y >= self.top and y < self.bottom) y - self.top + self.offset else null;
    }

    /// Where what starts at `top` in the list is, counted from the view's top; null when none of it, `length` tall, shows.
    pub fn shownTop(self: View, top: i32, length: i32) ?i32 {
        const shown_top = top - self.offset;
        return if (shown_top + length > 0 and shown_top < self.height()) shown_top else null;
    }

    /// Stops at the list's ends.
    pub fn scrollTo(self: *View, offset: i32) void {
        self.offset = std.math.clamp(offset, 0, self.maxOffset());
    }

    /// `delta` is a `window_event.Wheel`'s.
    pub fn turnWheel(self: *View, delta: i16) void {
        self.scrollTo(self.offset - @divTrunc(@as(i32, delta) * NOTCH_DISTANCE, window_event.WHEEL_NOTCH));
    }

    /// The scrollbar's thumb; null while the whole list fits.
    pub fn thumb(self: View) ?Rect {
        if (!self.canScroll()) return null;
        const thumb_height = self.thumbHeight();
        const right = self.right - THUMB_MARGIN;
        return .fromSized(.{
            .left = right - THUMB_WIDTH,
            .top = self.top + THUMB_MARGIN + scaled(self.offset, self.thumbTravel(), self.maxOffset()),
            .width = THUMB_WIDTH,
            .height = thumb_height,
        });
    }

    pub fn isOnScrollbar(self: View, point: Point) bool {
        return self.canScroll() and point.x >= self.right - GRAB_WIDTH and point.x < self.right and point.y >= self.top and point.y < self.bottom;
    }

    /// For a press on the scrollbar at `y`: how far down the thumb it holds, for dragThumb; a press off the thumb brings its middle there first.
    pub fn grabThumb(self: *View, y: i32) i32 {
        const shown = self.thumb() orelse return 0;
        if (y >= shown.top and y < shown.bottom) return y - shown.top;
        const grip = @divTrunc(shown.height(), 2);
        self.dragThumb(y, grip);
        return grip;
    }

    /// Scrolls so `grip` down the thumb is at `y`, as far as the list goes.
    pub fn dragThumb(self: *View, y: i32, grip: i32) void {
        const travel = self.thumbTravel();
        if (travel <= 0) return;
        const thumb_top = std.math.clamp(y - grip - self.top - THUMB_MARGIN, 0, travel);
        self.scrollTo(scaled(thumb_top, self.maxOffset(), travel));
    }

    fn maxOffset(self: View) i32 {
        return @max(0, self.content_height - self.height());
    }

    fn trackHeight(self: View) i32 {
        return self.height() - 2 * THUMB_MARGIN;
    }

    /// The share of the list that shows; never past the track, which a very short view leaves little of.
    fn thumbHeight(self: View) i32 {
        const track_height = self.trackHeight();
        return @max(0, @min(track_height, @max(MIN_THUMB_HEIGHT, @divTrunc(track_height * self.height(), self.content_height))));
    }

    /// How far the thumb's top moves from one end of the list to the other.
    fn thumbTravel(self: View) i32 {
        return self.trackHeight() - self.thumbHeight();
    }
};

/// `distance` of `length`, as far along `other_length`; to the nearest pixel, so a dragged thumb stays under the pointer.
fn scaled(distance: i32, other_length: i32, length: i32) i32 {
    return @divTrunc(distance * other_length + @divTrunc(length, 2), length);
}

const testing = std.testing;
/// 200 px of a 600 px list.
const TEST_VIEW: View = .{ .top = 100, .bottom = 300, .right = 400, .content_height = 600 };

test "a list that fits has no scrollbar and doesn't scroll" {
    var view = TEST_VIEW;
    view.content_height = view.height();
    try testing.expect(!view.canScroll());
    try testing.expectEqual(null, view.thumb());
    try testing.expect(!view.isOnScrollbar(.{ .x = 399, .y = 150 }));
    view.turnWheel(-window_event.WHEEL_NOTCH);
    try testing.expectEqual(0, view.offset);
}

test "the wheel scrolls down for a turn towards the user, part of a notch included, and stops at both ends" {
    var view = TEST_VIEW;
    view.turnWheel(-window_event.WHEEL_NOTCH);
    try testing.expectEqual(NOTCH_DISTANCE, view.offset);
    view.turnWheel(window_event.WHEEL_NOTCH / 2);
    try testing.expectEqual(NOTCH_DISTANCE / 2, view.offset);
    view.turnWheel(20 * window_event.WHEEL_NOTCH);
    try testing.expectEqual(0, view.offset);
    view.turnWheel(-20 * window_event.WHEEL_NOTCH);
    try testing.expectEqual(400, view.offset);
}

test "a list that shrinks is scrolled back to its new end" {
    var view = TEST_VIEW;
    view.scrollTo(400);
    view.content_height = 350;
    view.scrollTo(view.offset);
    try testing.expectEqual(150, view.offset);
}

test "contentY counts from the list's top, past what's scrolled away, and is null outside the view" {
    var view = TEST_VIEW;
    view.scrollTo(50);
    try testing.expectEqual(50, view.contentY(100));
    try testing.expectEqual(249, view.contentY(299));
    try testing.expectEqual(null, view.contentY(99));
    try testing.expectEqual(null, view.contentY(300));
}

test "shownTop follows the scrolling, for whatever shows in part" {
    var view = TEST_VIEW;
    view.scrollTo(50);
    try testing.expectEqual(-29, view.shownTop(21, 30));
    try testing.expectEqual(null, view.shownTop(20, 30));
    try testing.expectEqual(199, view.shownTop(249, 30));
    try testing.expectEqual(null, view.shownTop(250, 30));
}

test "the thumb shows how much of the list fits, and reaches both ends of its track" {
    var view = TEST_VIEW;
    const at_top = view.thumb().?;
    try testing.expectEqual(view.top + THUMB_MARGIN, at_top.top);
    try testing.expectEqual(65, at_top.height());
    try testing.expect(at_top.right < view.right);
    view.scrollTo(400);
    try testing.expectEqual(view.bottom - THUMB_MARGIN, view.thumb().?.bottom);
    view.content_height = 100_000;
    try testing.expectEqual(MIN_THUMB_HEIGHT, view.thumb().?.height());
}

test "dragging the thumb keeps the pointer at the same place on it, and stops at both ends" {
    var view = TEST_VIEW;
    const grabbed_y = view.thumb().?.top + 10;
    const grip = view.grabThumb(grabbed_y);
    try testing.expectEqual(10, grip);
    try testing.expectEqual(0, view.offset);
    view.dragThumb(grabbed_y + 40, grip);
    try testing.expectEqual(view.top + THUMB_MARGIN + 40, view.thumb().?.top);
    view.dragThumb(5000, grip);
    try testing.expectEqual(400, view.offset);
    view.dragThumb(-5000, grip);
    try testing.expectEqual(0, view.offset);
}

test "a press on the scrollbar off the thumb brings the thumb's middle there" {
    var view = TEST_VIEW;
    const grip = view.grabThumb(220);
    const thumb = view.thumb().?;
    try testing.expectEqual(@divTrunc(thumb.height(), 2), grip);
    try testing.expectEqual(220 - grip, thumb.top);
}

test "a view with no room for its thumb still scrolls by the wheel, and a drag leaves it" {
    var view: View = .{ .top = 0, .bottom = 3, .right = 10, .content_height = 40 };
    try testing.expectEqual(0, view.thumb().?.height());
    view.turnWheel(-window_event.WHEEL_NOTCH);
    try testing.expectEqual(37, view.offset);
    view.dragThumb(0, 0);
    try testing.expectEqual(37, view.offset);
}
