//! Nine small buttons laid out as the places a text can take on a thumbnail; main thread only.
const std = @import("std");
const ui = @import("ui");
const types = @import("../../config/types.zig");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const lang = @import("../../lang/lang.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const TextPosition = types.TextPosition;

const COLUMN_COUNT = 3;
const POSITIONS = std.enums.values(TextPosition);
const NAMES: std.EnumArray(TextPosition, []const u8) = .init(.{
    .top_left = "Top Left",
    .top_center = "Top",
    .top_right = "Top Right",
    .left_center = "Left",
    .center = "Center",
    .right_center = "Right",
    .bottom_left = "Bottom Left",
    .bottom_center = "Bottom",
    .bottom_right = "Bottom Right",
});

/// Returns the place clicked, also when it's `selected`, which sets a dragged text back on it.
pub fn show(owner: *const widgets.Widgets, context: *ui.Frame, key: ui.Key, selected: TextPosition) !?TextPosition {
    const pad = Rect{ .key = key, .style = &style.position_pad };
    _ = try pad.open(context);
    var picked: ?TextPosition = null;
    // TextPosition's tags run in reading order.
    for (0..POSITIONS.len / COLUMN_COUNT) |line| {
        const row = Rect{ .key = key.indexed(1).indexed(line), .style = &style.position_pad_row };
        _ = try row.open(context);
        for (line * COLUMN_COUNT..(line + 1) * COLUMN_COUNT) |index| {
            const button = Button{ .key = key.indexed(2).indexed(index), .style = if (POSITIONS[index] == selected) &style.position_cell_selected else &style.position_cell };
            const response = try context.interact(button);
            try context.ui().setAccessibilityName(response.id, try owner.rowAction(context, lang.text(NAMES.get(POSITIONS[index]))));
            if (response.clicked) picked = POSITIONS[index];
        }
        try row.close(context);
    }
    try pad.close(context);
    return picked;
}
