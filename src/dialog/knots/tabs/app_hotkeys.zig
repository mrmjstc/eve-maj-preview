//! The Hotkeys tab's App and Outside EVE page: hotkeys for the panels, the app and its profiles, and for other programs and web pages; main thread only.
const std = @import("std");
const ui = @import("ui");
const key_list = @import("../../../config/key_list.zig");
const strings = @import("../../../util/strings.zig");
const profiles = @import("../profiles.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const window_picker = @import("../window_picker.zig");
const hotkeys = @import("hotkeys.zig");
const rows = @import("hotkeys/rows.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const TextInput = ui.component.TextInput;
const KeyList = key_list.KeyList;
const Row = rows.Row;
const Window = window_mod.Window;

/// Also on Simple Mode's page.
pub const SIMPLE_APP_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_suspend", .hint = "Keeps working while the others are off." } },
};

const PANEL_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_map_panel", .hint = "Shows or hides it." } },
    .{ .binding = .{ .field = "hotkey_toggle_intel_panel", .hint = "Shows or hides it." } },
    .{ .binding = .{ .field = "hotkey_toggle_notification_history", .hint = "Shows or hides it." } },
    .{ .binding = .{ .field = "hotkey_clear_notification_history", .hint = "Empties it." } },
    .{ .binding = .{ .field = "hotkey_toggle_panel_click_through", .hint = "Lets you click panels set to Click Through, until you press it again." } },
};
const THUMBNAIL_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_dragging", .hint = "Lets you move thumbnails with the mouse." } },
    .{ .binding = .{ .field = "hotkey_toggle_travel_mode", .hint = "Alerts you when a character is left behind on a jump." } },
};
const APP_ROWS = SIMPLE_APP_ROWS ++ [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_alert_mute", .hint = "Mutes spoken and sound alerts until restart." } },
    .{ .binding = .{ .field = "hotkey_exit_app", .hint = "Your EVE clients stay open." } },
};
const PROFILE_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_previous_profile", .next = "hotkey_next_profile", .hint = "Loads the previous or next one." } },
};
const OUTSIDE_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_cycle_apps_backward", .next = "hotkey_cycle_apps_forward", .hint = "Steps through the apps below, in order." } },
    .{ .binding = .{ .field = "hotkey_return_to_last_app", .hint = "Back to the app you used before EVE." } },
};
const TABLE_CARDS = [_]rows.Card{
    .{ .title = "Panels", .rows = &PANEL_ROWS },
    .{ .title = "Thumbnails and Travel", .rows = &THUMBNAIL_ROWS },
    .{ .title = "Suspend, Mute and Exit", .rows = &APP_ROWS },
};
/// Its rows are followed by a hotkey for each profile.
const PROFILES_CARD: rows.Card = .{ .title = "Profiles", .is_global_setting = true, .rows = &PROFILE_ROWS };
/// Its rows are followed by a hotkey for each program and web page listed.
pub const OUTSIDE_CARD: rows.Card = .{ .title = "Outside EVE", .is_global_setting = true, .rows = &OUTSIDE_ROWS };
/// Every fixed hotkey on the page but OUTSIDE_CARD's.
pub const APP_CARDS = TABLE_CARDS ++ [_]rows.Card{PROFILES_CARD};
pub const PROFILES_PLACE: widgets.Place = .{ .page = .app_hotkeys, .section = widgets.sectionKey(PROFILES_CARD.title) };
pub const OUTSIDE_PLACE: widgets.Place = .{ .page = .app_hotkeys, .section = widgets.sectionKey(OUTSIDE_CARD.title) };
/// Pages offered until they're listed; each `site` is found in a listed page's address.
const SUGGESTED_PAGES = [_]struct { site: []const u8, url: []const u8 }{
    .{ .site = "evemaps.dotlan.net", .url = "https://evemaps.dotlan.net/" },
    .{ .site = "adashboard.info", .url = "https://adashboard.info/intel" },
};
const NEW_APP_KEY: ui.Key = .str("knots.hotkeys.app.new");
const NEW_PAGE_KEY: ui.Key = .str("knots.hotkeys.url.new");
const PICKER_KEY: ui.Key = .str("knots.hotkeys.app.picker");
const REMOVE_FORMAT = "Remove {name}";
/// Keys what's beside a row's text box or hotkey, past the indices those use themselves.
const PICK_INDEX = 20;
const REMOVE_INDEX = 21;
const ADD_INDEX = 22;
const ADD_ROW_INDEX = 23;
/// An address longer than this is cut short, so its hotkey stays beside it.
const NAME_MAX_WIDTH: f32 = 220;

/// Stands in for a session.Ref for one profile's switch hotkey, which is only saved while it's bound.
const ProfileSwitch = struct {
    /// Borrows the window whose draft it edits.
    window: *Window,
    index: usize,
    /// Borrows from profiles.list.
    target: []const u8,

    pub fn get(self: ProfileSwitch, comptime _: []const u8) KeyList {
        const entry = self.find() orelse return .empty;
        return self.window.session.global().item("profile_switch_hotkeys", entry).get("hotkey");
    }

    /// Keeps the saved order; an unbound row has no entry.
    pub fn set(self: ProfileSwitch, comptime _: []const u8, value: KeyList) void {
        const global = self.window.session.global();
        if (self.find()) |entry| {
            if (value.isEmpty()) global.remove("profile_switch_hotkeys", entry) else global.item("profile_switch_hotkeys", entry).set("hotkey", value);
            return;
        }
        if (value.isEmpty()) return;
        const added = global.append("profile_switch_hotkeys", .{}) orelse return;
        added.set("target_profile", self.target);
        added.set("hotkey", value);
    }

    fn find(self: ProfileSwitch) ?usize {
        for (self.window.session.global().target.profile_switch_hotkeys.items, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.target_profile, self.target)) return index;
        }
        return null;
    }
};

/// Stands in for a session.Ref for a suggested page's hotkey: binding a key adds the page.
const SuggestedPage = struct {
    /// Borrows the window whose draft it edits.
    window: *Window,
    index: usize,
    /// Borrows from SUGGESTED_PAGES.
    url: []const u8,

    pub fn get(_: SuggestedPage, comptime _: []const u8) KeyList {
        return .empty;
    }

    pub fn set(self: SuggestedPage, comptime _: []const u8, value: KeyList) void {
        if (value.isEmpty()) return;
        const added = self.window.session.global().append("url_hotkeys", .{}) orelse return;
        added.set("hotkey", value);
        added.set("url", self.url);
    }
};

/// Reset each time the window opens.
pub const State = struct {
    picker: ?window_picker.Picker = null,
    /// What's typed into the box that adds an app; owned, freed in deinit.
    new_app: std.ArrayList(u8) = .empty,
    /// What's typed into the box that adds a web page; owned, freed in deinit.
    new_url: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        window_picker.close(&self.picker);
        self.new_app.deinit(allocator);
        self.new_url.deinit(allocator);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    if (window.hotkeys.is_set_only and setCount(window) == 0) return hotkeys.noneSet(window, context);
    const global = window.session.global();
    var columns = try window.widgets.openColumns(context, .str("knots.app_hotkeys.columns"));
    inline for (TABLE_CARDS) |card| try tableCard(window, context, card);
    try columns.next(context);
    if (hotkeys.isCardShown(window, rows.setCount(global, &PROFILE_ROWS) + profileSwitchCount(window))) {
        const card = try window.widgets.openCard(context, PROFILES_CARD.title, .{ .scope = .all_profiles });
        try rows.show(window, context, global, &PROFILE_ROWS);
        try profileSwitches(window, context);
        try card.close(context);
    }
    if (hotkeys.isCardShown(window, outsideCount(window))) {
        const card = try window.widgets.openCard(context, OUTSIDE_CARD.title, .{ .scope = .all_profiles, .hint = "Apps and web pages." });
        try rows.show(window, context, global, &OUTSIDE_ROWS);
        try apps(window, context);
        try pages(window, context);
        try card.close(context);
    }
    try columns.close(context);
}

/// How many of the page's hotkeys have a key.
pub fn setCount(window: *Window) usize {
    return rows.cardsSetCount(window, &APP_CARDS) + profileSwitchCount(window) + outsideCount(window);
}

/// "https://evemaps.dotlan.net/" reads "evemaps.dotlan.net".
pub fn withoutScheme(url: []const u8) []const u8 {
    const start = if (std.mem.find(u8, url, "://")) |index| index + "://".len else 0;
    return std.mem.trimEnd(u8, url[start..], "/");
}

fn outsideCount(window: *Window) usize {
    const global = window.session.global();
    return rows.setCount(global, &OUTSIDE_ROWS) + entryCount(global.target.app_hotkeys.items) + entryCount(global.target.url_hotkeys.items);
}

/// The listed profiles with a switch hotkey; an entry for a profile that's gone isn't shown, so it isn't counted.
fn profileSwitchCount(window: *Window) usize {
    var count: usize = 0;
    for (profiles.list(window), 0..) |name, index| count += @intFromBool(rows.isSet(ProfileSwitch{ .window = window, .index = index, .target = name }, "hotkey"));
    return count;
}

/// How many of `entries`, app or URL hotkeys each with a `hotkey` KeyList, have a key set.
fn entryCount(entries: anytype) usize {
    var count: usize = 0;
    for (entries) |entry| count += @intFromBool(!entry.hotkey.isEmpty());
    return count;
}

fn tableCard(window: *Window, context: *ui.Frame, comptime table: rows.Card) !void {
    const settings = rows.settingsOf(window, table);
    if (!hotkeys.isCardShown(window, rows.setCount(settings, table.rows))) return;
    const card = try window.widgets.openCard(context, table.title, .{});
    try rows.show(window, context, settings, table.rows);
    try card.close(context);
}

fn profileSwitches(window: *Window, context: *ui.Frame) !void {
    for (profiles.list(window), 0..) |name, index| {
        const switch_hotkey: ProfileSwitch = .{ .window = window, .index = index, .target = name };
        if (window.hotkeys.is_set_only and !rows.isSet(switch_hotkey, "hotkey")) continue;
        try window.hotkey.describeRow(context, &.{switch_hotkey.get("hotkey")}, "");
        const label = try lang.format(context.arena(), "Switch to: {name}", .{ .name = profiles.displayName(name) });
        const row = try window.widgets.openNamedWrappingBinding(context, ui.Key.str("knots.hotkeys.profile").indexed(index), label);
        try window.hotkey.field(context, switch_hotkey, "hotkey");
        try row.close(context);
    }
}

fn apps(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    var removed_index: ?usize = null;
    for (global.target.app_hotkeys.items, 0..) |*app, index| {
        if (window.hotkeys.is_set_only and app.hotkey.isEmpty()) continue;
        const entry = global.item("app_hotkeys", index);
        try window.hotkey.describeRow(context, &.{app.hotkey}, "");
        const key = ui.Key.str("knots.hotkeys.app").indexed(index);
        const row = try window.widgets.openNamedWrappingBinding(context, key, try shownName(context, app.executable_name));
        try window.hotkey.field(context, entry, "hotkey");
        if (try pickButton(window, context, key.indexed(PICK_INDEX))) window_picker.open(&window.status, window.allocator, &window.app_hotkeys.picker, index);
        if (try widgets.crossButton(context, key.indexed(REMOVE_INDEX), try lang.format(context.arena(), REMOVE_FORMAT, .{ .name = app.executable_name }))) removed_index = index;
        try row.close(context);
        if (try pickedWindow(window, context, index)) |executable| entry.set("executable_name", executable);
    }
    if (removed_index) |index| {
        global.remove("app_hotkeys", index);
        window_picker.close(&window.app_hotkeys.picker);
    }
    if (!window.hotkeys.is_set_only) try newApp(window, context);
}

fn newApp(window: *Window, context: *ui.Frame) !void {
    const count = window.session.global().target.app_hotkeys.items.len;
    const typed = &window.app_hotkeys.new_app;
    const row = try openAddRow(window, context, NEW_APP_KEY, typed, "e.g. Discord.exe");
    if (try pickButton(window, context, NEW_APP_KEY.indexed(PICK_INDEX))) window_picker.open(&window.status, window.allocator, &window.app_hotkeys.picker, count);
    if (try isAddAsked(window, context, NEW_APP_KEY, "Add App")) {
        const name = std.mem.trim(u8, typed.items, " ");
        if (name.len > 0) addApp(window, name);
        typed.clearRetainingCapacity();
    }
    try row.close(context);
    if (try pickedWindow(window, context, count)) |executable| addApp(window, executable);
}

fn addApp(window: *Window, executable_name: []const u8) void {
    const added = window.session.global().append("app_hotkeys", .{}) orelse return;
    added.set("executable_name", executable_name);
}

/// Returns whether it was clicked; the caller opens the row's window picker.
fn pickButton(window: *Window, context: *ui.Frame, key: ui.Key) !bool {
    const is_clicked = try widgets.namedIconButton(context, key, .crosshair, "Pick Running Window", &style.icon_button);
    try context.ui().setAccessibilityName(widgets.partKey(key, .wrapped).hash(), try window.widgets.rowAction(context, lang.text("Pick Running Window")));
    return is_clicked;
}

/// Under the row at `index` while its picker is open; the executable picked, borrowed for the frame.
fn pickedWindow(window: *Window, context: *ui.Frame, index: usize) !?[]const u8 {
    const picker = &window.app_hotkeys.picker;
    const open_picker = picker.* orelse return null;
    if (open_picker.index != index) return null;
    const row = Rect{ .key = PICKER_KEY.indexed(0), .style = &style.item_add_row };
    _ = try row.open(context);
    const chosen = try window_picker.select(context, picker, PICKER_KEY, index);
    try row.close(context);
    const executable = try context.arena().dupe(u8, (chosen orelse return null).executable);
    window_picker.close(picker);
    return executable;
}

/// The web pages, then the suggested ones not listed yet.
fn pages(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    const listed = global.target.url_hotkeys.items;
    var removed_index: ?usize = null;
    for (listed, 0..) |*page, index| {
        if (window.hotkeys.is_set_only and page.hotkey.isEmpty()) continue;
        try window.hotkey.describeRow(context, &.{page.hotkey}, "");
        const key = ui.Key.str("knots.hotkeys.url").indexed(index);
        const row = try window.widgets.openNamedWrappingBinding(context, key, try shownName(context, withoutScheme(page.url)));
        try window.hotkey.field(context, global.item("url_hotkeys", index), "hotkey");
        if (try widgets.crossButton(context, key.indexed(REMOVE_INDEX), try lang.format(context.arena(), REMOVE_FORMAT, .{ .name = withoutScheme(page.url) }))) removed_index = index;
        try row.close(context);
    }
    if (removed_index) |index| global.remove("url_hotkeys", index);
    if (window.hotkeys.is_set_only) return;
    for (SUGGESTED_PAGES, 0..) |suggested, index| {
        if (hasPage(window, suggested.site)) continue;
        window.widgets.describeRow("A suggestion. Set a key to add it.");
        const row = try window.widgets.openNamedWrappingBinding(context, ui.Key.str("knots.hotkeys.url.suggested").indexed(index), withoutScheme(suggested.url));
        try window.hotkey.field(context, SuggestedPage{ .window = window, .index = index, .url = suggested.url }, "hotkey");
        try row.close(context);
    }
    try newPage(window, context);
}

fn hasPage(window: *Window, site: []const u8) bool {
    for (window.session.global().target.url_hotkeys.items) |page| {
        if (std.ascii.findIgnoreCase(page.url, site) != null) return true;
    }
    return false;
}

fn newPage(window: *Window, context: *ui.Frame) !void {
    const typed = &window.app_hotkeys.new_url;
    const row = try openAddRow(window, context, NEW_PAGE_KEY, typed, "https://example.com");
    if (try isAddAsked(window, context, NEW_PAGE_KEY, "Add Link")) {
        const url = std.mem.trim(u8, typed.items, " ");
        if (url.len > 0) try addPage(window, context, url);
        typed.clearRetainingCapacity();
    }
    try row.close(context);
}

/// An address typed without its scheme is taken as https.
fn addPage(window: *Window, context: *ui.Frame, url: []const u8) !void {
    const has_scheme = std.mem.find(u8, url, "://") != null;
    if (has_scheme and !strings.isWebUrl(url)) return window.status.show(.failure, "Only http:// and https:// links can be opened", .{});
    const added = window.session.global().append("url_hotkeys", .{}) orelse return;
    added.set("url", if (has_scheme) url else try context.arena().print("https://{s}", .{url}));
}

/// A box for `typed`, for the caller to put its buttons after; the caller closes it.
fn openAddRow(window: *Window, context: *ui.Frame, box_key: ui.Key, typed: *std.ArrayList(u8), placeholder: []const u8) !Rect {
    const row = Rect{ .key = box_key.indexed(ADD_ROW_INDEX), .style = &style.item_add_row_divided };
    _ = try row.open(context);
    try context.e(TextInput{ .key = box_key, .buf = typed, .allocator = window.allocator, .style = &style.text_input, .placeholder = lang.text(placeholder) });
    return row;
}

/// The row's add button, which Enter in its box stands in for.
fn isAddAsked(window: *Window, context: *ui.Frame, box_key: ui.Key, label: []const u8) !bool {
    const shown = lang.text(label);
    window.search.captureText(shown);
    try context.ui().setAccessibilityName(box_key.hash(), shown);
    const is_entered = context.ui().focused(box_key.hash()) and context.ui().input.containsKey(.enter);
    return try widgets.glyphButton(context, box_key.indexed(ADD_INDEX), .add, label, &style.add_button, false) or is_entered;
}

/// A row's name, cut short where it's too long, with a word in place of none.
fn shownName(context: *ui.Frame, name: []const u8) ![]const u8 {
    if (name.len == 0) return lang.text("Not set");
    return widgets.fittedText(context, name, &style.label, NAME_MAX_WIDTH);
}
