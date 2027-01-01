//! The one icon set the dialog, map and panels all draw: shapes on a 16-unit grid, built at any size with the same 1.5px line, and a set after EVE's window icons.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

/// The size panels and menus draw glyphs at.
pub const SIZE: i32 = 16;
/// Units along each side of the square every glyph's points are placed on.
const GRID: f32 = 16;
/// Half every glyph's 1.5px line, at every size, so all of them weigh the same.
const LINE: f32 = 0.75;
/// Half the line of the padlock's shackle in EVE's set.
const EVE_SHACKLE_LINE: f32 = 0.8;
/// Half the line of the close button's cross in EVE's set.
const EVE_CLOSE_LINE: f32 = 0.88;
/// A dot never shrinks below this radius, so a small glyph's dots still show.
const MIN_DOT_RADIUS: f32 = 0.9;
/// A circle's sides, enough that none shows as a corner at any size glyphs are drawn.
const ARC_STEPS = 24;
const CENTER: Point = .{ 8, 8 };
/// A keyboard glyph's keys.
const KEY_RADIUS: f32 = 0.8;

const TITAN = [_]Shape{
    line(&.{ .{ 3, 8.5 }, .{ 3, 6.5 }, .{ 8, 1.5 }, .{ 13, 6.5 }, .{ 13, 8.5 } }),
    line(&.{ .{ 3, 14.5 }, .{ 3, 12.5 }, .{ 8, 7.5 }, .{ 13, 12.5 }, .{ 13, 14.5 } }),
};
const FREIGHTER = [_]Shape{
    line(&.{ .{ 2.5, 7.5 }, .{ 2.5, 3 }, .{ 4, 1.5 }, .{ 12, 1.5 }, .{ 13.5, 3 }, .{ 13.5, 7.5 }, .{ 2.5, 7.5 } }),
    line(&.{ .{ 4, 11.5 }, .{ 5.5, 10 }, .{ 10.5, 10 }, .{ 12, 11.5 }, .{ 10.5, 13 }, .{ 5.5, 13 }, .{ 4, 11.5 } }),
};
const CARRIER = [_]Shape{
    line(&.{ .{ 8, 1.5 }, .{ 13.5, 7.5 }, .{ 8, 13.5 }, .{ 2.5, 7.5 }, .{ 8, 1.5 } }),
};
const DREADNOUGHT = [_]Shape{
    line(&.{ .{ 8, 2.5 }, .{ 1.5, 8.5 }, .{ 1.5, 11 }, .{ 6, 11 }, .{ 8, 13 }, .{ 10, 11 }, .{ 14.5, 11 }, .{ 14.5, 8.5 }, .{ 8, 2.5 } }),
};
const BATTLESHIP = [_]Shape{
    line(&.{ .{ 3.5, 13.5 }, .{ 3.5, 6.5 }, .{ 8, 2.5 }, .{ 12.5, 6.5 }, .{ 12.5, 13.5 } }),
    line(&.{ .{ 3.5, 13 }, .{ 8, 8.5 }, .{ 12.5, 13 } }),
};
const SET_DESTINATION = [_]Shape{
    dot(CENTER, 2),
    line(&.{ .{ 2.5, 5.5 }, .{ 4.5, 8 }, .{ 2.5, 10.5 } }),
    line(&.{ .{ 13.5, 5.5 }, .{ 11.5, 8 }, .{ 13.5, 10.5 } }),
};
const OPEN_WINDOW = [_]Shape{
    line(&.{ .{ 8, 3 }, .{ 3, 3 }, .{ 3, 13 }, .{ 13, 13 }, .{ 13, 8 } }),
    line(&.{ .{ 8, 8 }, .{ 13.5, 2.5 } }),
    line(&.{ .{ 9.5, 2.5 }, .{ 13.5, 2.5 }, .{ 13.5, 6.5 } }),
};
const JUMP_RANGE = [_]Shape{
    dot(CENTER, 1.6),
    line(&arc(CENTER, 4.5, 0, 360)),
    line(&arc(CENTER, 7, 140, 220)),
    line(&arc(CENTER, 7, -40, 40)),
};
/// Systems around a middle, inside a ring.
const RANGE_VIEW = [_]Shape{
    dot(CENTER, 1.6),
    dot(.{ 5.2, 5.8 }, 1),
    dot(.{ 11.2, 6.6 }, 1),
    dot(.{ 7.6, 11.4 }, 1),
    line(&arc(CENTER, 6.5, 0, 360)),
};
/// A system over the three it has gates to.
const JUMP_TREE = [_]Shape{
    dot(.{ 8, 3 }, 1.6),
    dot(.{ 2.5, 12.5 }, 1.4),
    dot(.{ 8, 12.5 }, 1.4),
    dot(.{ 13.5, 12.5 }, 1.4),
    line(&.{ .{ 2.5, 12.5 }, .{ 8, 3 }, .{ 13.5, 12.5 } }),
    line(&.{ .{ 8, 3 }, .{ 8, 12.5 } }),
};
const AVOID = [_]Shape{
    line(&arc(CENTER, 5.5, 0, 360)),
    line(&.{ .{ 4.3, 4.3 }, .{ 11.7, 11.7 } }),
};
const COPY = [_]Shape{
    line(&.{ .{ 3, 10 }, .{ 3, 3 }, .{ 10, 3 } }),
    line(&.{ .{ 7, 7 }, .{ 13, 7 }, .{ 13, 13 }, .{ 7, 13 }, .{ 7, 7 } }),
};
const MAP = [_]Shape{
    line(&.{ .{ 2, 4 }, .{ 6, 2.5 }, .{ 10, 4 }, .{ 14, 2.5 }, .{ 14, 12 }, .{ 10, 13.5 }, .{ 6, 12 }, .{ 2, 13.5 }, .{ 2, 4 } }),
    line(&.{ .{ 6, 2.5 }, .{ 6, 12 } }),
    line(&.{ .{ 10, 4 }, .{ 10, 13.5 } }),
};
const CROSSHAIR = [_]Shape{
    line(&arc(CENTER, 5, 0, 360)),
    line(&.{ .{ 8, 1 }, .{ 8, 5 } }),
    line(&.{ .{ 8, 11 }, .{ 8, 15 } }),
    line(&.{ .{ 1, 8 }, .{ 5, 8 } }),
    line(&.{ .{ 11, 8 }, .{ 15, 8 } }),
};
const STAR = [_]Shape{
    line(&star(6.5, 2.8)),
};
const OFF = [_]Shape{
    line(&.{ .{ 4, 4 }, .{ 12, 12 } }),
    line(&.{ .{ 12, 4 }, .{ 4, 12 } }),
};
const ROUTE = [_]Shape{
    dot(.{ 3.5, 12.5 }, 1.5),
    dot(.{ 12.5, 3.5 }, 1.5),
    line(&.{ .{ 3.5, 12.5 }, .{ 3.5, 8 }, .{ 12.5, 8 }, .{ 12.5, 3.5 } }),
};
const PERSON = [_]Shape{
    line(&arc(.{ 8, 5 }, 2.75, 0, 360)),
    line(&arc(.{ 8, 14.5 }, 5, 180, 360)),
};
const GROUP = [_]Shape{
    line(&arc(.{ 11, 4 }, 2.25, 0, 360)),
    line(&arc(.{ 11, 11.5 }, 3.5, 250, 360)),
    line(&arc(.{ 5.5, 6.5 }, 2.25, 0, 360)),
    line(&arc(.{ 5.5, 14.5 }, 4, 180, 360)),
};
const CHEVRON_DOWN = [_]Shape{
    line(&.{ .{ 4.5, 6.5 }, .{ 8, 10 }, .{ 11.5, 6.5 } }),
};
const CHEVRON_UP = [_]Shape{
    line(&.{ .{ 4.5, 9.5 }, .{ 8, 6 }, .{ 11.5, 9.5 } }),
};
const CHEVRON_RIGHT = [_]Shape{
    line(&.{ .{ 6.5, 4.5 }, .{ 10, 8 }, .{ 6.5, 11.5 } }),
};
const PIN = [_]Shape{
    line(&.{ .{ 5, 2 }, .{ 11, 2 } }),
    line(&.{ .{ 6.5, 2 }, .{ 6.5, 6.5 }, .{ 4, 9 }, .{ 12, 9 }, .{ 9.5, 6.5 }, .{ 9.5, 2 } }),
    line(&.{ .{ 8, 9 }, .{ 8, 14 } }),
};
const SPEAKER_BODY = line(&.{ .{ 2, 6 }, .{ 4.5, 6 }, .{ 8, 3 }, .{ 8, 13 }, .{ 4.5, 10 }, .{ 2, 10 }, .{ 2, 6 } });
const SPEAKER = [_]Shape{
    SPEAKER_BODY,
    line(&arc(.{ 8, 8 }, 3, -45, 45)),
    line(&arc(.{ 8, 8 }, 5.5, -45, 45)),
};
const MUTED = [_]Shape{
    SPEAKER_BODY,
    line(&.{ .{ 10.5, 6 }, .{ 14.5, 10 } }),
    line(&.{ .{ 14.5, 6 }, .{ 10.5, 10 } }),
};
const MORE = [_]Shape{
    dot(.{ 3.5, 8 }, 1.4),
    dot(.{ 8, 8 }, 1.4),
    dot(.{ 12.5, 8 }, 1.4),
};
const DELETE = [_]Shape{
    line(&.{ .{ 2.5, 4.5 }, .{ 13.5, 4.5 } }),
    line(&.{ .{ 6, 4.5 }, .{ 6, 2.5 }, .{ 10, 2.5 }, .{ 10, 4.5 } }),
    line(&.{ .{ 4, 4.5 }, .{ 4.8, 13.5 }, .{ 11.2, 13.5 }, .{ 12, 4.5 } }),
};
const ORE = [_]Shape{
    line(&.{ .{ 8, 1.8 }, .{ 13.2, 6 }, .{ 8, 14.2 }, .{ 2.8, 6 }, .{ 8, 1.8 } }),
    line(&.{ .{ 2.8, 6 }, .{ 13.2, 6 } }),
};
const ARROW_RIGHT = [_]Shape{
    line(&.{ .{ 2.5, 8 }, .{ 13, 8 } }),
    line(&.{ .{ 9, 4 }, .{ 13, 8 }, .{ 9, 12 } }),
};
const SPEECH = [_]Shape{
    line(&.{ .{ 2, 3 }, .{ 14, 3 }, .{ 14, 11 }, .{ 7, 11 }, .{ 4, 13.5 }, .{ 4, 11 }, .{ 2, 11 }, .{ 2, 3 } }),
};
const BELL = [_]Shape{
    line(&.{ .{ 4, 11 }, .{ 4, 7.5 } }),
    line(&arc(.{ 8, 7.5 }, 4, 180, 360)),
    line(&.{ .{ 12, 7.5 }, .{ 12, 11 }, .{ 13.2, 12.5 }, .{ 2.8, 12.5 }, .{ 4, 11 } }),
    line(&.{ .{ 6.5, 14.5 }, .{ 9.5, 14.5 } }),
};
const GEAR = gear();
const THUMBNAIL = [_]Shape{
    line(&.{ .{ 2, 3.5 }, .{ 14, 3.5 }, .{ 14, 12.5 }, .{ 2, 12.5 }, .{ 2, 3.5 } }),
};
const LIST = [_]Shape{
    dot(.{ 3, 4 }, 1),
    dot(.{ 3, 8 }, 1),
    dot(.{ 3, 12 }, 1),
    line(&.{ .{ 6, 4 }, .{ 13.5, 4 } }),
    line(&.{ .{ 6, 8 }, .{ 13.5, 8 } }),
    line(&.{ .{ 6, 12 }, .{ 13.5, 12 } }),
};
const POINTER = [_]Shape{
    line(&.{ .{ 4, 2.5 }, .{ 4, 13 }, .{ 6.8, 10.3 }, .{ 9, 14 }, .{ 10.8, 13.2 }, .{ 8.7, 9.5 }, .{ 12.3, 9.5 }, .{ 4, 2.5 } }),
};
const KEYBOARD = [_]Shape{
    line(&.{ .{ 1.5, 4 }, .{ 14.5, 4 }, .{ 14.5, 12 }, .{ 1.5, 12 }, .{ 1.5, 4 } }),
    dot(.{ 4.5, 6.8 }, KEY_RADIUS),
    dot(.{ 7, 6.8 }, KEY_RADIUS),
    dot(.{ 9.5, 6.8 }, KEY_RADIUS),
    dot(.{ 12, 6.8 }, KEY_RADIUS),
    line(&.{ .{ 5, 9.5 }, .{ 11, 9.5 } }),
};
const SPLIT_SQUARE = [_]Shape{
    line(&.{ .{ 2.5, 2.5 }, .{ 13.5, 2.5 }, .{ 13.5, 13.5 }, .{ 2.5, 13.5 }, .{ 2.5, 2.5 } }),
    line(&.{ .{ 8, 2.5 }, .{ 8, 13.5 } }),
};
const ENVELOPE = [_]Shape{
    line(&.{ .{ 2, 3.5 }, .{ 14, 3.5 }, .{ 14, 12.5 }, .{ 2, 12.5 }, .{ 2, 3.5 } }),
    line(&.{ .{ 2, 3.5 }, .{ 8, 8.5 }, .{ 14, 3.5 } }),
};
const TILES = [_]Shape{
    line(&.{ .{ 2.5, 2.5 }, .{ 6.5, 2.5 }, .{ 6.5, 6.5 }, .{ 2.5, 6.5 }, .{ 2.5, 2.5 } }),
    line(&.{ .{ 9.5, 2.5 }, .{ 13.5, 2.5 }, .{ 13.5, 6.5 }, .{ 9.5, 6.5 }, .{ 9.5, 2.5 } }),
    line(&.{ .{ 2.5, 9.5 }, .{ 6.5, 9.5 }, .{ 6.5, 13.5 }, .{ 2.5, 13.5 }, .{ 2.5, 9.5 } }),
    line(&.{ .{ 9.5, 9.5 }, .{ 13.5, 9.5 }, .{ 13.5, 13.5 }, .{ 9.5, 13.5 }, .{ 9.5, 9.5 } }),
};
const CLOCK = [_]Shape{
    line(&arc(CENTER, 5.75, 0, 360)),
    line(&.{ .{ 8, 4.5 }, .{ 8, 8 }, .{ 10.5, 9.5 } }),
};
const ADD = [_]Shape{
    line(&.{ .{ 8, 3 }, .{ 8, 13 } }),
    line(&.{ .{ 3, 8 }, .{ 13, 8 } }),
};
const MINUS = [_]Shape{
    line(&.{ .{ 3, 8 }, .{ 13, 8 } }),
};
/// Four corners, as a frame the map is fitted back into.
const FIT = [_]Shape{
    line(&.{ .{ 3, 6 }, .{ 3, 3 }, .{ 6, 3 } }),
    line(&.{ .{ 10, 3 }, .{ 13, 3 }, .{ 13, 6 } }),
    line(&.{ .{ 13, 10 }, .{ 13, 13 }, .{ 10, 13 } }),
    line(&.{ .{ 6, 13 }, .{ 3, 13 }, .{ 3, 10 } }),
};
const SEARCH = [_]Shape{
    line(&arc(.{ 7, 7 }, 4.25, 0, 360)),
    line(&.{ .{ 10.2, 10.2 }, .{ 13.5, 13.5 } }),
};
/// Two sheets, one above the other, as the Layers menu stacks what it shows.
const LAYERS = [_]Shape{
    line(&.{ .{ 8, 3 }, .{ 14, 6 }, .{ 8, 9 }, .{ 2, 6 }, .{ 8, 3 } }),
    line(&.{ .{ 2, 9.5 }, .{ 8, 12.5 }, .{ 14, 9.5 } }),
};
const RESET = [_]Shape{
    line(&arc(CENTER, 6, 180, -135)),
    line(&.{ .{ 2, 2.5 }, .{ 2, 5.5 }, .{ 5, 5.5 } }),
};
const REFRESH = [_]Shape{
    line(&arc(CENTER, 6, 0, 315)),
    line(&.{ .{ 14, 2.5 }, .{ 14, 5.5 }, .{ 11, 5.5 } }),
};
const IMPORT = [_]Shape{
    line(&.{ .{ 8, 2.5 }, .{ 8, 10 } }),
    line(&.{ .{ 4.5, 6.5 }, .{ 8, 10 }, .{ 11.5, 6.5 } }),
    line(&.{ .{ 2.5, 10.5 }, .{ 2.5, 13.5 }, .{ 13.5, 13.5 }, .{ 13.5, 10.5 } }),
};
const DROPLET = [_]Shape{
    line(&([_]Point{.{ 8, 1.8 }} ++ arc(.{ 8, 9.8 }, 4.2, -32, 212) ++ [_]Point{.{ 8, 1.8 }})),
};
const PENCIL = [_]Shape{
    line(&.{ .{ 11, 2.5 }, .{ 13.5, 5 }, .{ 5, 13.5 }, .{ 2.5, 13.5 }, .{ 2.5, 11 }, .{ 11, 2.5 } }),
    line(&.{ .{ 9.5, 4 }, .{ 12, 6.5 } }),
};
const GRIP = [_]Shape{
    dot(.{ 6, 4 }, 1.1),
    dot(.{ 10, 4 }, 1.1),
    dot(.{ 6, 8 }, 1.1),
    dot(.{ 10, 8 }, 1.1),
    dot(.{ 6, 12 }, 1.1),
    dot(.{ 10, 12 }, 1.1),
};
const CHECK = [_]Shape{
    line(&.{ .{ 3, 8.5 }, .{ 6.5, 12 }, .{ 13, 4.5 } }),
};
const INFO = [_]Shape{
    line(&arc(CENTER, 5.75, 0, 360)),
    dot(.{ 8, 5.25 }, 1),
    line(&.{ .{ 8, 7.5 }, .{ 8, 11 } }),
};
const EYE = [_]Shape{
    line(&.{ .{ 1.5, 8 }, .{ 4, 5 }, .{ 8, 3.75 }, .{ 12, 5 }, .{ 14.5, 8 }, .{ 12, 11 }, .{ 8, 12.25 }, .{ 4, 11 }, .{ 1.5, 8 } }),
    line(&arc(CENTER, 2, 0, 360)),
};
const BOLT = [_]Shape{
    line(&.{ .{ 9.5, 2 }, .{ 4, 9 }, .{ 8, 9 }, .{ 6.5, 14 }, .{ 12, 7 }, .{ 8, 7 }, .{ 9.5, 2 } }),
};
// The window's own buttons share one 9-unit square, on pixel centres so each line's core fills whole pixels at SIZE.
const WINDOW_MINIMIZE = [_]Shape{
    line(&.{ .{ 3.5, 8.5 }, .{ 12.5, 8.5 } }),
};
const WINDOW_MAXIMIZE = [_]Shape{
    line(&.{ .{ 3.5, 3.5 }, .{ 12.5, 3.5 }, .{ 12.5, 12.5 }, .{ 3.5, 12.5 }, .{ 3.5, 3.5 } }),
};
/// The front window, and the corner of the one behind it.
const WINDOW_RESTORE = [_]Shape{
    line(&.{ .{ 3.5, 5.5 }, .{ 10.5, 5.5 }, .{ 10.5, 12.5 }, .{ 3.5, 12.5 }, .{ 3.5, 5.5 } }),
    line(&.{ .{ 5.5, 5.5 }, .{ 5.5, 3.5 }, .{ 12.5, 3.5 }, .{ 12.5, 10.5 }, .{ 10.5, 10.5 } }),
};
const WINDOW_CLOSE = [_]Shape{
    line(&.{ .{ 3.5, 3.5 }, .{ 12.5, 12.5 } }),
    line(&.{ .{ 12.5, 3.5 }, .{ 3.5, 12.5 } }),
};
// Drawn after EVE's window icons, with each edge where its client puts it at a 90% interface scale.
const EVE_MENU = [_]Shape{
    box(7.14, 3.87, 8.86, 5.13),
    box(7.14, 7.13, 8.86, 8.87),
    box(7.14, 10.87, 8.86, 12.13),
};
const EVE_COLLAPSE = [_]Shape{
    box(2.95, 7.14, 13.05, 8.86),
};
const EVE_EXPAND = [_]Shape{
    box(2.95, 6.81, 13.05, 8.19),
    box(7.14, 1.99, 8.86, 13.01),
};
const EVE_LOCK_BODY = [_]Shape{
    box(2.99, 7.14, 14.01, 8.86),
    box(2.99, 7.14, 4.59, 13.05),
    box(12.41, 7.14, 14.01, 13.05),
    box(2.99, 11.75, 14.01, 13.05),
};
const EVE_LOCKED = EVE_LOCK_BODY ++ [_]Shape{
    thickLine(EVE_SHACKLE_LINE, &([_]Point{.{ 5.7, 8 }} ++ arc(.{ 8.5, 6.5 }, 2.8, 180, 360) ++ [_]Point{.{ 11.3, 8 }})),
};
/// Its shackle is let go on the right.
const EVE_UNLOCKED = EVE_LOCK_BODY ++ [_]Shape{
    thickLine(EVE_SHACKLE_LINE, &([_]Point{.{ 5.7, 8 }} ++ arc(.{ 8.5, 5 }, 2.8, 180, 360))),
};
const EVE_CLOSE = [_]Shape{
    thickLine(EVE_CLOSE_LINE, &.{ .{ 5, 5 }, .{ 11, 11 } }),
    thickLine(EVE_CLOSE_LINE, &.{ .{ 11, 5 }, .{ 5, 11 } }),
};
const EVE_CARET_RIGHT = [_]Shape{
    .{ .outline = &.{ .{ 6.4, 4.7 }, .{ 9.5, 8 }, .{ 6.4, 11.3 } } },
};
const EVE_CARET_DOWN = [_]Shape{
    .{ .outline = &.{ .{ 4.7, 6.4 }, .{ 11.3, 6.4 }, .{ 8, 9.5 } } },
};
const EVE_CARET_UP = [_]Shape{
    .{ .outline = &.{ .{ 8, 6.5 }, .{ 11.3, 9.6 }, .{ 4.7, 9.6 } } },
};

/// Which ways a thumbnail space fills, as a line through its rows or columns.
const FillOrder = struct { runs_down: bool = false, is_mirrored: bool = false, is_flipped: bool = false };

/// Ships come first, each drawn as its overview bracket.
pub const Glyph = enum {
    titan,
    freighter,
    carrier,
    dreadnought,
    battleship,
    set_destination,
    open_window,
    jump_range,
    range_view,
    jump_tree,
    avoid,
    copy,
    map,
    crosshair,
    star,
    off,
    route,
    person,
    group,
    chevron_down,
    chevron_up,
    chevron_right,
    pin,
    speaker,
    muted,
    more,
    delete,
    ore,
    arrow_right,
    speech,
    bell,
    gear,
    thumbnail,
    list,
    pointer,
    keyboard,
    split_square,
    envelope,
    tiles,
    clock,
    add,
    minus,
    fit,
    search,
    layers,
    reset,
    refresh,
    import,
    droplet,
    pencil,
    fill_rows_right_down,
    fill_rows_left_down,
    fill_rows_right_up,
    fill_rows_left_up,
    fill_columns_down_right,
    fill_columns_down_left,
    fill_columns_up_right,
    fill_columns_up_left,
    grip,
    check,
    info,
    eye,
    bolt,
    window_minimize,
    window_maximize,
    window_restore,
    window_close,
    eve_menu,
    eve_collapse,
    eve_expand,
    eve_locked,
    eve_unlocked,
    eve_close,
    eve_caret_right,
    eve_caret_down,
    eve_caret_up,
};

/// A point on the 16-unit grid, x then y, from its corner.
const Point = [2]f32;

/// Lines joining `points`; a single point is a dot of radius `half_width`, which scales with the glyph where a line's width doesn't.
const Stroke = struct {
    half_width: f32,
    points: []const Point,
};

/// A filled box, its corners square where a line's ends are round.
const Box = struct {
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
};

const Shape = union(enum) {
    stroke: Stroke,
    box: Box,
    /// A filled convex outline, its corners clockwise.
    outline: []const Point,
};

/// At SIZE pixels, `left` and `top` its corner; clipped to the canvas.
pub fn draw(canvas: pixel_buffer.Canvas, glyph: Glyph, left: i32, top: i32, argb: u32) void {
    drawSized(canvas, glyph, @intCast(SIZE), left, top, argb);
}

/// At `size` pixels square, its line as thick as at any other size.
pub fn drawSized(canvas: pixel_buffer.Canvas, glyph: Glyph, comptime size: usize, left: i32, top: i32, argb: u32) void {
    pixel_buffer.fillCoverage(canvas, left, top, mask(glyph, size), @intCast(size), argb);
}

/// `size` by `size` coverage, row by row, for drawing a glyph outside a panel.
pub fn mask(glyph: Glyph, comptime size: usize) *const [size * size]u8 {
    return Masks(size).all.getPtrConst(glyph);
}

/// Every glyph at `size`, built once at compile time.
fn Masks(comptime size: usize) type {
    return struct {
        const all = build();

        fn build() std.EnumArray(Glyph, [size * size]u8) {
            @setEvalBranchQuota(100_000_000);
            var masks: std.EnumArray(Glyph, [size * size]u8) = .initUndefined();
            for (std.enums.values(Glyph)) |glyph| masks.set(glyph, shapedMask(size, shapesOf(glyph)));
            return masks;
        }
    };
}

fn shapesOf(glyph: Glyph) []const Shape {
    return switch (glyph) {
        .titan => &TITAN,
        .freighter => &FREIGHTER,
        .carrier => &CARRIER,
        .dreadnought => &DREADNOUGHT,
        .battleship => &BATTLESHIP,
        .set_destination => &SET_DESTINATION,
        .open_window => &OPEN_WINDOW,
        .jump_range => &JUMP_RANGE,
        .range_view => &RANGE_VIEW,
        .jump_tree => &JUMP_TREE,
        .avoid => &AVOID,
        .copy => &COPY,
        .map => &MAP,
        .crosshair => &CROSSHAIR,
        .star => &STAR,
        .off => &OFF,
        .route => &ROUTE,
        .person => &PERSON,
        .group => &GROUP,
        .chevron_down => &CHEVRON_DOWN,
        .chevron_up => &CHEVRON_UP,
        .chevron_right => &CHEVRON_RIGHT,
        .pin => &PIN,
        .speaker => &SPEAKER,
        .muted => &MUTED,
        .more => &MORE,
        .delete => &DELETE,
        .ore => &ORE,
        .arrow_right => &ARROW_RIGHT,
        .speech => &SPEECH,
        .bell => &BELL,
        .gear => &GEAR,
        .thumbnail => &THUMBNAIL,
        .list => &LIST,
        .pointer => &POINTER,
        .keyboard => &KEYBOARD,
        .split_square => &SPLIT_SQUARE,
        .envelope => &ENVELOPE,
        .tiles => &TILES,
        .clock => &CLOCK,
        .add => &ADD,
        .minus => &MINUS,
        .fit => &FIT,
        .search => &SEARCH,
        .layers => &LAYERS,
        .reset => &RESET,
        .refresh => &REFRESH,
        .import => &IMPORT,
        .droplet => &DROPLET,
        .pencil => &PENCIL,
        .fill_rows_right_down => &fillOrder(.{}),
        .fill_rows_left_down => &fillOrder(.{ .is_mirrored = true }),
        .fill_rows_right_up => &fillOrder(.{ .is_flipped = true }),
        .fill_rows_left_up => &fillOrder(.{ .is_mirrored = true, .is_flipped = true }),
        .fill_columns_down_right => &fillOrder(.{ .runs_down = true }),
        .fill_columns_down_left => &fillOrder(.{ .runs_down = true, .is_mirrored = true }),
        .fill_columns_up_right => &fillOrder(.{ .runs_down = true, .is_flipped = true }),
        .fill_columns_up_left => &fillOrder(.{ .runs_down = true, .is_mirrored = true, .is_flipped = true }),
        .grip => &GRIP,
        .check => &CHECK,
        .info => &INFO,
        .eye => &EYE,
        .bolt => &BOLT,
        .window_minimize => &WINDOW_MINIMIZE,
        .window_maximize => &WINDOW_MAXIMIZE,
        .window_restore => &WINDOW_RESTORE,
        .window_close => &WINDOW_CLOSE,
        .eve_menu => &EVE_MENU,
        .eve_collapse => &EVE_COLLAPSE,
        .eve_expand => &EVE_EXPAND,
        .eve_locked => &EVE_LOCKED,
        .eve_unlocked => &EVE_UNLOCKED,
        .eve_close => &EVE_CLOSE,
        .eve_caret_right => &EVE_CARET_RIGHT,
        .eve_caret_down => &EVE_CARET_DOWN,
        .eve_caret_up => &EVE_CARET_UP,
    };
}

fn line(comptime points: []const Point) Shape {
    return thickLine(LINE, points);
}

fn thickLine(comptime half_width: f32, comptime points: []const Point) Shape {
    return .{ .stroke = .{ .half_width = half_width, .points = points } };
}

fn dot(comptime center: Point, comptime radius: f32) Shape {
    return thickLine(radius, &.{center});
}

fn box(left: f32, top: f32, right: f32, bottom: f32) Shape {
    return .{ .box = .{ .left = left, .top = top, .right = right, .bottom = bottom } };
}

/// Along the first row or column, back across to the next, and along that to an arrow.
fn fillOrder(comptime order: FillOrder) [2]Shape {
    const path = turned(order, .{ .{ 3, 4.5 }, .{ 12.5, 4.5 }, .{ 3.5, 11.5 }, .{ 13, 11.5 } });
    const arrow = turned(order, .{ .{ 10.7, 9.2 }, .{ 13, 11.5 }, .{ 10.7, 13.8 } });
    return .{ line(&path), line(&arrow) };
}

fn turned(comptime order: FillOrder, comptime points: anytype) [points.len]Point {
    var result: [points.len]Point = points;
    for (&result) |*point| {
        const x, const y = point.*;
        if (order.runs_down) point.* = .{ y, x };
        if (order.is_mirrored) point[0] = GRID - point[0];
        if (order.is_flipped) point[1] = GRID - point[1];
    }
    return result;
}

/// A hub and its rim, with six teeth out from the rim.
fn gear() [8]Shape {
    var shapes: [8]Shape = undefined;
    shapes[0] = line(&arc(CENTER, 1.8, 0, 360));
    shapes[1] = line(&arc(CENTER, 4.4, 0, 360));
    for (shapes[2..], 0..) |*tooth, index| {
        const degrees = 30 + 60 * @as(f32, @floatFromInt(index));
        const points = [_]Point{ onCircle(CENTER, 4.4, degrees), onCircle(CENTER, 6.8, degrees) };
        tooth.* = line(&points);
    }
    return shapes;
}

/// Measured from each pixel's centre on the grid scaled to `size`, so a line on a whole number covers the two pixels beside it.
fn shapedMask(comptime size: usize, comptime shapes: []const Shape) [size * size]u8 {
    @setEvalBranchQuota(10_000_000);
    const scale = @as(f32, @floatFromInt(size)) / GRID;
    var coverage_mask: [size * size]u8 = @splat(0);
    for (&coverage_mask, 0..) |*pixel, index| {
        // Back onto the grid, where the shapes are.
        const center: Point = .{ (@as(f32, @floatFromInt(index % size)) + 0.5) / scale, (@as(f32, @floatFromInt(index / size)) + 0.5) / scale };
        var coverage: f32 = 0;
        for (shapes) |shape| coverage = @max(coverage, switch (shape) {
            .stroke => |stroke| strokeCoverage(stroke, center, scale),
            .box => |filled| boxCoverage(filled, center, scale),
            .outline => |points| outlineCoverage(points, center, scale),
        });
        pixel.* = @intFromFloat(@round(coverage * 255));
    }
    return coverage_mask;
}

/// In pixels: a line keeps its width at any `scale`, and a dot scales with the glyph.
fn strokeCoverage(stroke: Stroke, point: Point, scale: f32) f32 {
    var distance = geometry.distanceToSegment(point, stroke.points[0], stroke.points[0]);
    for (stroke.points[0 .. stroke.points.len - 1], stroke.points[1..]) |from, to| distance = @min(distance, geometry.distanceToSegment(point, from, to));
    const half_width = if (stroke.points.len == 1) @max(MIN_DOT_RADIUS, stroke.half_width * scale) else stroke.half_width;
    return std.math.clamp(half_width + 0.5 - distance * scale, 0, 1);
}

/// How much of the pixel the box covers.
fn boxCoverage(filled: Box, point: Point, scale: f32) f32 {
    const half_pixel = 0.5 / scale;
    const across = @min(point[0] + half_pixel, filled.right) - @max(point[0] - half_pixel, filled.left);
    const down = @min(point[1] + half_pixel, filled.bottom) - @max(point[1] - half_pixel, filled.top);
    return @max(0, across * scale) * @max(0, down * scale);
}

fn outlineCoverage(points: []const Point, point: Point, scale: f32) f32 {
    var outside: f32 = -std.math.floatMax(f32);
    for (points, 0..) |from, index| {
        const to = points[(index + 1) % points.len];
        const edge_x = to[0] - from[0];
        const edge_y = to[1] - from[1];
        // Positive on the outer side of a clockwise edge.
        const beyond = ((point[0] - from[0]) * edge_y - (point[1] - from[1]) * edge_x) / @sqrt(edge_x * edge_x + edge_y * edge_y);
        outside = @max(outside, beyond);
    }
    return std.math.clamp(0.5 - outside * scale, 0, 1);
}

/// From `start_degrees` to `end_degrees`, either way round, 0 pointing right and 90 down.
fn arc(comptime center: Point, comptime radius: f32, comptime start_degrees: f32, comptime end_degrees: f32) [ARC_STEPS + 1]Point {
    var points: [ARC_STEPS + 1]Point = undefined;
    for (&points, 0..) |*point, step| {
        const degrees = start_degrees + (end_degrees - start_degrees) * @as(f32, @floatFromInt(step)) / ARC_STEPS;
        point.* = onCircle(center, radius, degrees);
    }
    return points;
}

/// Five points, the first straight up, closed back on itself; a little below CENTER so it looks centred.
fn star(comptime outer_radius: f32, comptime inner_radius: f32) [11]Point {
    var points: [11]Point = undefined;
    for (&points, 0..) |*point, index| {
        const radius = if (index % 2 == 0) outer_radius else inner_radius;
        point.* = onCircle(.{ CENTER[0], CENTER[1] + 0.5 }, radius, -90 + 36 * @as(f32, @floatFromInt(index)));
    }
    return points;
}

fn onCircle(center: Point, radius: f32, degrees: f32) Point {
    const radians = std.math.degreesToRadians(degrees);
    return .{ center[0] + radius * @cos(radians), center[1] + radius * @sin(radians) };
}

const testing = std.testing;

test "a stroke is solid along its line and empty away from it" {
    const across = comptime shapedMask(16, &.{line(&.{ .{ 2, 8.5 }, .{ 14, 8.5 } })});
    try testing.expectEqual(255, across[8 * 16 + 8]);
    try testing.expectEqual(0, across[4 * 16 + 8]);
    try testing.expectEqual(0, across[8 * 16 + 15]);
}

test "a stroke of one point is a dot" {
    const disc = comptime shapedMask(16, &.{dot(CENTER, 2)});
    try testing.expectEqual(255, disc[7 * 16 + 7]);
    try testing.expectEqual(0, disc[2 * 16 + 2]);
}

test "a box covers exactly the pixels it lies over" {
    const bar = comptime shapedMask(16, &.{box(2, 7.5, 14, 9)});
    try testing.expectEqual(128, bar[7 * 16 + 8]);
    try testing.expectEqual(255, bar[8 * 16 + 2]);
    try testing.expectEqual(0, bar[8 * 16 + 1]);
}

test "an outline is filled inside its edges" {
    const triangle = comptime shapedMask(16, &.{.{ .outline = &.{ .{ 4, 4 }, .{ 12, 4 }, .{ 8, 12 } } }});
    try testing.expectEqual(255, triangle[6 * 16 + 7]);
    try testing.expectEqual(0, triangle[10 * 16 + 4]);
    try testing.expectEqual(0, triangle[2 * 16 + 8]);
}

test "a line keeps its weight in a smaller glyph" {
    const full = comptime shapedMask(16, &.{line(&.{ .{ 8.5, 2 }, .{ 8.5, 14 } })});
    const small = comptime shapedMask(12, &.{line(&.{ .{ 8.5, 2 }, .{ 8.5, 14 } })});
    var full_ink: u32 = 0;
    for (full[8 * 16 ..][0..16]) |coverage| full_ink += coverage;
    var small_ink: u32 = 0;
    for (small[6 * 12 ..][0..12]) |coverage| small_ink += coverage;
    try testing.expect(small_ink * 10 >= full_ink * 9);
}
