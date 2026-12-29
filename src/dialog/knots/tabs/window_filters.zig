//! The configuration window's Window Filters section: which other applications' windows are tracked as clients; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const window_picker = @import("../window_picker.zig");
const roster = @import("../roster.zig");
const selection = @import("../selection.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const ProfileRef = session.Ref(config.Config);
const FilterRef = session.Ref(config.WindowFilter);
const Window = window_mod.Window;

const NEW_FILTER_NAME = "New Filter";

/// Reset each time the window opens.
pub const State = struct {
    selected: selection.Selection = .{},
    /// The Window Filters switch isn't saved; it starts on whenever the profile has filters.
    are_filters_enabled: ?bool = null,
    picker: ?window_picker.Picker = null,

    pub fn deinit(self: *State) void {
        window_picker.close(&self.picker);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    var is_enabled = window.window_filters.are_filters_enabled orelse (profile.target.window_filters.items.len > 0);
    const section = try window.widgets.openSection(context, "Window Filters", "Tracks other apps by window class or executable. Off shows only EVE.", &style.subsection_column);
    const switch_card = try window.widgets.openSubsection(context, .str("knots.filter.switch"), "", "");
    if (try window.widgets.checkbox(context, .src(@src()), "Enable Window Filters", &is_enabled)) window.window_filters.are_filters_enabled = is_enabled;
    try switch_card.close(context);

    const options = try window.widgets.openSubsectionGroup(context, .src(@src()), is_enabled);
    try filterList(window, context, profile);
    try options.close(context);
    try section.close(context);
}

/// The built-in EVE filter is the profile default and isn't editable here, so it's left out of the roster.
fn isBuiltIn(filter: *const config.WindowFilter) bool {
    return std.mem.eql(u8, filter.name, config.WindowFilter.default.name);
}

fn filterList(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const filters = profile.target.window_filters.items;
    var first_editable_index: ?usize = null;
    var is_selected_editable = false;
    for (filters, 0..) |*filter, index| {
        if (isBuiltIn(filter)) continue;
        if (first_editable_index == null) first_editable_index = index;
        if (index == window.window_filters.selected.index) is_selected_editable = true;
    }
    const first_index = first_editable_index orelse {
        const empty = try window.widgets.openSubsection(context, .str("knots.filter.empty"), "", "");
        if (try window.widgets.emptyListRow(context, .src(@src()), "No window filters yet. Add one to show another app's windows as thumbnails.", "Add Window Filter")) addFilter(window, profile);
        try empty.close(context);
        return;
    };
    if (!is_selected_editable) window.window_filters.selected.index = first_index;
    const columns = Rect{ .key = .src(@src()), .style = &style.card_columns_fit };
    _ = try columns.open(context);
    const list = try window.widgets.openCardRoster(context, .str("knots.filter.roster"), true);

    for (filters, 0..) |*filter, index| {
        if (isBuiltIn(filter)) continue;
        var row: roster.Row = try .open(&window.widgets, context, ui.Key.str("knots.filter.row").indexed(index), index == window.window_filters.selected.index, null);
        if (row.is_picked) window.window_filters.selected.index = index;
        row.is_off = !filter.enabled;
        try row.close(context, try filterName(window, context, profile, index), 0, .{ .text = if (filter.enabled) "" else lang.text("Disabled") });
    }
    if (try list.close(context, .{ .add_label = "Add Window Filter" }) == .add) addFilter(window, profile);
    try filterDetail(window, context, profile, window.window_filters.selected.index);
    try columns.close(context);
}

fn filterName(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, profile.item("window_filters", index), "name");
    return if (name.len > 0) name else try lang.format(context.arena(), "New Filter {n}", .{ .n = index + 1 });
}

fn addFilter(window: *Window, profile: ProfileRef) void {
    if (profile.append("window_filters", .{ .name = lang.text(NEW_FILTER_NAME), .enabled = true })) |added| window.window_filters.selected.index = added.index;
}

fn filterDetail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const filter = profile.item("window_filters", index);
    const card = try window.widgets.openSubsection(context, .str("knots.filter.detail"), "", "");
    const name_before = try context.arena().dupe(u8, filter.get("name"));
    const removed = try window.bind.textWithRemove(context, filter, "name", "Filter Name", "e.g., EVE Online");
    const name_after = filter.get("name");
    if (!std.mem.eql(u8, name_before, name_after)) carryRename(profile, std.mem.trim(u8, name_before, " "), std.mem.trim(u8, name_after, " "));

    var is_enabled: bool = filter.get("enabled");
    if (try window.widgets.switchRow(context, ui.Key.str("knots.filter.enabled").indexed(index), "Enabled", &is_enabled)) filter.set("enabled", is_enabled);
    try window.widgets.hintText(context, ui.Key.str("knots.filter.enabled.hint").indexed(index), "When off, this filter matches nothing.");
    const classes = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.filter.classes").indexed(index), "Window Classes");
    try window.bind.csvBox(context, filter, "class_names", "e.g., trinityWindow");
    try classes.close(context);
    try window.widgets.hintText(context, ui.Key.str("knots.filter.classes.hint").indexed(index), "Optional. Leave blank to match by Executable Names only.");
    const executables = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.filter.exes").indexed(index), "Executable Names");
    try window.bind.csvBox(context, filter, "executable_names", "e.g., exefile.exe");
    try executables.close(context);
    try window.widgets.hintText(context, ui.Key.str("knots.filter.exes.hint").indexed(index), "Separate names with commas.");
    const detect = try window.widgets.openBinding(context, ui.Key.str("knots.filter.detect").indexed(index), "Detect");
    if (try widgets.glyphButton(context, ui.Key.str("knots.filter.pick").indexed(index), .crosshair, "Pick Running Window", &style.add_button, false)) {
        window_picker.open(&window.status, window.allocator, &window.window_filters.picker, index);
        // Window Filters is the tab's last section, so the picker opens below what's in view.
        window.widgets.scrollToEnd(context, widgets.TAB_CONTENT_KEY);
    }
    try detect.close(context);
    try window.widgets.hintText(context, ui.Key.str("knots.filter.detect.hint").indexed(index), "Pick an open window to fill in this filter.");
    try picker(window, context, profile, filter);
    try card.close(context);

    if (removed) removeFilter(window, profile, index);
}

fn picker(window: *Window, context: *ui.Frame, profile: ProfileRef, filter: FilterRef) !void {
    const chosen = try window_picker.select(context, &window.window_filters.picker, .str("knots.filter.picker"), filter.index) orelse return;
    filter.setStrings("class_names", &.{chosen.class});
    filter.setStrings("executable_names", &.{chosen.executable});
    const friendly = if (std.ascii.endsWithIgnoreCase(chosen.executable, ".exe")) chosen.executable[0 .. chosen.executable.len - ".exe".len] else chosen.executable;
    filter.set("name", friendly);
    addCharacterIfMissing(profile, friendly);
    window_picker.close(&window.window_filters.picker);
}

/// A filter's windows show up as a character named after it, so one is added when a window is picked.
fn addCharacterIfMissing(profile: ProfileRef, name: []const u8) void {
    if (characterIndex(profile, name) != null) return;
    if (profile.append("characters", .{})) |added| added.set("name", name);
}

fn characterIndex(profile: ProfileRef, name: []const u8) ?usize {
    for (profile.target.characters.items, 0..) |character, index| {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, character.name, " "), name)) return index;
    }
    return null;
}

/// A filter's windows are named after it, so its character entry and hotkey group places follow a rename.
fn carryRename(profile: ProfileRef, old_name: []const u8, new_name: []const u8) void {
    if (old_name.len == 0 or new_name.len == 0 or std.mem.eql(u8, old_name, new_name)) return;
    if (characterIndex(profile, old_name)) |character_index| {
        const clash_index = characterIndex(profile, new_name);
        if (clash_index == null or clash_index == character_index) profile.item("characters", character_index).set("name", new_name);
    }
    for (0..profile.target.hotkey_groups.items.len) |group_index| {
        const group = profile.item("hotkey_groups", group_index);
        const members = group.target.characters.items;
        const old_index = for (members, 0..) |member, at| {
            if (std.mem.eql(u8, member, old_name)) break at;
        } else continue;
        const is_already_member = for (members) |member| {
            if (std.mem.eql(u8, member, new_name)) break true;
        } else false;
        if (is_already_member) group.remove("characters", old_index) else group.setStringAt("characters", old_index, new_name);
    }
}

fn removeFilter(window: *Window, profile: ProfileRef, index: usize) void {
    const name = std.mem.trim(u8, profile.target.window_filters.items[index].name, " ");
    if (name.len > 0) {
        if (characterIndex(profile, name)) |character_index| profile.remove("characters", character_index);
    }
    profile.remove("window_filters", index);
    if (window.window_filters.selected.index >= index) window.window_filters.selected.index -|= 1;
    window_picker.close(&window.window_filters.picker);
}
