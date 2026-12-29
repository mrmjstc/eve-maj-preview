//! The configuration window's Hotkeys tab: every fixed hotkey and how hotkeys behave, plus the profile switching, app and URL ones, of which Simple Mode shows a few; main thread only.
const std = @import("std");
const ui = @import("ui");
const global_mod = @import("../../../config/global.zig");
const key_list = @import("../../../config/key_list.zig");
const bindings = @import("../../../hotkeys/bindings.zig");
const session = @import("../session.zig");
const bind = @import("../bind.zig");
const labels = @import("../labels.zig");
const profiles = @import("../profiles.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const window_picker = @import("../window_picker.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const KeyList = key_list.KeyList;
const Window = window_mod.Window;

const DOTLAN_URL = "https://evemaps.dotlan.net/";
const ADASHBOARD_URL = "https://adashboard.info/intel";
/// Also names a row whose app or URL is still blank.
const APP_HOTKEYS = "App Hotkeys";
const URL_HOTKEYS = "URL Hotkeys";

const SIMPLE_CLIENT_CYCLING_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_cycle_all_clients_backward", .next = "hotkey_cycle_all_clients_forward", .hint = "Every logged-in client, in Characters tab order." } },
};
const CLIENT_CYCLING_ROWS = SIMPLE_CLIENT_CYCLING_ROWS ++ [_]Row{
    .{ .binding = .{ .field = "hotkey_previous_client", .hint = "Switches back to the client you were in before this one." } },
    .{ .pair = .{ .previous = "hotkey_cycle_not_logged_in_backward", .next = "hotkey_cycle_not_logged_in_forward", .hint = "Clients at the login screen, oldest logout first." } },
};
const SPECIAL_CYCLING_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_previous_excluded", .next = "hotkey_next_excluded", .hint = "Steps through only the characters you've excluded." } },
    .{ .pair = .{ .previous = "hotkey_previous_notified", .next = "hotkey_cycle_notified", .hint = "Characters with a recent alert. Set how recent on the Alert Options tab." } },
    .{ .binding = .{ .field = "hotkey_toggle_exclusion", .hint = "Acts on the EVE window you're in, not the thumbnail under the mouse." } },
};
/// Apart from WINDOW_ACTION_ROWS, as Close All's own switches are drawn between them.
const CLOSE_ALL_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_close_all", .hint = "Closes every EVE client, except those set below." } },
};
const SIMPLE_WINDOW_ACTION_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_minimize_all", .hint = "Minimizes every EVE client at once." } },
    .{ .binding = .{ .field = "hotkey_toggle_visibility", .hint = "Hides or shows all thumbnails and the client list." } },
};
const WINDOW_ACTION_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_close_active", .hint = "Closes the EVE client you're in." } },
} ++ SIMPLE_WINDOW_ACTION_ROWS ++ [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_auto_minimize", .hint = "Lasts until restart; it isn't saved." } },
    .{ .binding = .{ .field = "hotkey_move_to_saved_positions", .hint = "Uses the window positions saved on the Characters tab." } },
};
const MODE_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_dragging", .hint = "Lets you move thumbnails with the mouse." } },
    .{ .binding = .{ .field = "hotkey_toggle_travel_mode", .hint = "Alerts you when a character is left behind on a jump." } },
};
const PANEL_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_notification_history", .hint = "Shows or hides the alert history." } },
    .{ .binding = .{ .field = "hotkey_clear_notification_history", .hint = "Empties the alert history." } },
    .{ .binding = .{ .field = "hotkey_toggle_map_panel", .hint = "Shows or hides the map." } },
    .{ .binding = .{ .field = "hotkey_toggle_intel_panel", .hint = "Shows or hides the intel panel." } },
    .{ .binding = .{ .field = "hotkey_toggle_panel_click_through", .hint = "Lets you use the panels set to Click Through, then lets clicks through them again." } },
};
const SIMPLE_SUSPEND_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_suspend", .hint = "This hotkey keeps working while the others are off." } },
};
const SUSPEND_ROWS = SIMPLE_SUSPEND_ROWS ++ [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_alert_mute", .hint = "Mutes spoken and sound alerts until restart. Also in the tray menu." } },
    .{ .binding = .{ .field = "hotkey_exit_app", .hint = "Closes EVE-Maj Preview; your EVE clients stay open." } },
};
const PROFILE_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_previous_profile", .next = "hotkey_next_profile", .hint = "Loads the previous or next profile." } },
};
const OUTSIDE_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_cycle_apps_backward", .next = "hotkey_cycle_apps_forward", .hint = "Steps through the running apps below, in order." } },
    .{ .binding = .{ .field = "hotkey_return_to_last_app", .hint = "Jumps back to the app you used before EVE." } },
};

// Simple Mode's page offers exactly the hotkeys that stay registered in it.
comptime {
    var shown_count = 0;
    for (SIMPLE_CLIENT_CYCLING_ROWS ++ SIMPLE_WINDOW_ACTION_ROWS ++ SIMPLE_SUSPEND_ROWS) |row| switch (row) {
        .binding => |entry| {
            assertSimple(entry.field);
            shown_count += 1;
        },
        .pair => |entry| {
            assertSimple(entry.previous);
            assertSimple(entry.next);
            shown_count += 2;
        },
    };
    var simple_count = 0;
    for (bindings.GLOBAL_BINDINGS) |global_binding| simple_count += @intFromBool(global_binding.is_simple);
    std.debug.assert(shown_count == simple_count);
}

/// A fixed hotkey setting's row, or a backward and forward pair's two, with the hint each shows.
const Row = union(enum) {
    binding: struct { field: []const u8, hint: []const u8 },
    pair: struct { previous: []const u8, next: []const u8, hint: []const u8 },
};

/// How many keys each section has set, for the filter's count and which sections it leaves out.
const BoundCounts = struct {
    client_cycling: usize,
    special_cycling: usize,
    window_actions: usize,
    modes: usize,
    panels: usize,
    suspend_exit: usize,
    profile_switching: usize,
    outside: usize,
    apps: usize,
    urls: usize,

    fn total(self: BoundCounts) usize {
        return self.client_cycling + self.special_cycling + self.window_actions + self.modes + self.panels +
            self.suspend_exit + self.profile_switching + self.outside + self.apps + self.urls;
    }
};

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

/// Stands in for a session.Ref for draftAppRow's hotkey: binding a key there adds the app hotkey it belongs to.
const DraftAppHotkey = struct {
    /// Borrows the window whose draft it edits.
    window: *Window,
    /// Where the entry will go, so its hotkey box is keyed apart from the saved ones'.
    index: usize,

    pub fn get(_: DraftAppHotkey, comptime _: []const u8) KeyList {
        return .empty;
    }

    pub fn set(self: DraftAppHotkey, comptime _: []const u8, value: KeyList) void {
        if (!value.isEmpty()) addAppHotkey(self.window, "hotkey", value);
    }
};

/// DraftAppHotkey for draftUrlRow, carrying the URL a preset row shows.
const DraftUrlHotkey = struct {
    /// Borrows the window whose draft it edits.
    window: *Window,
    index: usize,
    /// Borrows a comptime preset.
    url: []const u8,

    pub fn get(_: DraftUrlHotkey, comptime _: []const u8) KeyList {
        return .empty;
    }

    pub fn set(self: DraftUrlHotkey, comptime _: []const u8, value: KeyList) void {
        if (value.isEmpty()) return;
        const added = self.window.session.global().append("url_hotkeys", .{}) orelse return;
        added.set("hotkey", value);
        added.set("url", self.url);
    }
};

/// Reset each time the window opens.
pub const State = struct {
    picker: ?window_picker.Picker = null,
    /// The URL hotkey Add URL Hotkey just added, kept while blank until its box has had focus.
    fresh_url_index: ?usize = null,
    /// Only rows with a key set are drawn, and sections without any are left out.
    is_bound_only: bool = false,

    pub fn deinit(self: *State) void {
        window_picker.close(&self.picker);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile_hotkeys = window.session.profile().child("hotkeys");
    const global = window.session.global();
    if (global.get("simple_mode")) return showSimple(window, context);
    const counts: BoundCounts = .{
        .client_cycling = boundCount(global, &CLIENT_CYCLING_ROWS),
        .special_cycling = boundCount(profile_hotkeys, &SPECIAL_CYCLING_ROWS),
        .window_actions = boundCount(profile_hotkeys, &CLOSE_ALL_ROWS) + boundCount(profile_hotkeys, &WINDOW_ACTION_ROWS),
        .modes = boundCount(profile_hotkeys, &MODE_ROWS),
        .panels = boundCount(profile_hotkeys, &PANEL_ROWS),
        .suspend_exit = boundCount(profile_hotkeys, &SUSPEND_ROWS),
        .profile_switching = boundCount(global, &PROFILE_ROWS) + boundProfileSwitches(window),
        .outside = boundCount(global, &OUTSIDE_ROWS),
        .apps = boundEntries(global.target.app_hotkeys.items),
        .urls = boundEntries(global.target.url_hotkeys.items),
    };
    const is_bound_only = window.hotkeys.is_bound_only;
    const filter_options = [_][]const u8{ "All", try lang.format(context.arena(), "Bound ({n})", .{ .n = counts.total() }) };
    const shown_filter: widgets.HeadingPicker = .{ .options = &filter_options, .selected = @intFromBool(is_bound_only) };
    var filter: ?widgets.HeadingPicker = shown_filter;
    if (is_bound_only and counts.total() == 0) {
        try filterRow(window, context, shown_filter);
        try window.widgets.paragraph(context, .src(@src()), "No hotkeys are set yet. Choose All to set one.");
        return;
    }

    if (!is_bound_only) {
        const system = try openSection(window, context, &filter, "Hotkey System", "Controls how the hotkeys below are registered and triggered.", .profile);
        try window.bind.toggle(context, profile_hotkeys, "require_eve_focus", "Require EVE Focus");
        try window.widgets.hintText(context, .src(@src()), "Stops hotkeys clashing with other apps.");
        try window.bind.toggle(context, profile_hotkeys, "allow_hotkey_auto_repeat", "Repeat Hotkey While Held");
        try window.widgets.hintText(context, .src(@src()), "When off, holding a key fires it once.");
        try window.bind.toggle(context, profile_hotkeys, "exact_hotkey_modifiers", "Match Modifiers Exactly");
        try window.widgets.hintText(context, .src(@src()), "A hotkey on 1 won't fire on Alt+1, so Alt+1 still reaches the game.");
        try system.close(context);
    }

    if (!is_bound_only or counts.client_cycling > 0) {
        const clients = try openSection(window, context, &filter, "Client Cycling", "Step through every open EVE client, in the loaded profile's Characters order.", .all_profiles);
        if (!is_bound_only) {
            try window.bind.toggle(context, global, "cycle_all_clients_respect_exclusions", "Skip Excluded Characters");
            try window.widgets.hintText(context, .src(@src()), "Leaves out characters excluded with Shift+Click or the Toggle Character Exclusion hotkey.");
        }
        try rows(window, context, global, &CLIENT_CYCLING_ROWS);
        try clients.close(context);
    }

    if (!is_bound_only or counts.special_cycling > 0) {
        const cycling = try openSection(window, context, &filter, "Special Cycling", "Step through the excluded characters, or the ones with a recent alert.", .profile);
        try rows(window, context, profile_hotkeys, &SPECIAL_CYCLING_ROWS);
        try cycling.close(context);
    }

    if (!is_bound_only or counts.window_actions > 0) {
        const actions = try openSection(window, context, &filter, "Window Actions", "Close or minimize clients, hide thumbnails, or restore saved positions.", .profile);
        try rows(window, context, profile_hotkeys, &CLOSE_ALL_ROWS);
        if (!is_bound_only or isSet(profile_hotkeys, "hotkey_close_all")) try closeAllSwitches(window, context);
        try rows(window, context, profile_hotkeys, &WINDOW_ACTION_ROWS);
        try actions.close(context);
    }

    if (!is_bound_only or counts.modes > 0) {
        const modes = try openSection(window, context, &filter, "Modes", "Turn thumbnail dragging or Travel Mode on and off. Also in the tray menu.", .profile);
        try rows(window, context, profile_hotkeys, &MODE_ROWS);
        try modes.close(context);
    }

    if (!is_bound_only or counts.panels > 0) {
        const panels = try openSection(window, context, &filter, "Panels", "Show or hide the panels, or clear the alert history. Also in the tray menu.", .profile);
        try rows(window, context, profile_hotkeys, &PANEL_ROWS);
        try panels.close(context);
    }

    if (!is_bound_only or counts.suspend_exit > 0) {
        const suspend_exit = try openSection(window, context, &filter, "Suspend, Mute and Exit", "Pause hotkeys or audio alerts, or close EVE-Maj Preview.", .profile);
        try rows(window, context, profile_hotkeys, &SUSPEND_ROWS);
        try suspend_exit.close(context);
    }

    if (!is_bound_only or counts.profile_switching > 0) {
        const profile_section = try openSection(window, context, &filter, "Profiles", "Cycle through profiles, or switch straight to one.", .all_profiles);
        try rows(window, context, global, &PROFILE_ROWS);
        try profileSwitchRows(window, context);
        try profile_section.close(context);
    }

    if (!is_bound_only or counts.outside + counts.apps + counts.urls > 0) {
        const outside = try openSection(window, context, &filter, "Outside EVE", "Jump to the last app you used, a running app, or a URL in your browser.", .all_profiles);
        try rows(window, context, global, &OUTSIDE_ROWS);
        if (!is_bound_only) try window.widgets.separator(context, .str("knots.hotkeys.separator.last_app"));
        if (!is_bound_only or counts.apps > 0) {
            try window.widgets.subheading(context, .src(@src()), APP_HOTKEYS);
            try appHotkeys(window, context);
        }
        if (!is_bound_only or counts.urls > 0) {
            try window.widgets.subheading(context, .src(@src()), URL_HOTKEYS);
            try urlHotkeys(window, context);
        }
        try outside.close(context);
    }
}

fn assertSimple(comptime field: []const u8) void {
    for (bindings.GLOBAL_BINDINGS) |global_binding| {
        if (!std.mem.eql(u8, global_binding.field, field)) continue;
        if (!global_binding.is_simple) @compileError(field ++ " is on Simple Mode's page but isn't registered there");
        return;
    }
    @compileError(field ++ " isn't a global binding");
}

/// Simple Mode's few hotkeys, in Standard's sections and without the filter.
fn showSimple(window: *Window, context: *ui.Frame) !void {
    const profile_hotkeys = window.session.profile().child("hotkeys");
    var filter: ?widgets.HeadingPicker = null;
    const clients = try openSection(window, context, &filter, "Client Cycling", "Step through every open EVE client, in the loaded profile's Characters order.", .all_profiles);
    try rows(window, context, window.session.global(), &SIMPLE_CLIENT_CYCLING_ROWS);
    try clients.close(context);
    const actions = try openSection(window, context, &filter, "Window Actions", "", .profile);
    try rows(window, context, profile_hotkeys, &SIMPLE_WINDOW_ACTION_ROWS);
    try actions.close(context);
    const suspend_section = try openSection(window, context, &filter, "Suspend Hotkeys", "", .profile);
    try rows(window, context, profile_hotkeys, &SIMPLE_SUSPEND_ROWS);
    try suspend_section.close(context);
}

/// Puts `filter` on this section's heading and clears it, so only the first section shown carries it.
fn openSection(window: *Window, context: *ui.Frame, filter: *?widgets.HeadingPicker, comptime title: []const u8, comptime hint: []const u8, scope: widgets.SectionScope) !widgets.Section {
    const section = try window.widgets.openPickerSection(context, title, hint, &style.section, scope, filter.*);
    filter.* = null;
    if (section.picked) |picked| pickFilter(window, context, picked);
    return section;
}

/// The filter on its own row, for when there's no section to carry it.
fn filterRow(window: *Window, context: *ui.Frame, filter: widgets.HeadingPicker) !void {
    const row = Rect{ .key = .src(@src()), .style = &style.button_row_end };
    _ = try row.open(context);
    if (try window.widgets.segmented(context, .src(@src()), filter.options, filter.selected)) |picked| pickFilter(window, context, picked);
    try row.close(context);
}

fn pickFilter(window: *Window, context: *ui.Frame, picked: usize) void {
    window.hotkeys.is_bound_only = picked == 1;
    context.requestRedraw();
}

/// Close All's own switches, undivided so they read as part of its row.
fn closeAllSwitches(window: *Window, context: *ui.Frame) !void {
    const close_all = window.session.profile().child("close_all");
    const was_undivided = window.widgets.useUndividedRows(true);
    defer _ = window.widgets.useUndividedRows(was_undivided);
    // Client Cycling has a Skip Excluded Characters too.
    const previous_group = window.widgets.useRowGroup(lang.text(comptime labels.hotkeyLabel("hotkey_close_all").text));
    defer _ = window.widgets.useRowGroup(previous_group);
    try window.bind.toggle(context, close_all, "exclude_cycle_excluded_clients", "Skip Excluded Characters");
    try window.widgets.hintText(context, .src(@src()), "Leaves out characters excluded with Shift+Click or the Toggle Character Exclusion hotkey.");
    try window.bind.toggle(context, close_all, "exclude_login_screen_clients", "Skip Logged-Out Clients");
    try window.widgets.hintText(context, .src(@src()), "Leaves clients at the login screen running.");
}

/// `ref` has session.Ref's get and set for every field in `table`.
fn rows(window: *Window, context: *ui.Frame, ref: anytype, comptime table: []const Row) !void {
    inline for (table) |row| switch (row) {
        .binding => |entry| try binding(window, context, ref, entry.field, entry.hint),
        .pair => |entry| try pair(window, context, ref, entry.previous, entry.next, entry.hint),
    };
}

/// Each half of a pair counts once; `ref` has session.Ref's get for every field in `table`.
fn boundCount(ref: anytype, comptime table: []const Row) usize {
    var count: usize = 0;
    inline for (table) |row| switch (row) {
        .binding => |entry| count += @intFromBool(isSet(ref, entry.field)),
        .pair => |entry| count += @as(usize, @intFromBool(isSet(ref, entry.previous))) + @intFromBool(isSet(ref, entry.next)),
    };
    return count;
}

/// `ref` has session.Ref's get for `field`, a KeyList.
fn isSet(ref: anytype, comptime field: []const u8) bool {
    return !ref.get(field).isEmpty();
}

/// The listed profiles with a switch hotkey; an entry for a profile that's gone isn't shown, so it isn't counted.
fn boundProfileSwitches(window: *Window) usize {
    var count: usize = 0;
    for (profiles.list(window), 0..) |name, index| count += @intFromBool(isSet(ProfileSwitch{ .window = window, .index = index, .target = name }, "hotkey"));
    return count;
}

/// How many of `entries`, app or URL hotkeys each with a `hotkey` KeyList, have a key set.
fn boundEntries(entries: anytype) usize {
    var count: usize = 0;
    for (entries) |entry| count += @intFromBool(!entry.hotkey.isEmpty());
    return count;
}

/// The row of the hotkey `field`, with `hint`; left out while only bound hotkeys show and it has no key. `ref` has session.Ref's get and set for `field`.
fn binding(window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, comptime hint: []const u8) !void {
    if (window.hotkeys.is_bound_only and !isSet(ref, field)) return;
    const label = comptime labels.hotkeyLabel(field);
    comptime std.debug.assert(label.half == .none);
    const row = try window.widgets.openWrappingBinding(context, .str("knots.hotkeys.binding:" ++ field), label.text);
    try window.hotkey.field(context, ref, field);
    try row.close(context);
    try window.widgets.hintText(context, .str("knots.hotkeys.binding.hint:" ++ field), hint);
}

/// Backward and forward, one row each, under the pair's name, like Hotkey Groups' keys, both explained by `hint`.
/// `ref`: session.Ref's get and set for both.
fn pair(window: *Window, context: *ui.Frame, ref: anytype, comptime previous: []const u8, comptime next: []const u8, comptime hint: []const u8) !void {
    const label = comptime labels.hotkeyLabel(previous);
    comptime std.debug.assert(label.half == .back and labels.hotkeyLabel(next).half == .forward and std.mem.eql(u8, label.text, labels.hotkeyLabel(next).text));
    const is_bound_only = window.hotkeys.is_bound_only;
    if (is_bound_only and !isSet(ref, previous) and !isSet(ref, next)) return;
    const group = try window.widgets.openFieldGroup(context, .str("knots.hotkeys.pair:" ++ previous), label.text);
    const previous_group = window.widgets.useRowGroup(lang.text(label.text));
    defer _ = window.widgets.useRowGroup(previous_group);
    inline for (.{ .{ previous, "Cycle Backward" }, .{ next, "Cycle Forward" } }) |half| {
        if (!is_bound_only or isSet(ref, half[0])) {
            const row = try window.widgets.openWrappingBinding(context, .str("knots.hotkeys.half:" ++ half[0]), half[1]);
            try window.hotkey.field(context, ref, half[0]);
            try row.close(context);
            try window.widgets.hintText(context, .str("knots.hotkeys.half.hint:" ++ half[0]), hint);
        }
    }
    try group.close(context);
}

fn profileSwitchRows(window: *Window, context: *ui.Frame) !void {
    for (profiles.list(window), 0..) |name, index| {
        const switch_hotkey: ProfileSwitch = .{ .window = window, .index = index, .target = name };
        if (window.hotkeys.is_bound_only and !isSet(switch_hotkey, "hotkey")) continue;
        const label = try lang.format(context.arena(), "Switch to: {name}", .{ .name = profiles.displayName(name) });
        const row = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.hotkeys.profile").indexed(index), label);
        try window.hotkey.field(context, switch_hotkey, "hotkey");
        try row.close(context);
        try window.widgets.hintText(context, ui.Key.str("knots.hotkeys.profile.hint").indexed(index), "Loads this profile.");
    }
}

/// Hotkey boxes line up with the bindings above; a row left with no name and no key is removed.
fn appHotkeys(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    var index: usize = 0;
    while (index < global.target.app_hotkeys.items.len) : (index += 1) {
        const entry = global.item("app_hotkeys", index);
        if (window.hotkeys.is_bound_only and !isSet(entry, "hotkey")) continue;
        const row = Rect{ .key = ui.Key.str("knots.hotkeys.app").indexed(index), .style = &style.list_row };
        _ = try row.open(context);
        const executable_name = entry.get("executable_name");
        const previous_name = window.widgets.useControlName(if (executable_name.len > 0) try lang.format(context.arena(), "App '{name}'", .{ .name = executable_name }) else lang.text(APP_HOTKEYS));
        defer _ = window.widgets.useControlName(previous_name);
        try window.bind.textBox(context, entry, "executable_name", "e.g., Discord.exe");
        if (try pickButton(window, context, ui.Key.str("knots.hotkeys.app.pick").indexed(index))) window_picker.open(&window.status, window.allocator, &window.hotkeys.picker, index);
        try window.hotkey.field(context, entry, "hotkey");
        try row.close(context);
        try picker(window, context, entry);
        if (isBlank(context, entry, "executable_name")) {
            global.remove("app_hotkeys", index);
            window_picker.close(&window.hotkeys.picker);
            break;
        }
    }
    if (!window.hotkeys.is_bound_only) try draftAppRow(window, context, global.target.app_hotkeys.items.len);
}

/// Keeps the list from looking empty; typing, binding or picking into it adds the entry.
fn draftAppRow(window: *Window, context: *ui.Frame, index: usize) !void {
    const row = Rect{ .key = .str("knots.hotkeys.app.draft"), .style = &style.list_row };
    _ = try row.open(context);
    const previous_name = window.widgets.useControlName(lang.text(APP_HOTKEYS));
    defer _ = window.widgets.useControlName(previous_name);
    if (try window.bind.stringBox(context, .str("knots.hotkeys.app.draft.name"), "", "e.g., Discord.exe", &style.text_input)) |typed| {
        if (std.mem.trim(u8, typed, " ").len > 0) addAppHotkey(window, "executable_name", typed);
    }
    if (try pickButton(window, context, .str("knots.hotkeys.app.draft.pick"))) window_picker.open(&window.status, window.allocator, &window.hotkeys.picker, index);
    try window.hotkey.field(context, DraftAppHotkey{ .window = window, .index = index }, "hotkey");
    try row.close(context);
    if (try window_picker.select(context, &window.hotkeys.picker, .str("knots.hotkeys.app.picker"), index)) |chosen| {
        addAppHotkey(window, "executable_name", chosen.executable);
        window_picker.close(&window.hotkeys.picker);
    }
}

/// Opens the row's window picker; returns whether it was clicked.
fn pickButton(window: *Window, context: *ui.Frame, key: ui.Key) !bool {
    const is_clicked = try widgets.glyphButton(context, key, .crosshair, "Pick Running Window", &style.add_button, false);
    try context.ui().setAccessibilityName(key.hash(), try window.widgets.rowAction(context, lang.text("Pick Running Window")));
    return is_clicked;
}

/// A new app hotkey with just `field` set; `value` is of that field's type, e.g. the executable's name.
fn addAppHotkey(window: *Window, comptime field: []const u8, value: anytype) void {
    const added = window.session.global().append("app_hotkeys", .{}) orelse return;
    added.set(field, value);
}

fn picker(window: *Window, context: *ui.Frame, entry: session.Ref(global_mod.AppHotkey)) !void {
    const chosen = try window_picker.select(context, &window.hotkeys.picker, .str("knots.hotkeys.app.picker"), entry.index) orelse return;
    entry.set("executable_name", chosen.executable);
    window_picker.close(&window.hotkeys.picker);
}

/// Like appHotkeys, ending in the presets.
fn urlHotkeys(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    var index: usize = 0;
    while (index < global.target.url_hotkeys.items.len) : (index += 1) {
        const entry = global.item("url_hotkeys", index);
        if (window.hotkeys.is_bound_only and !isSet(entry, "hotkey")) continue;
        const row = Rect{ .key = ui.Key.str("knots.hotkeys.url").indexed(index), .style = &style.list_row };
        _ = try row.open(context);
        const previous_name = window.widgets.useControlName(try urlRowName(context, entry.get("url")));
        defer _ = window.widgets.useControlName(previous_name);
        try window.bind.textBox(context, entry, "url", "https://example.com");
        try window.hotkey.field(context, entry, "hotkey");
        try row.close(context);
        // A just-added row starts blank, so it stays until its box has had focus.
        if (window.hotkeys.fresh_url_index == index and context.ui().focused(bind.boxKey(entry, "url").hash())) window.hotkeys.fresh_url_index = null;
        if (window.hotkeys.fresh_url_index != index and isBlank(context, entry, "url")) {
            global.remove("url_hotkeys", index);
            break;
        }
    }
    if (window.hotkeys.is_bound_only) return;
    // The presets wait, filled in, until they're bound, so they're offered without being saved.
    const count = global.target.url_hotkeys.items.len;
    if (!hasUrlHotkey(window, "evemaps.dotlan.net")) try draftUrlRow(window, context, .str("knots.hotkeys.url.draft.dotlan"), count, DOTLAN_URL);
    if (!hasUrlHotkey(window, "adashboard.info")) try draftUrlRow(window, context, .str("knots.hotkeys.url.draft.adashboard"), count + 1, ADASHBOARD_URL);
    const add = Rect{ .key = .src(@src()), .style = &style.button_row_end };
    _ = try add.open(context);
    if (try widgets.glyphButton(context, .str("knots.hotkeys.url.add"), .add, "Add URL Hotkey", &style.add_button, false)) {
        if (global.append("url_hotkeys", .{})) |added| window.hotkeys.fresh_url_index = added.index;
    }
    try add.close(context);
}

fn hasUrlHotkey(window: *Window, site: []const u8) bool {
    for (window.session.global().target.url_hotkeys.items) |entry| {
        if (std.ascii.findIgnoreCase(entry.url, site) != null) return true;
    }
    return false;
}

/// Like draftAppRow, prefilled with `url`; typing another URL or binding a key adds the entry.
fn draftUrlRow(window: *Window, context: *ui.Frame, key: ui.Key, index: usize, url: []const u8) !void {
    const row = Rect{ .key = key, .style = &style.list_row };
    _ = try row.open(context);
    const previous_name = window.widgets.useControlName(try urlRowName(context, url));
    defer _ = window.widgets.useControlName(previous_name);
    if (try window.bind.stringBox(context, key.indexed(1), url, "https://example.com", &style.text_input)) |typed| {
        if (std.mem.trim(u8, typed, " ").len > 0) {
            if (window.session.global().append("url_hotkeys", .{})) |added| added.set("url", typed);
        }
    }
    try window.hotkey.field(context, DraftUrlHotkey{ .window = window, .index = index, .url = url }, "hotkey");
    try row.close(context);
}

/// What names a URL hotkey's controls, since its row has no label.
fn urlRowName(context: *ui.Frame, url: []const u8) ![]const u8 {
    return if (url.len > 0) lang.format(context.arena(), "URL '{url}'", .{ .url = url }) else lang.text(URL_HOTKEYS);
}

/// Whether the hotkey `entry`, a session.Ref, has no text and no key; never while its box is being typed in.
fn isBlank(context: *ui.Frame, entry: anytype, comptime text_field: []const u8) bool {
    if (context.ui().focused(bind.boxKey(entry, text_field).hash())) return false;
    return std.mem.trim(u8, entry.get(text_field), " ").len == 0 and entry.get("hotkey").isEmpty();
}
