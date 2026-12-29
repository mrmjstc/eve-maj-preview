//! A master list's rows, each clicked to select what the details beside the list show; main thread only.
const std = @import("std");
const ui = @import("ui");
const key_list = @import("../../config/key_list.zig");
const hotkey = @import("hotkey.zig");
const style = @import("style.zig");
const widgets_mod = @import("widgets.zig");

const Button = ui.component.Button;
const Text = ui.component.Text;
const KeyList = key_list.KeyList;

/// What follows the name: a word or a hotkey.
pub const Badge = struct {
    /// Empty for none.
    text: []const u8 = "",
    is_warning: bool = false,
    /// Drawn as key caps.
    keys: KeyList = .empty,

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

    /// `lifted_style` while it's being dragged, otherwise the roster's own.
    pub fn open(widgets: *widgets_mod.Widgets, context: *ui.Frame, key: ui.Key, is_selected: bool, lifted_style: ?*const ui.Style) !Row {
        const button = Button{ .key = key, .style = lifted_style orelse rowStyle(is_selected) };
        const is_picked = (try widgets_mod.openRosterRow(context, button)).clicked and !is_selected;
        if (is_picked) context.requestRedraw();
        return .{ .widgets = widgets, .button = button, .is_selected = is_selected, .is_picked = is_picked };
    }

    /// Draws `name` and `badge`, then closes the row; `lead_width` is what the caller drew before them, 0 for nothing.
    pub fn close(self: Row, context: *ui.Frame, name: []const u8, lead_width: f32, badge: Badge) !void {
        const key = self.button.key;
        const fitted = try fitNameAndKeys(context, name, lead_width, badge.keys);
        self.widgets.search.captureText(name);
        try context.ui().setAccessibilityName(key.hash(), name);
        try context.e(Text{
            .selectable = false,
            .key = widgets_mod.partKey(key, .label),
            .content = fitted.name,
            .style = nameStyle(.{ .is_selected = self.is_selected, .is_off = self.is_off }),
        });
        var badge_width: f32 = 0;
        if (badge.text.len > 0) {
            const text_style = badge.textStyle(self.is_selected);
            try context.e(Text{ .selectable = false, .key = widgets_mod.partKey(key, .badge), .content = badge.text, .style = text_style });
            badge_width = try widgets_mod.textWidth(context, badge.text, text_style);
        }
        if (!badge.keys.isEmpty()) {
            try hotkey.showKeys(context, widgets_mod.partKey(key, .keycap), fitted.keys);
            badge_width = fitted.keys.width;
        }
        try self.widgets.fitRosterRow(context, fitted.name, lead_width, badge_width);
        try self.button.close(context);
    }
};

const NameAndKeys = struct {
    /// Borrows the row's name, or in the frame's arena once broken onto two lines.
    name: []const u8,
    keys: hotkey.FittedKeys,
};

/// Also for a row drawn without `Row`.
pub fn nameStyle(row: struct { is_selected: bool, is_off: bool }) *const ui.Style {
    if (row.is_selected) return &style.roster_name_selected;
    return if (row.is_off) &style.roster_name_off else &style.roster_name;
}

/// What a dragged row's lifted style is built on.
pub fn rowStyle(is_selected: bool) *const ui.Style {
    return if (is_selected) &style.roster_row_selected else &style.roster_row;
}

/// `name` goes onto a second line only where that shows more of `keys`; `lead_width` as in close.
fn fitNameAndKeys(context: *ui.Frame, name: []const u8, lead_width: f32, keys: KeyList) !NameAndKeys {
    const room = try widgets_mod.rosterBadgeRoom(context, name, lead_width);
    const one_line: NameAndKeys = .{ .name = name, .keys = try hotkey.fitKeys(context, keys, room) };
    if (one_line.keys.shown_count == keys.count) return one_line;
    const broken = try onTwoLines(context, name) orelse return one_line;
    const broken_room = try widgets_mod.rosterBadgeRoom(context, broken, lead_width);
    const two_lines: NameAndKeys = .{ .name = broken, .keys = try hotkey.fitKeys(context, keys, broken_room) };
    return if (two_lines.keys.shown_count > one_line.keys.shown_count) two_lines else one_line;
}

/// `name` broken at the space that leaves its longer line shortest, made in the frame's arena; null without a space.
fn onTwoLines(context: *ui.Frame, name: []const u8) !?[]const u8 {
    const trimmed = std.mem.trim(u8, name, " ");
    var narrowest: ?[]const u8 = null;
    var narrowest_width = std.math.inf(f32);
    var start: usize = 0;
    while (std.mem.findScalarPos(u8, trimmed, start, ' ')) |space| : (start = space + 1) {
        const broken = try context.arena().dupe(u8, trimmed);
        broken[space] = '\n';
        const width = try widgets_mod.textWidth(context, broken, &style.roster_name_selected);
        if (width >= narrowest_width) continue;
        narrowest = broken;
        narrowest_width = width;
    }
    return narrowest;
}
