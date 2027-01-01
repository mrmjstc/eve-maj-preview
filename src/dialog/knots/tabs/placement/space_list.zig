//! The Placement tab's list of thumbnail spaces: the user's own, dragged into the order they win in, then the built-in ones; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const spaces = @import("../../../../layout/spaces.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const space_hues = @import("../../space_hues.zig");
const desktop_picture = @import("../desktop_picture.zig");
const preview_bench = @import("../preview_bench.zig");
const destination = @import("destination.zig");
const parts = @import("parts.zig");
const stage = @import("stage.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Destination = destination.Destination;
const GridRow = preview_bench.GridRow;
const ThumbnailSpace = config.ThumbnailSpace;
const Window = window_mod.Window;

/// The user's own, indexed from the first of them, as ReorderList counts only rows that move.
const ROW_KEY: ui.Key = .str("knots.placement.space");
const BUILT_IN_ROW_KEY: ui.Key = .str("knots.placement.built_in_space");
const PANE_KEY: ui.Key = .str("knots.placement.spaces");
/// With more, they scroll.
const MOST_SHOWN = 6;
/// What a row's switch indexes its Ref by on top of the space's own index, so it isn't keyed as the one over the settings.
const SWITCH_INDEX = spaces.MAX_SPACES;

/// What's become of a space, in its row.
const Note = struct {
    /// Already translated.
    text: []const u8 = "",
    is_warning: bool = false,
};

/// What every row needs, the same for all of them.
const List = struct {
    window: *Window,
    items: []const ThumbnailSpace,
    /// Indexed like `items`.
    hues: []const u32,
    row_width: f32,
    /// The space under the cursor, found as the rows are drawn.
    lit_space_id: ?u32 = null,

    /// `lifted_style`: while the row is being dragged, else null.
    fn row(self: *List, context: *ui.Frame, key: ui.Key, index: usize, lifted_style: ?*const ui.Style) !void {
        const window = self.window;
        const space = &self.items[index];
        const is_built_in = space.specialName() != null;
        var ref = window.session.profile().item("thumbnail_spaces", index);
        const name = desktop_picture.spaceNameWith(space, try window.bind.liveText(context, ref, "name"));
        window.search.captureText(name);
        // A built-in space does nothing until it has a region, so there's nothing to switch.
        const has_switch = !is_built_in or spaces.rect(space) != null;
        const note = try self.noteOn(context, index);
        const note_style = if (note.is_warning) &style.part_row_note_warning else &style.part_row_note;
        const note_room = if (note.text.len == 0) 0 else @min(@ceil(try widgets.textWidth(context, note.text, note_style)), self.row_width / 2);
        const picker = &window.kept.placement.picker;
        const grid_row: GridRow = try .open(context, key, .{
            .name = name,
            .look = .{ .is_shown = space.enabled or !has_switch, .color = self.hues[index] },
            .is_selected = isPicked(window, space),
            .is_found = window.search.sectionMatches(picker.sectionOf(.space).hash()),
            .width = self.row_width,
            .end_width = (if (has_switch) preview_bench.SWITCH_ROOM else 0) + if (note_room > 0) note_room + style.part_row.gap.? else 0,
            .has_grip = !is_built_in,
            .lifted_style = lifted_style,
        });
        if (note_room > 0) try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .badge), .content = try widgets.fittedText(context, note.text, note_style, note_room), .style = note_style });
        if (has_switch) {
            ref.index += SWITCH_INDEX;
            const previous_name = window.widgets.useControlName(name);
            try window.bind.toggle(context, ref, "enabled", "");
            _ = window.widgets.useControlName(previous_name);
        }
        try grid_row.close(context);
        if (grid_row.is_clicked) stage.pickSpace(window, context, space.id);
        if (grid_row.is_lit) self.lit_space_id = space.id;
    }

    fn noteOn(self: *const List, context: *ui.Frame, index: usize) !Note {
        const space = &self.items[index];
        const has_region = spaces.rect(space) != null;
        const held = Destination.heldBy(space) orelse return if (space.enabled and !has_region) .{ .text = lang.text("No region"), .is_warning = true } else .{};
        if (has_region) return .{};
        const taker = held.spaceIn(self.items) orelse return .{ .text = lang.text("Placed by hand") };
        return .{ .text = try lang.format(context.arena(), "At the end of {space}", .{ .space = desktop_picture.spaceName(&self.items[taker]) }) };
    }
};

/// A column of `card`'s, `width` wide, with Add Space under its rows.
pub fn show(window: *Window, context: *ui.Frame, card: preview_bench.Grid, index: usize, width: f32) !void {
    const profile = window.session.profile();
    const items = profile.target.thumbnail_spaces.items;
    const column = try card.openColumn(context, index, parts.SPACE_GROUP.heading, width);
    const pane = try window.widgets.openScrollPane(context, PANE_KEY, style.preview_part_scroll);
    var list: List = .{
        .window = window,
        .items = items,
        .hues = try space_hues.colors(context.arena(), items),
        .row_width = if (items.len > MOST_SHOWN) width - style.ROW_SCROLLBAR_GUTTER else width,
    };
    const built_in_count = parts.builtInCount(items);
    const own_count = items.len - built_in_count;
    var order: widgets.ReorderList = .begin(&window.widgets, context, ROW_KEY, own_count, 0);
    for (0..own_count) |position| {
        const key = ROW_KEY.indexed(position);
        try window.widgets.reorderRowByHandle(context, ROW_KEY, position, GridRow.nameKey(key));
        if (try order.next(context, position)) try list.row(context, key, built_in_count + position, null);
    }
    if (try order.end(context)) |lifted| {
        const line_style = GridRow.lineStyle(.{ .is_selected = isPicked(window, &items[built_in_count + lifted]), .is_lit = true });
        try list.row(context, ROW_KEY.indexed(lifted), built_in_count + lifted, try order.liftedStyle(context, pane.content.key, line_style));
    }
    for (0..built_in_count) |built_in_index| try list.row(context, BUILT_IN_ROW_KEY.indexed(built_in_index), built_in_index, null);
    try pane.close(context);

    const foot = Rect{ .key = .str("knots.placement.spaces.foot"), .style = &style.preview_part_foot };
    _ = try foot.open(context);
    const is_adding = try widgets.glyphButton(context, .str("knots.placement.spaces.add"), .add, "Add Space", &style.heading_button, items.len >= spaces.MAX_SPACES);
    try foot.close(context);
    try column.close(context);

    if (window.placement.lit_space_id != list.lit_space_id) {
        window.placement.lit_space_id = list.lit_space_id;
        context.requestRedraw();
    }
    if (window.widgets.reorderFinish(context, ROW_KEY, own_count)) |moved| profile.move("thumbnail_spaces", built_in_count + moved.from_index, built_in_count + moved.before_index);
    if (!is_adding) return;
    const added = profile.append("thumbnail_spaces", .{ .name = lang.text("New Space") }) orelse return;
    stage.pickSpace(window, context, added.get("id"));
    window.widgets.scrollToEnd(context, PANE_KEY);
}

fn isPicked(window: *const Window, space: *const ThumbnailSpace) bool {
    const kept = &window.kept.placement;
    return kept.picker.selected == .space and kept.space_id == space.id;
}
