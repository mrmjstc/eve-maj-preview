//! Which of the processes' windows are worth visiting, as a client keeps hidden helper windows beside its real one; no I/O.
const std = @import("std");
const native = @import("native.zig");
const geometry = @import("../../util/geometry.zig");

const ClientWindow = native.ClientWindow;

/// Every titled window on screen, or its process's best one while none is, as when it's minimized or in another space.
pub fn isCandidate(windows: []const ClientWindow, index: usize) bool {
    const window = &windows[index];
    if (window.is_on_screen) return window.has_title;
    for (windows, 0..) |*other, other_index| {
        if (other_index == index or other.process_id != window.process_id) continue;
        if (other.is_on_screen and other.has_title) return false;
        if (!other.is_on_screen and isBetter(other, other_index, window, index)) return false;
    }
    return true;
}

/// Titled before untitled, then the larger, then the one in front.
fn isBetter(window: *const ClientWindow, index: usize, other: *const ClientWindow, other_index: usize) bool {
    if (window.has_title != other.has_title) return window.has_title;
    const area = areaOf(window.rect);
    const other_area = areaOf(other.rect);
    if (area != other_area) return area > other_area;
    return index < other_index;
}

fn areaOf(rect: geometry.Rect) i64 {
    return @as(i64, rect.width()) * rect.height();
}

const testing = std.testing;

const TestOptions = struct { width: i32 = 1000, is_on_screen: bool = false, has_title: bool = true, process_id: i32 = 1 };

fn testWindow(window: usize, options: TestOptions) ClientWindow {
    return .{
        .window = window,
        .process_id = options.process_id,
        .rect = .fromSized(.{ .left = 0, .top = 0, .width = options.width, .height = 100 }),
        .is_on_screen = options.is_on_screen,
        .has_title = options.has_title,
    };
}

fn expectCandidates(expected: []const usize, windows: []const ClientWindow) !void {
    var candidates: [8]usize = undefined;
    var count: usize = 0;
    for (windows, 0..) |window, index| {
        if (!isCandidate(windows, index)) continue;
        candidates[count] = window.window;
        count += 1;
    }
    try testing.expectEqualSlices(usize, expected, candidates[0..count]);
}

test "a client's hidden windows are skipped while its real one is on screen" {
    try expectCandidates(&.{2}, &.{ testWindow(1, .{ .width = 5000 }), testWindow(2, .{ .is_on_screen = true }) });
}

test "every titled window on screen counts, and an untitled one never does" {
    try expectCandidates(&.{ 1, 3 }, &.{
        testWindow(1, .{ .is_on_screen = true }),
        testWindow(2, .{ .is_on_screen = true, .has_title = false }),
        testWindow(3, .{ .is_on_screen = true }),
    });
}

test "a process with nothing on screen has one candidate, titled first and then the largest" {
    try expectCandidates(&.{3}, &.{
        testWindow(1, .{ .width = 5000, .has_title = false }),
        testWindow(2, .{ .width = 100 }),
        testWindow(3, .{}),
        testWindow(4, .{}),
    });
}

test "one process's windows don't hide another's" {
    try expectCandidates(&.{ 1, 2 }, &.{ testWindow(1, .{ .is_on_screen = true }), testWindow(2, .{ .process_id = 2 }) });
}
