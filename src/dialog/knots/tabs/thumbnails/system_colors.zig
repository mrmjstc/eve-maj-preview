//! The Texts page's System Colors card, under the system name's settings: a colour per solar system, or per name pattern; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const session = @import("../../session.zig");
const bind = @import("../../bind.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const ProfileRef = session.Ref(config.Config);
const Window = window_mod.Window;

pub const TITLE = "System Colors";
pub const PLACE: widgets.Place = .{ .page = .thumbnail_texts, .section = widgets.sectionKey(TITLE) };
const ROW_KEY: ui.Key = .str("knots.system_color.row");
const UNNAMED = "New System Color";

/// Both thumbnails and the Client List colour system names by these; `pane` is what the rows scroll in.
pub fn show(window: *Window, context: *ui.Frame, pane: ui.Key) !void {
    const profile = window.session.profile();
    const count = profile.target.system_colors.items.len;
    const card = try window.widgets.openCard(context, TITLE, .{ .button = .{ .label = "Add System" } });
    if (card.is_button_clicked) try addEntry(window, context, profile, pane);
    var removed_index: ?usize = null;
    for (0..count) |index| {
        if (try entryRow(window, context, profile, index)) removed_index = index;
    }
    const note = if (count > 0) "Separate with commas. * is any text, ? one character, # one digit." else "Give chosen systems' names their own color.";
    try window.widgets.cardNote(context, .str("knots.system_color.note"), note, null);
    try card.close(context);
    if (removed_index) |index| profile.remove("system_colors", index);
}

/// Returns whether remove was clicked.
fn entryRow(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !bool {
    const arena = context.arena();
    const key = ROW_KEY.indexed(index);
    const entry = profile.item("system_colors", index);
    const row = Rect{ .key = key, .style = if (index == 0) &style.item_row else &style.item_row_divided };
    _ = try row.open(context);
    const typed = try window.bind.liveText(context, entry, "system_name");
    const name = if (typed.len > 0) typed else lang.text(UNNAMED);
    window.search.captureText(name);
    const previous_name = window.widgets.useControlName(lang.text("Systems"));
    try window.bind.textBox(context, entry, "system_name", "e.g. Jita, J######");
    _ = window.widgets.useControlName(try lang.format(arena, "Color for {name}", .{ .name = name }));
    try window.bind.colorBox(context, entry, "color");
    _ = window.widgets.useControlName(previous_name);
    const is_removed = try widgets.crossButton(context, key.indexed(1), try lang.format(arena, "Remove {name}", .{ .name = name }));
    try row.close(context);
    return is_removed;
}

/// Ready to type into, and in sight.
fn addEntry(window: *Window, context: *ui.Frame, profile: ProfileRef, pane: ui.Key) !void {
    const added = profile.append("system_colors", .blank) orelse return;
    window.widgets.scrollToEnd(context, pane);
    try widgets.focusTextInput(context, bind.boxKey(added, "system_name"), 0);
}
