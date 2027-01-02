//! A screen preview: every monitor in miniature, numbered and sized, with the caller's boxes drawn over them; main thread only.
const std = @import("std");
const ui = @import("ui");
const geometry = @import("../../util/geometry.zig");
const monitors = @import("../../layout/monitors.zig");
const screen_math = @import("screen_math.zig");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const lang = @import("../../lang/lang.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Canvas = ui.component.Canvas;
const DrawCmd = Canvas.DrawCmd;
const Box = screen_math.Box;

const MAX_WIDTH = 560;
const MAX_MONITORS = 16;
/// A thumbnail space, faint enough that the cells in it stand out.
pub const SPACE_TINT: Tint = .{ .fill_alpha = 0.12, .outline_alpha = 0.6 };
/// A thumbnail in a space.
pub const CELL_TINT: Tint = .{ .fill_alpha = 0.25, .outline_alpha = 0.6 };
const SAVED_POSITION_TINT: Tint = .{ .fill_alpha = 0.25, .outline_alpha = 1 };
/// Under a panel's dashes, so it stands off the monitor it's on.
const PANEL_FILL_ALPHA = 0.35;
/// Kept between a monitor's details and its box's sides, so a detail that won't fit is left out rather than touching them.
const DETAIL_MARGIN = 4;
/// The number's line, gap included.
const NUMBER_LINE_HEIGHT = 16;
/// A detail's line, gap included.
const DETAIL_LINE_HEIGHT = 13;
/// Between a box's sides and its name; less above and below in a box barely taller than the name.
const NAME_INSET = 5;
/// Between a box and the caption over or under it.
const CAPTION_GAP = 2;
/// Narrower than this, a cut name would be little more than its "...", so it's left out.
const MIN_CUT_NAME_WIDTH = 30;

/// How much room a preview takes; the desktop's shape decides which of its sides reaches the limit.
pub const Size = enum {
    /// Beside text, in a box of its own.
    tiny,
    small,
    /// Tall enough for names in most boxes.
    large,

    fn maxHeight(self: Size) f32 {
        return switch (self) {
            // A 16:9 desktop as wide as style.saved_position_map.
            .tiny => 91,
            .small => 120,
            .large => 270,
        };
    }
};

/// How strongly a box's one colour fills and outlines it.
pub const Tint = struct { fill_alpha: f32, outline_alpha: f32 };

/// A line of a monitor's label.
const Line = struct { text: []const u8, text_style: *const ui.Style };

/// What a monitor shows in its middle.
const MonitorLabel = struct {
    /// Lives in the frame arena.
    lines: []const Line,
    /// Just the lines' own area, rather than the whole monitor.
    box: Box,
};

/// A name in the corner of a box.
const Name = struct {
    /// Borrowed for the frame.
    text: []const u8,
    text_style: *const ui.Style,
    /// Just the text's own area, rather than the box it names.
    box: Box,
};

/// A monitor by the number its preview shows, and a point from that monitor's top left.
pub const MonitorPoint = struct { number: usize, x: i32, y: i32 };

/// Built and shown within one frame; its slices live in the frame arena, so there's nothing to free.
pub const ScreenMap = struct {
    key: ui.Key,
    frame: screen_math.Frame,
    commands: std.ArrayList(DrawCmd) = .empty,
    /// A later one is shown instead of an earlier one it would cover.
    names: std.ArrayList(Name) = .empty,
    /// Each monitor's box, primary first; borrows from the frame arena.
    screen_boxes: []const Box,
    /// Each monitor's size in desktop pixels, in screen_boxes' order; borrows from the frame arena.
    screen_sizes: []const geometry.Size,

    /// Draws the monitors, shrunk to fit their section; boxes added afterwards go over them.
    pub fn init(context: *ui.Frame, key: ui.Key, size: Size) !ScreenMap {
        return initIn(context, key, .{ try availableWidth(context, key), size.maxHeight() });
    }

    /// init filling as much of `room`, a width and a height, as the desktop's shape lets it.
    pub fn initIn(context: *ui.Frame, key: ui.Key, room: [2]f32) !ScreenMap {
        const arena = context.arena();
        const desktop = monitors.desktopRect();
        var map: ScreenMap = .{
            .key = key,
            .frame = .fit(desktop, room[0], room[1]),
            .screen_boxes = &.{},
            .screen_sizes = &.{},
        };
        var monitor_buffer: [MAX_MONITORS]geometry.Rect = undefined;
        var screens = monitors.monitorRects(&monitor_buffer);
        if (screens.len == 0) {
            monitor_buffer[0] = desktop;
            screens = monitor_buffer[0..1];
        }
        const screen_boxes = try arena.alloc(Box, screens.len);
        const screen_sizes = try arena.alloc(geometry.Size, screens.len);
        for (screens, screen_boxes, screen_sizes) |screen, *screen_box, *screen_size| {
            screen_box.* = map.frame.box(screen);
            screen_size.* = screen.size();
            try map.addBox(arena, screen_box.*, style.BACKGROUND.value, style.BORDER.value);
        }
        map.screen_boxes = screen_boxes;
        map.screen_sizes = screen_sizes;
        return map;
    }

    pub fn addBox(self: *ScreenMap, arena: std.mem.Allocator, box: Box, fill_color: [4]f32, line_color: [4]f32) !void {
        const x = box[0];
        const y = box[1];
        const width = box[2];
        const height = box[3];
        try self.commands.append(arena, .{ .fill_rect = .{ .x = x, .y = y, .w = width, .h = height, .color = fill_color } });
        try self.commands.append(arena, .{ .fill_rect = .{ .x = x, .y = y, .w = width, .h = 1, .color = line_color } });
        try self.commands.append(arena, .{ .fill_rect = .{ .x = x, .y = y + height - 1, .w = width, .h = 1, .color = line_color } });
        try self.commands.append(arena, .{ .fill_rect = .{ .x = x, .y = y + 1, .w = 1, .h = height - 2, .color = line_color } });
        try self.commands.append(arena, .{ .fill_rect = .{ .x = x + width - 1, .y = y + 1, .w = 1, .h = height - 2, .color = line_color } });
    }

    /// A saved position, outlined and faintly filled in the accent, alike on every tab that shows one.
    pub fn addSavedPosition(self: *ScreenMap, context: *ui.Frame, box: Box) !void {
        try self.addTinted(context.arena(), box, context.ui().theme.primary.value, SAVED_POSITION_TINT);
    }

    /// A box filled and outlined in one colour, whose own alpha is ignored.
    pub fn addTinted(self: *ScreenMap, arena: std.mem.Allocator, box: Box, color: [4]f32, tint: Tint) !void {
        var fill_color = color;
        fill_color[3] = tint.fill_alpha;
        var line_color = color;
        line_color[3] = tint.outline_alpha;
        try self.addBox(arena, box, fill_color, line_color);
    }

    /// What's picked: two pixels in `color`, one of them outside `box`.
    pub fn addOutline(self: *ScreenMap, arena: std.mem.Allocator, box: Box, color: [4]f32) !void {
        const no_fill: [4]f32 = @splat(0);
        try self.addBox(arena, box, no_fill, color);
        try self.addBox(arena, .{ box[0] - 1, box[1] - 1, box[2] + 2, box[3] + 2 }, no_fill, color);
    }

    /// An empty place, e.g. of a thumbnail that isn't open.
    pub fn addDashed(self: *ScreenMap, arena: std.mem.Allocator, box: Box, line_color: [4]f32) !void {
        try widgets.addDashes(arena, &self.commands, box, line_color);
    }

    /// A panel's window, dashed in `line_color` so it isn't mistaken for a thumbnail or a space.
    pub fn addPanel(self: *ScreenMap, arena: std.mem.Allocator, box: Box, line_color: [4]f32) !void {
        var fill_color = style.SURFACE.value;
        fill_color[3] = PANEL_FILL_ALPHA;
        try self.commands.append(arena, .{ .fill_rect = .{ .x = box[0], .y = box[1], .w = box[2], .h = box[3], .color = fill_color } });
        try self.addDashed(arena, box, line_color);
    }

    /// `text` in the top left of `box`, cut short to its width, or nothing if `box` is too small for it; borrows `text` for the frame.
    pub fn addName(self: *ScreenMap, context: *ui.Frame, box: Box, text: []const u8, text_style: *const ui.Style) !void {
        const line_height = try widgets.lineHeight(context, text_style);
        const spare_height = box[3] - line_height;
        if (spare_height < 0) return;
        const room = box[2] - 2 * NAME_INSET;
        const width = try widgets.textWidth(context, text, text_style);
        if (width > room and room < MIN_CUT_NAME_WIDTH) return;
        try self.names.append(context.arena(), .{
            .text = try widgets.fittedText(context, text, text_style, room),
            .text_style = text_style,
            .box = .{ box[0] + NAME_INSET, box[1] + @min(NAME_INSET, @floor(spare_height / 2)), @min(width, room), line_height },
        });
    }

    /// addName just over `box`, whose own corner something else has; under it or inside where the preview ends first.
    pub fn addCaption(self: *ScreenMap, context: *ui.Frame, box: Box, text: []const u8, text_style: *const ui.Style) !void {
        const line_height = try widgets.lineHeight(context, text_style);
        const below = box[1] + box[3] + CAPTION_GAP;
        const top = if (box[1] >= line_height + CAPTION_GAP) box[1] - line_height - CAPTION_GAP else if (below + line_height <= self.frame.height) below else return self.addName(context, box, text, text_style);
        const width = @min(try widgets.textWidth(context, text, text_style), self.frame.width);
        try self.names.append(context.arena(), .{
            .text = try widgets.fittedText(context, text, text_style, self.frame.width),
            .text_style = text_style,
            // A narrow box at the right edge has its caption end there instead.
            .box = .{ @max(0, @min(box[0], self.frame.width - width)), top, width, line_height },
        });
    }

    /// The mouse on the preview while it's over it, else null; measured last frame.
    pub fn mousePoint(self: *const ScreenMap, ui_state: *ui.UI) !?[2]f32 {
        // Asked for every frame, as knots only measures what has this state.
        const box = (try ui_state.state.getOrCreate(.measured, ui_state.allocator, self.key.hash())).box;
        if (box.w() == 0 or !ui_state.isHoveredWithin(self.key.hash())) return null;
        const mouse = ui_state.input.mouse_pos;
        return .{ @as(f32, @floatCast(mouse[0])) - box.x(), @as(f32, @floatCast(mouse[1])) - box.y() };
    }

    /// Centred in its section; `is_interactive` lets the caller read clicks on `key`.
    pub fn show(self: *const ScreenMap, context: *ui.Frame, is_interactive: bool) !void {
        const arena = context.arena();
        const map_style = try arena.create(ui.Style);
        map_style.* = .{ .width = .fixed(self.frame.width), .height = .fixed(self.frame.height) };
        const centered = Rect{ .key = self.key.indexed(1), .style = &style.screen_map_row };
        _ = try centered.open(context);
        const canvas = Canvas{ .key = self.key, .commands = self.commands.items, .style = map_style, .interactive = is_interactive };
        _ = try canvas.open(context);
        const names = try self.shownNames(arena);
        const label_base = self.key.indexed(2);
        for (self.screen_boxes, 0..) |box, screen_index| {
            const label = try self.monitorLabel(context, screen_index);
            if (isUnderName(label.box, names)) continue;
            const label_key = label_base.indexed(screen_index);
            const label_style = try arena.create(ui.Style);
            label_style.* = style.monitor_label.with(.{ .offset = .{ box[0], box[1] }, .width = .fixed(box[2]), .height = .fixed(box[3]) });
            const lines = Rect{ .key = label_key, .style = label_style };
            _ = try lines.open(context);
            for (label.lines, 1..) |line, line_index| {
                try context.e(Text{ .selectable = false, .key = label_key.indexed(line_index), .content = line.text, .style = line.text_style });
            }
            try lines.close(context);
        }
        const name_base = self.key.indexed(3);
        for (names, 0..) |name, name_index| {
            const name_style = try arena.create(ui.Style);
            name_style.* = name.text_style.with(.{ .offset = .{ name.box[0], name.box[1] } });
            try context.e(Text{ .selectable = false, .key = name_base.indexed(name_index), .content = name.text, .style = name_style });
        }
        try canvas.close(context);
        try centered.close(context);
    }

    /// The names that don't run into one added after them.
    fn shownNames(self: *const ScreenMap, arena: std.mem.Allocator) ![]const Name {
        var shown: std.ArrayList(Name) = .empty;
        var remaining = std.mem.reverseIterator(self.names.items);
        while (remaining.next()) |name| {
            if (!isUnderName(name.box, shown.items)) try shown.append(arena, name);
        }
        return shown.items;
    }

    fn isUnderName(box: Box, names: []const Name) bool {
        for (names) |name| {
            if (screen_math.overlaps(box, name.box)) return true;
        }
        return false;
    }

    /// The monitor's number, then its size and Primary while they fit its box, so a small box shows only what fits.
    fn monitorLabel(self: *const ScreenMap, context: *ui.Frame, screen_index: usize) !MonitorLabel {
        const arena = context.arena();
        const box = self.screen_boxes[screen_index];
        const size = self.screen_sizes[screen_index];
        const details = [_][]const u8{ try arena.print("{d}\u{00D7}{d}", .{ size.width, size.height }), lang.text("Primary") };
        const is_primary_of_several = screen_index == 0 and self.screen_boxes.len > 1;
        const wanted_details = if (is_primary_of_several) &details else details[0..1];

        var lines: std.ArrayList(Line) = .empty;
        const number: Line = .{ .text = try arena.print("{d}", .{screen_index + 1}), .text_style = &style.monitor_label_text };
        try lines.append(arena, number);
        var width = try widgets.textWidth(context, number.text, number.text_style);
        var height: f32 = NUMBER_LINE_HEIGHT;
        for (wanted_details) |text| {
            const detail: Line = .{ .text = text, .text_style = &style.monitor_detail_text };
            const detail_width = try widgets.textWidth(context, detail.text, detail.text_style);
            if (height + DETAIL_LINE_HEIGHT > box[3] or detail_width > box[2] - 2 * DETAIL_MARGIN) break;
            try lines.append(arena, detail);
            width = @max(width, detail_width);
            height += DETAIL_LINE_HEIGHT;
        }
        return .{ .lines = lines.items, .box = .{ box[0] + (box[2] - width) / 2, box[1] + (box[3] - height) / 2, width, height } };
    }

    /// Its row's width, measured last frame, up to MAX_WIDTH; MAX_WIDTH until the row has been laid out once.
    fn availableWidth(context: *ui.Frame, key: ui.Key) !f32 {
        const ui_state = context.ui();
        const row_key = key.indexed(1);
        const measured = try ui_state.state.getOrCreate(.measured, ui_state.allocator, row_key.hash());
        if (measured.box.w() > 0) return @min(measured.box.w(), MAX_WIDTH);
        context.requestRedraw();
        return MAX_WIDTH;
    }
};

/// Which monitor `point`, in desktop pixels, is on; null off all of them.
pub fn monitorPoint(point: geometry.Point) ?MonitorPoint {
    var monitor_buffer: [MAX_MONITORS]geometry.Rect = undefined;
    for (monitors.monitorRects(&monitor_buffer), 1..) |screen, number| {
        if (screen.containsPoint(point)) return .{ .number = number, .x = point.x - screen.left, .y = point.y - screen.top };
    }
    return null;
}
