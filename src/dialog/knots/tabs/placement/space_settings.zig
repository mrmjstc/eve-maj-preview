//! The settings of the thumbnail space picked on the Placement tab; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const spaces = @import("../../../../layout/spaces.zig");
const session = @import("../../session.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const glyphs = @import("../../glyphs.zig");
const region = @import("../../region.zig");
const desktop_picture = @import("../desktop_picture.zig");
const hotkey_groups = @import("../hotkey_groups.zig");
const preview_bench = @import("../preview_bench.zig");
const destination = @import("destination.zig");
const parts = @import("parts.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Tooltip = ui.component.Tooltip;
const Destination = destination.Destination;
const FillDirection = @FieldType(config.ThumbnailSpace, "direction");
const ProfileRef = session.Ref(config.Config);
const SpaceRef = session.Ref(config.ThumbnailSpace);
const Window = window_mod.Window;

// Apart from their rows' keys, which the row indexes for its own parts.
const CHIPS_KEY: ui.Key = .str("knots.placement.holds.groups");
const FILL_ORDER_KEY: ui.Key = .str("knots.placement.fill_order.ways");

/// A way to fill a space: its picture, and in English the way along a row or column, then the way to the next.
const FillOrder = struct { direction: FillDirection, glyph: glyphs.Glyph, name: []const u8 };

const FILL_ORDERS = [_]FillOrder{
    .{ .direction = .RowFirst_LTR_TTB, .glyph = .fill_rows_right_down, .name = "Rows \u{2192} \u{2193}" },
    .{ .direction = .RowFirst_RTL_TTB, .glyph = .fill_rows_left_down, .name = "Rows \u{2190} \u{2193}" },
    .{ .direction = .RowFirst_LTR_BTT, .glyph = .fill_rows_right_up, .name = "Rows \u{2192} \u{2191}" },
    .{ .direction = .RowFirst_RTL_BTT, .glyph = .fill_rows_left_up, .name = "Rows \u{2190} \u{2191}" },
    .{ .direction = .ColumnFirst_TTB_LTR, .glyph = .fill_columns_down_right, .name = "Columns \u{2193} \u{2192}" },
    .{ .direction = .ColumnFirst_TTB_RTL, .glyph = .fill_columns_down_left, .name = "Columns \u{2193} \u{2190}" },
    .{ .direction = .ColumnFirst_BTT_LTR, .glyph = .fill_columns_up_right, .name = "Columns \u{2191} \u{2192}" },
    .{ .direction = .ColumnFirst_BTT_RTL, .glyph = .fill_columns_up_left, .name = "Columns \u{2191} \u{2190}" },
};
comptime {
    std.debug.assert(FILL_ORDERS.len == std.enums.values(FillDirection).len);
}

/// A pill in a space's Holds row.
const Chip = struct {
    /// Already translated.
    label: []const u8,
    group: union(enum) {
        named: []const u8,
        /// Its index in hotkey_groups; it's named when clicked.
        unnamed: usize,
    },
};

pub fn show(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench) !void {
    const profile = window.session.profile();
    const items = profile.target.thumbnail_spaces.items;
    const kept = &window.kept.placement;
    const index = parts.pickedSpace(kept, items) orelse return;
    const space = profile.item("thumbnail_spaces", index);
    const held: ?Destination = .heldBy(space.target);
    const has_region = spaces.rect(space.target) != null;
    const name = desktop_picture.spaceNameWith(space.target, try window.bind.liveText(context, space, "name"));
    const description = if (held) |kind| switch (kind) {
        .unassigned => "Characters no other active space holds.",
        .login_screen => "Clients still at the login screen.",
    } else parts.Part.space.description();

    var inspector = try window.widgets.openInspector(context, kept.picker.sectionOf(.space), name, description, bench.settings_width);
    if (held == null or has_region) {
        const previous_name = window.widgets.useControlName(name);
        try window.bind.toggle(context, space, "enabled", "");
        _ = window.widgets.useControlName(previous_name);
    }
    try inspector.openRows(context);
    const room = bench.settings_width - 2 * style.SECTION_EDGE;
    if (held) |kind| {
        if (kind.spaceIn(items) != index) try window.widgets.note(context, .str("knots.placement.taker"), try takerText(context, items, kind));
        try regionRow(window, context, space.get("id"));
        // Login Screen taking unassigned characters would mix them with logins, so it's shown only to switch off.
        if (kind == .login_screen and space.get("takes_unassigned")) try takeRow(window, context, space, .unassigned);
        if (kind == .unassigned and Destination.login_screen.isOfferedBy(space.target, items)) try takeRow(window, context, space, .login_screen);
    } else {
        if (try nameRow(window, context, space, name)) {
            try inspector.close(context);
            kept.space_id = if (index + 1 < items.len) items[index + 1].id else items[index - 1].id;
            return profile.remove("thumbnail_spaces", index);
        }
        try regionRow(window, context, space.get("id"));
        try holdsRow(window, context, profile, space, room);
        try overlaps(context, items, index);
        for (std.enums.values(Destination)) |kind| {
            if (kind.isOfferedBy(space.target, items)) try takeRow(window, context, space, kind);
        }
    }
    try fillOrderRow(window, context, space, room);
    if (held != .login_screen) {
        window.widgets.describeRow("The Characters list's order, or this space's groups in order.");
        try window.bind.segmented(context, space, "order", "Order By", &.{ "Characters", "Hotkey Groups" });
    }
    window.widgets.describeRow("The gap between thumbnails in this space.");
    try window.bind.number(context, space, "spacing", "Spacing", .{ .unit = "px" });
    window.widgets.describeRow("Thumbnails stay at Size, even if there's room to grow.");
    try window.bind.toggle(context, space, "limit_to_thumbnail_size", "Cap Size at Thumbnail Size");
    try inspector.close(context);
}

/// Where a built-in space's characters go while it isn't placing them.
fn takerText(context: *ui.Frame, items: []const config.ThumbnailSpace, kind: Destination) ![]const u8 {
    const winner = kind.spaceIn(items) orelse return switch (kind) {
        .unassigned => lang.text("Unassigned characters are placed by hand."),
        .login_screen => lang.text("Logged-out characters are placed by hand."),
    };
    const shown = desktop_picture.spaceName(&items[winner]);
    return switch (kind) {
        .unassigned => try lang.format(context.arena(), "Unassigned characters go to '{space}'.", .{ .space = shown }),
        .login_screen => try lang.format(context.arena(), "Logged-out characters go to '{space}'.", .{ .space = shown }),
    };
}

/// Returns whether the space is to be removed.
fn nameRow(window: *Window, context: *ui.Frame, space: SpaceRef, shown_name: []const u8) !bool {
    const row = try window.widgets.openStackedBinding(context, .str("knots.placement.name"), "Name");
    try window.bind.textBox(context, space, "name", "e.g., Miners");
    const is_removed = try window.widgets.deleteButton(context, .str("knots.placement.remove"), try lang.format(context.arena(), "Remove {name}", .{ .name = shown_name }));
    try row.close(context);
    return is_removed;
}

fn regionRow(window: *Window, context: *ui.Frame, space_id: u32) !void {
    const current = region.rect(window.session, space_id);
    window.widgets.describeRowAs(if (current) |rect| try lang.format(context.arena(), "{width} \u{00D7} {height} at {x}, {y}", .{
        .width = rect.width(),
        .height = rect.height(),
        .x = rect.left,
        .y = rect.top,
    }) else lang.text("Not drawn yet"));
    const row = try window.widgets.openWrappingBinding(context, .str("knots.placement.region"), "Region");
    if (current != null and try widgets.glyphButton(context, .str("knots.placement.region.edit"), .pencil, "Edit", &style.add_button, false)) window.host.startRegionSelect(space_id, true);
    if (try widgets.glyphButton(context, .str("knots.placement.region.draw"), .crosshair, "Draw", &style.add_button, false)) window.host.startRegionSelect(space_id, false);
    if (current != null and try window.widgets.confirmCrossButton(context, .str("knots.placement.region.clear"), lang.text("Clear Region"), true)) region.clear(window.session, space_id);
    try row.close(context);
}

fn takeRow(window: *Window, context: *ui.Frame, space: SpaceRef, kind: Destination) !void {
    switch (kind) {
        .unassigned => {
            window.widgets.describeRow("Characters not in any space go here, after its own.");
            try window.bind.toggle(context, space, "takes_unassigned", "Move Unassigned to the End");
        },
        .login_screen => {
            window.widgets.describeRow("Characters at the login screen go here, after its own.");
            try window.bind.toggle(context, space, "takes_login_screen", "Move Logged-Out Characters to the End");
        },
    }
}

/// A pill per hotkey group, ticked while the space holds it; a name no group has stays until clicked off.
fn holdsRow(window: *Window, context: *ui.Frame, profile: ProfileRef, space: SpaceRef, room: f32) !void {
    const arena = context.arena();
    var chips: std.ArrayList(Chip) = .empty;
    for (profile.target.hotkey_groups.items, 0..) |group, group_index| {
        try chips.append(arena, if (group.name.len > 0) .{ .label = group.name, .group = .{ .named = group.name } } else .{
            .label = try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = group_index + 1 }),
            .group = .{ .unnamed = group_index },
        });
    }
    for (space.target.groups.items) |name| {
        if (profile.target.hasHotkeyGroupNamed(name)) continue;
        try chips.append(arena, .{ .label = try lang.format(arena, "{name} (no such group)", .{ .name = name }), .group = .{ .named = name } });
    }
    window.widgets.describeRow("Whose thumbnails go in this space.");
    const row = try window.widgets.openStackedBinding(context, .str("knots.placement.holds"), "Holds");
    const clicked = try chipRows(window, context, chips.items, space, room);
    try row.close(context);
    if (profile.target.hotkey_groups.items.len == 0) try window.widgets.cardNote(context, .str("knots.placement.holds.none"), "No hotkey groups yet: add some in the Hotkey Groups tab to put their characters in this space.", .toPage(.hotkey_groups));

    const name = switch ((clicked orelse return).group) {
        .named => |name| name,
        .unnamed => |group_index| try nameUnnamedGroup(arena, profile, group_index),
    };
    if (space.target.groupIndex(name)) |at| space.remove("groups", at) else space.appendString("groups", name);
}

/// As many to a line as fit `room`; returns the one clicked.
fn chipRows(window: *Window, context: *ui.Frame, chips: []const Chip, space: SpaceRef, room: f32) !?Chip {
    const rows = Rect{ .key = CHIPS_KEY, .style = &style.group_chip_rows };
    _ = try rows.open(context);
    var clicked: ?Chip = null;
    var line: ?Rect = null;
    var line_room: f32 = 0;
    for (chips, 0..) |chip, chip_index| {
        window.search.captureText(chip.label);
        const is_held = switch (chip.group) {
            .named => |name| space.target.groupIndex(name) != null,
            .unnamed => false,
        };
        const width = try chipWidth(context, chip.label, is_held);
        if (line == null or width > line_room) {
            if (line) |full| try full.close(context);
            line = .{ .key = CHIPS_KEY.indexed(1).indexed(chip_index), .style = &style.group_chip_row };
            _ = try line.?.open(context);
            line_room = room;
        }
        line_room -= width + style.GROUP_CHIP_GAP;
        if (try chipButton(context, CHIPS_KEY.indexed(2).indexed(chip_index), chip.label, is_held, room)) clicked = chip;
    }
    if (line) |last| try last.close(context);
    try rows.close(context);
    return clicked;
}

fn chipWidth(context: *ui.Frame, label: []const u8, is_held: bool) !f32 {
    const padding = comptime style.group_chip.padding.?;
    const check_width = if (is_held) style.GROUP_CHIP_CHECK_SIZE + style.group_chip.gap.? else 0;
    return padding.left() + check_width + @ceil(try widgets.textWidth(context, label, chipLabelStyle(is_held))) + padding.right();
}

fn chipButton(context: *ui.Frame, key: ui.Key, label: []const u8, is_held: bool, room: f32) !bool {
    const button = Button{ .key = key, .style = if (is_held) &style.group_chip_held else &style.group_chip };
    const response = try button.openResponse(context);
    try context.ui().setAccessibilityName(response.id, label);
    if (is_held) try context.e(Canvas{
        .key = widgets.partKey(key, .glyph),
        .commands = try glyphs.commands(context.arena(), .check, style.GROUP_CHIP_CHECK_SIZE, context.ui().theme.primary.value),
        .style = &style.group_chip_check,
    });
    const label_style = chipLabelStyle(is_held);
    const surround = try chipWidth(context, "", is_held);
    try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = try widgets.fittedText(context, label, label_style, room - surround), .style = label_style });
    try button.close(context);
    return response.clicked;
}

fn chipLabelStyle(is_held: bool) *const ui.Style {
    return if (is_held) &style.group_chip_label_held else &style.group_chip_label;
}

/// Spaces hold groups by name, so an unnamed group takes its chip's name, or the next free number.
fn nameUnnamedGroup(arena: std.mem.Allocator, profile: ProfileRef, group_index: usize) ![]const u8 {
    var number = group_index + 1;
    const name = while (true) : (number += 1) {
        const candidate = try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = number });
        if (!profile.target.hasHotkeyGroupNamed(candidate)) break candidate;
    };
    profile.item("hotkey_groups", group_index).set("name", name);
    return name;
}

/// Warns about each group of this space whose characters another space gets.
fn overlaps(context: *ui.Frame, items: []const config.ThumbnailSpace, index: usize) !void {
    for (items[index].groups.items, 0..) |name, held_index| {
        const winner_index = spaces.groupSpaceIn(items, name) orelse continue;
        if (winner_index == index) continue;
        const content = try lang.format(context.arena(), "Characters in '{group}' go to '{space}' instead.", .{ .group = name, .space = desktop_picture.spaceName(&items[winner_index]) });
        try widgets.boxedText(context, ui.Key.str("knots.placement.overlap").indexed(held_index), content, &style.hint_box, &style.hint_warning);
    }
}

fn fillOrderRow(window: *Window, context: *ui.Frame, space: SpaceRef, room: f32) !void {
    window.widgets.describeRow("Which way thumbnails fill the space.");
    const row = try window.widgets.openStackedBinding(context, .str("knots.placement.fill_order"), "Fill Order");
    const buttons = Rect{ .key = FILL_ORDER_KEY, .style = &style.fill_order_row };
    _ = try buttons.open(context);
    const width = @floor((room - style.FILL_ORDER_GAP * (FILL_ORDERS.len - 1)) / FILL_ORDERS.len);
    for (FILL_ORDERS, 0..) |order, index| {
        const name = lang.text(order.name);
        window.search.captureText(name);
        const is_picked = space.get("direction") == order.direction;
        const key = FILL_ORDER_KEY.indexed(index);
        const tip = Tooltip{ .key = key, .content = name };
        _ = try tip.open(context);
        const button = Button{ .key = widgets.partKey(key, .wrapped), .style = try widgets.withWidth(context, if (is_picked) &style.fill_order_selected else &style.fill_order, width) };
        const response = try button.openResponse(context);
        try context.ui().setAccessibilityName(response.id, name);
        const color = if (is_picked) style.INK_DARK else style.TEXT;
        try context.e(Canvas{ .key = widgets.partKey(key, .glyph), .commands = try glyphs.commands(context.arena(), order.glyph, glyphs.ICON_SIZE, color.value), .style = &style.row_glyph });
        try button.close(context);
        try tip.close(context);
        if (response.clicked) space.set("direction", order.direction);
    }
    try buttons.close(context);
    try row.close(context);
}
