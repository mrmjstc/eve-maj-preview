//! The Appearance tab's System Colors section: a colour per solar system, or per name pattern; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const color_convert = @import("../color_convert.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const ProfileRef = session.Ref(config.Config);
const Window = window_mod.Window;

const UNNAMED = "New System Color";

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: selection.Selection = .{},
};

/// Both thumbnails and the client list colour system names by these.
pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const count = profile.target.system_colors.items.len;
    const section = try window.widgets.openSection(context, "System Colors", "Give chosen solar systems' names their own color on thumbnails and in the client list.", if (count == 0) &style.section else &style.card_columns_fit);
    if (count == 0) {
        if (try window.widgets.emptyListRow(context, .src(@src()), "No system colors yet.", "Add System Color")) addEntry(window, context, profile);
        try section.close(context);
        return;
    }
    window.kept.system_colors.selected.clamp(count);
    try roster(window, context, profile);
    try detail(window, context, profile, window.kept.system_colors.selected.index);
    try section.close(context);
}

/// System Colors is the tab's last section, so scrolling to the end shows the new colour's details.
fn addEntry(window: *Window, context: *ui.Frame, profile: ProfileRef) void {
    const added = profile.append("system_colors", .blank) orelse return;
    window.kept.system_colors.selected.index = added.index;
    window.widgets.scrollToEnd(context, widgets.TAB_CONTENT_KEY);
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const entries = profile.target.system_colors.items;
    const list = try window.widgets.openCardRoster(context, .str("knots.system_color.roster"), true);
    const arena = context.arena();
    for (entries, 0..) |entry, index| {
        const row: roster_mod.Row = try .open(&window.widgets, context, ui.Key.str("knots.system_color.row").indexed(index), index == window.kept.system_colors.selected.index, null);
        if (row.is_picked) window.kept.system_colors.selected.index = index;
        const dot_style = try arena.create(ui.Style);
        dot_style.* = style.space_dot.with(.{ .background = color_convert.solid(entry.color) });
        try context.e(Rect{ .key = ui.Key.str("knots.system_color.dot").indexed(index), .style = dot_style });
        try row.close(context, try rowName(window, context, profile, index), style.SPACE_DOT_SIZE, .{});
    }
    if (try list.close(context, .{ .add_label = "Add System Color" }) == .add) addEntry(window, context, profile);
}

fn rowName(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, profile.item("system_colors", index), "system_name");
    return if (name.len > 0) name else lang.text(UNNAMED);
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const entry = profile.item("system_colors", index);
    const card = try window.widgets.openSubsection(context, .str("knots.system_color.detail"), "", "");
    const removed = try window.bind.textWithRemove(context, entry, "system_name", "Systems", "e.g. Jita, J######");
    const color_row = try window.widgets.openBinding(context, ui.Key.str("knots.system_color.color").indexed(index), "Color");
    try window.bind.colorBox(context, entry, "color");
    try color_row.close(context);
    try window.widgets.hintText(context, .src(@src()), "The color these systems' names are drawn in; it beats Unique System Colors.");
    // Always shown, unlike a field hint: the wildcards are easy to miss otherwise.
    try window.widgets.paragraph(context, .src(@src()), "Separate names with commas. Wildcards: * any text, ? one character, # one digit, so J###### is every wormhole. Exact names beat wildcards.");
    try card.close(context);

    if (removed) {
        profile.remove("system_colors", index);
        window.kept.system_colors.selected.afterRemove(index, profile.target.system_colors.items.len);
    }
}
