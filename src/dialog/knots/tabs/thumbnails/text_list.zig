//! The Texts page's list: every text a thumbnail can show, each picked by its name and turned on by its switch; main thread only.
const std = @import("std");
const ui = @import("ui");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const thumbnail_texts = @import("../thumbnail_texts.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

pub const TITLE = "Text Overlays";
const ALL_TEXTS = "All Texts";
const GROUPS = [_]Group{
    .{ .heading = "CLIENT", .parts = &.{ .character_name, .system_name, .group_badge, .session_timer, .alert } },
    .{ .heading = "RATES AND PC", .parts = &.{ .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate, .resource_usage, .ping } },
};
/// What the list holds beside its names.
const CHROME_WIDTH = blk: {
    const card_padding = style.text_list.padding.?;
    const row_padding = style.part_row.padding.?;
    const button_padding = style.text_row_button.padding.?;
    const surround = card_padding.left() + card_padding.right() + 2 * style.text_list.border_width.?.max() + row_padding.left() + row_padding.right() + button_padding.left() + button_padding.right();
    break :blk surround + style.PART_DOT_SIZE + style.text_row_button.gap.? + style.part_row.gap.? + style.SWITCH_WIDTH;
};

const Group = struct {
    /// English.
    heading: []const u8,
    parts: []const chips.Part,
};

/// Fits every text's name in the chosen language.
pub fn width(context: *ui.Frame) !f32 {
    var widest: f32 = try widgets.textWidth(context, lang.text(ALL_TEXTS), &style.part_row_label_selected);
    for (std.enums.values(chips.Part)) |part| widest = @max(widest, try widgets.textWidth(context, lang.text(chips.CHIPS.get(part).label), &style.part_row_label_selected));
    return std.math.clamp(@ceil(widest) + CHROME_WIDTH, style.TEXT_LIST_WIDTH, style.TEXT_LIST_MAX_WIDTH);
}

/// `list_width`: what `width` returned this frame.
pub fn show(window: *Window, context: *ui.Frame, list_width: f32) !void {
    const key: ui.Key = .str("knots.text_list");
    const column = Rect{ .key = key, .style = try widgets.withWidth(context, &style.section_block_fill, list_width) };
    _ = try column.open(context);
    try masterSwitch(window, context);
    const card = Rect{ .key = key.indexed(1), .style = &style.text_list };
    _ = try card.open(context);
    const rows = try window.widgets.openScrollPane(context, key.indexed(2), style.roster_scroll);
    var lit: ?chips.Part = null;
    _ = try textRow(window, context, null, list_width);
    for (GROUPS, 0..) |group, index| {
        const heading = Rect{ .key = key.indexed(3).indexed(index), .style = &style.text_list_heading };
        _ = try heading.open(context);
        try context.e(Text{ .selectable = false, .key = heading.key.indexed(1), .content = lang.text(group.heading), .style = &style.tab_category_text });
        try heading.close(context);
        for (group.parts) |part| {
            if (try textRow(window, context, part, list_width)) lit = part;
        }
    }
    try rows.close(context);
    try card.close(context);
    try column.close(context);
    if (window.stage.lit != lit) {
        window.stage.lit = lit;
        context.requestRedraw();
    }
}

/// Every text's, at the end of the list's heading.
fn masterSwitch(window: *Window, context: *ui.Frame) !void {
    const line = Rect{ .key = .src(@src()), .style = &style.section_title_row };
    _ = try line.open(context);
    const title = lang.text(TITLE);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = title, .style = &style.heading });
    try context.e(Rect{ .key = .src(@src()), .style = &style.spacer });
    const previous_name = window.widgets.useControlName(title);
    defer _ = window.widgets.useControlName(previous_name);
    try window.bind.switchBox(context, window.session.profile().child("thumbnail"), "show_text");
    try line.close(context);
}

/// A dot in the text's colour, hollow while it's off, its name and its switch; returns whether the cursor is on it.
/// `part`: null for All Texts, which has no switch.
fn textRow(window: *Window, context: *ui.Frame, part: ?chips.Part, list_width: f32) !bool {
    const kept = &window.kept.thumbnail_texts;
    const look: chips.ListLook = if (part) |known| chips.listLook(window, known) else .{ .is_shown = true, .color = null };
    const key = ui.Key.str("knots.text_list.row").indexed(if (part) |known| @as(usize, @backingInt(known)) + 1 else 0);
    const is_selected = kept.selected == part;
    const is_lit = context.ui().isHoveredWithin(key.hash());
    const row = Rect{ .key = key, .interactive = true, .style = if (is_selected) &style.part_row_selected else if (is_lit) &style.part_row_lit else &style.part_row };
    _ = try row.open(context);

    const name = lang.text(if (part) |known| chips.CHIPS.get(known).label else ALL_TEXTS);
    const button = Button{ .key = key.indexed(20), .style = &style.text_row_button };
    const response = try widgets.openRosterRow(context, button);
    try context.ui().setAccessibilityName(response.id, name);
    const dot = try context.arena().create(ui.Style);
    dot.* = if (look.is_shown) style.part_dot.with(.{ .background = if (look.color) |color| color_convert.solid(color) else .{ .color = style.TEXT_SECONDARY } }) else style.part_dot_off;
    try context.e(Rect{ .key = button.key.indexed(20), .style = dot });
    const is_found = thumbnail_texts.matches(window, part);
    const label_style = if (is_selected) &style.part_row_label_selected else if (look.is_shown and is_found) &style.part_row_label else &style.part_row_label_off;
    try context.e(Text{ .selectable = false, .key = button.key.indexed(21), .content = try widgets.fittedText(context, name, label_style, list_width - CHROME_WIDTH), .style = label_style });
    try button.close(context);

    if (part) |known| {
        const previous_name = window.widgets.useControlName(name);
        defer _ = window.widgets.useControlName(previous_name);
        switch (known) {
            inline else => |text_part| try chips.showSwitch(window, context, text_part),
        }
    }
    try row.close(context);
    if (response.clicked) kept.select(context, part);
    return is_lit;
}
