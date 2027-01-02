//! A master list's rows, each clicked to select what the details beside the list show; main thread only.
const ui = @import("ui");
const key_list = @import("../../config/key_list.zig");
const glyphs = @import("glyphs.zig");
const hotkey = @import("hotkey.zig");
const style = @import("style.zig");
const widgets_mod = @import("widgets.zig");

const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const KeyList = key_list.KeyList;

/// What follows the name: a word or a hotkey.
pub const Badge = struct {
    /// Empty for none.
    text: []const u8 = "",
    is_warning: bool = false,
    /// Drawn as key caps.
    keys: KeyList = .empty,
    /// Another action's, after `keys`, e.g. cycling forward after backward.
    more_keys: KeyList = .empty,
    /// Of both, those bound to something else too; borrowed for the frame.
    conflicts: []const u32 = &.{},

    fn textStyle(self: Badge, is_selected: bool) *const ui.Style {
        if (self.is_warning) return &style.roster_badge_warning;
        return if (is_selected) &style.roster_badge_selected else &style.roster_badge;
    }
};

/// Open from `open` until `close`; between them the caller draws what leads the name, e.g. a dot or portrait.
pub const Row = struct {
    /// Borrows the window's, which fits the roster to the row's name.
    widgets: *widgets_mod.Widgets,
    button: Button,
    is_selected: bool,
    /// Clicked while another row was selected; the caller selects this one.
    is_picked: bool,
    /// Set before `close` to gray the name of something switched off.
    is_off: bool = false,
    /// Set before `close` for a line under the name; already translated, borrowed for the frame.
    detail: []const u8 = "",

    /// `lifted_style` while it's being dragged, otherwise the roster's own.
    pub fn open(widgets: *widgets_mod.Widgets, context: *ui.Frame, key: ui.Key, is_selected: bool, lifted_style: ?*const ui.Style) !Row {
        const button = Button{ .key = key, .style = lifted_style orelse rowStyle(is_selected) };
        const response = try widgets_mod.openRosterRow(context, button);
        // A click on the row's delete button counts as one on the row too.
        const is_delete_clicked = context.ui().leftClicked(widgets_mod.rowDeleteKey(key).hash(), .within);
        const is_picked = response.clicked and !is_selected and !is_delete_clicked;
        if (is_picked) {
            widgets.disarmConfirm();
            context.requestRedraw();
        }
        return .{ .widgets = widgets, .button = button, .is_selected = is_selected, .is_picked = is_picked };
    }

    /// The dots of a row that's dragged to reorder its list, style.ROSTER_GRIP_WIDTH wide.
    pub fn showGrip(self: Row, context: *ui.Frame) !void {
        const box = Rect{ .key = widgets_mod.partKey(self.button.key, .grip), .style = &style.roster_grip_box };
        _ = try box.open(context);
        try context.e(Canvas{ .key = widgets_mod.partKey(self.button.key, .glyph), .commands = try glyphs.commands(context.arena(), .grip, glyphs.TAB_SIZE, style.MUTED.value), .style = &style.roster_grip });
        try box.close(context);
    }

    /// Draws `name`, `badge` and a delete button, then closes the row; returns whether deleting its item was confirmed.
    /// `lead_width`: what the caller drew before them, 0 for nothing.
    pub fn close(self: Row, context: *ui.Frame, name: []const u8, lead_width: f32, badge: Badge) !bool {
        const key = self.button.key;
        self.widgets.search.captureText(name);
        try context.ui().setAccessibilityName(key.hash(), name);
        const label = Text{
            .selectable = false,
            .key = widgets_mod.partKey(key, .label),
            .content = name,
            .style = nameStyle(.{ .is_selected = self.is_selected, .is_off = self.is_off }),
        };
        if (self.detail.len > 0) {
            const lines = Rect{ .key = widgets_mod.partKey(key, .column), .style = &style.roster_lines };
            _ = try lines.open(context);
            try context.e(label);
            try context.e(Text{ .selectable = false, .key = widgets_mod.partKey(key, .detail), .content = self.detail, .style = &style.row_hint });
            try lines.close(context);
        } else {
            try context.e(label);
        }
        var badge_width: f32 = 0;
        if (badge.text.len > 0) {
            const text_style = badge.textStyle(self.is_selected);
            try context.e(Text{ .selectable = false, .key = widgets_mod.partKey(key, .badge), .content = badge.text, .style = text_style });
            badge_width = try widgets_mod.textWidth(context, badge.text, text_style);
        }
        const key_lists = [_]KeyList{ badge.keys, badge.more_keys };
        var shown_count: f32 = 0;
        var compact_width: f32 = 0;
        for (key_lists) |keys| {
            shown_count += @floatFromInt(@intFromBool(!keys.isEmpty()));
            compact_width += try hotkey.compactWidth(context, keys);
        }
        const one_line_room = try widgets_mod.rosterBadgeRoom(context, name, .one, lead_width);
        // Caps are only worth shrinking for a name they can keep on one line.
        const keys_room = if (compact_width <= one_line_room) one_line_room else try widgets_mod.rosterBadgeRoom(context, name, .two, lead_width);
        for (key_lists, 1..) |keys, index| {
            if (keys.isEmpty()) continue;
            const room = keys_room / shown_count;
            if (badge_width > 0) badge_width += comptime style.roster_row.gap.?;
            badge_width += try hotkey.showKeys(context, widgets_mod.partKey(key, .keycap).indexed(index), keys, badge.conflicts, room);
        }
        try self.widgets.fitRosterRow(context, name, lead_width, badge_width);
        const is_deleted = try self.widgets.rowDeleteButton(context, key, name);
        try self.button.close(context);
        return is_deleted;
    }
};

/// What a dragged row's lifted style is built on.
pub fn rowStyle(is_selected: bool) *const ui.Style {
    return if (is_selected) &style.roster_row_selected else &style.roster_row;
}

fn nameStyle(row: struct { is_selected: bool, is_off: bool }) *const ui.Style {
    if (row.is_selected) return &style.roster_name_selected;
    return if (row.is_off) &style.roster_name_off else &style.roster_name;
}
