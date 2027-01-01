//! The Client Windows tab's Window Filters page: a list of filters, each tracking another application's windows as clients, beside the selected one's settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const window_picker = @import("../window_picker.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const ProfileRef = session.Ref(config.Config);
const FilterRef = session.Ref(config.WindowFilter);
const Window = window_mod.Window;

const TITLE = "Window Filters";
const NEW_FILTER_NAME = "New Filter";

/// Reset each time the window opens.
pub const State = struct {
    selected: selection.Selection = .{},
    picker: ?window_picker.Picker = null,

    pub fn deinit(self: *State) void {
        window_picker.close(&self.picker);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const first_index = firstEditable(profile) orelse return emptyState(window, context, profile);
    const filters = profile.target.window_filters.items;
    const selected = &window.window_filters.selected;
    selected.clamp(filters.len);
    if (isBuiltIn(&filters[selected.index])) selected.index = first_index;
    var bench = try window.widgets.openBench(context, TITLE);
    try roster(window, context, profile);
    try bench.openDetail(context);
    try detail(window, context, profile, selected.index);
    try bench.close(context);
}

/// Instead of the list and settings, until there's a filter.
fn emptyState(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const state = try window.widgets.openEmptyBench(context, TITLE, "No window filters yet", "Add one to show another app's windows as thumbnails.");
    if (try widgets.glyphButton(context, .str("knots.filter.empty.add"), .add, "Add Window Filter", &style.add_button, false)) addFilter(window, profile);
    try state.close(context);
}

fn firstEditable(profile: ProfileRef) ?usize {
    return for (profile.target.window_filters.items, 0..) |*filter, index| {
        if (!isBuiltIn(filter)) break index;
    } else null;
}

/// The built-in EVE filter is the profile default and isn't editable here, so it's left out of the roster.
fn isBuiltIn(filter: *const config.WindowFilter) bool {
    return std.mem.eql(u8, filter.name, config.WindowFilter.default.name);
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const list = try window.widgets.openRoster(context, .str("knots.filter.roster"));
    for (profile.target.window_filters.items, 0..) |*filter, index| {
        if (isBuiltIn(filter)) continue;
        var row: roster_mod.Row = try .open(&window.widgets, context, ui.Key.str("knots.filter.row").indexed(index), index == window.window_filters.selected.index, null);
        if (row.is_picked) window.window_filters.selected.index = index;
        row.is_off = !filter.enabled;
        row.detail = try std.mem.join(context.arena(), ", ", if (filter.executable_names.items.len > 0) filter.executable_names.items else filter.class_names.items);
        try row.close(context, try filterName(window, context, profile, index), 0, .{ .text = if (filter.enabled) "" else lang.text("Disabled") });
    }
    const action = try list.close(context, .{
        .add_label = "Add Window Filter",
        .note = "Gives other apps a thumbnail too, matched by window class or executable.",
    });
    if (action == .add) addFilter(window, profile);
}

fn filterName(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, profile.item("window_filters", index), "name");
    return if (name.len > 0) name else try lang.format(context.arena(), "New Filter {n}", .{ .n = index + 1 });
}

fn addFilter(window: *Window, profile: ProfileRef) void {
    if (profile.append("window_filters", .{ .name = lang.text(NEW_FILTER_NAME), .enabled = true })) |added| window.window_filters.selected.index = added.index;
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const filter = profile.item("window_filters", index);
    const is_removed = try identity(window, context, profile, filter);

    const card = try window.widgets.openCard(context, "What It Matches", .{});
    window.widgets.describeRow("When off, this filter matches nothing.");
    try window.bind.toggle(context, filter, "enabled", "Enabled");
    window.widgets.describeRow("Leave blank to match by executable alone.");
    const classes = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.filter.classes").indexed(index), "Window Classes");
    try window.bind.csvBox(context, filter, "class_names", "e.g., trinityWindow");
    try classes.close(context);
    window.widgets.describeRow("Separate names with commas.");
    const executables = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.filter.exes").indexed(index), "Executable Names");
    try window.bind.csvBox(context, filter, "executable_names", "e.g., exefile.exe");
    try executables.close(context);
    window.widgets.describeRow("Fills in this filter from an open window.");
    const is_picking = if (window.window_filters.picker) |open_picker| open_picker.index == index else false;
    const pick_key = ui.Key.str("knots.filter.detect").indexed(index);
    // The list of open windows needs the row's whole width.
    const pick = if (is_picking) try window.widgets.openStackedBinding(context, pick_key, "Pick Running Window") else try window.widgets.openWrappingBinding(context, pick_key, "Pick Running Window");
    if (is_picking) {
        try picker(window, context, profile, filter);
    } else if (try widgets.glyphButton(context, ui.Key.str("knots.filter.pick").indexed(index), .crosshair, "Pick a Window", &style.add_button, false)) {
        window_picker.open(&window.status, window.allocator, &window.window_filters.picker, index);
        context.requestRedraw();
    }
    try pick.close(context);
    try card.close(context);

    if (is_removed) removeFilter(window, profile, index);
}

/// The filter's name; returns whether removing the filter was confirmed.
fn identity(window: *Window, context: *ui.Frame, profile: ProfileRef, filter: FilterRef) !bool {
    const arena = context.arena();
    const card = Rect{ .key = .str("knots.filter.head"), .style = &style.bench_head_short };
    _ = try card.open(context);
    const name_box = Rect{ .key = .str("knots.filter.name_box"), .style = &style.bench_head_name };
    _ = try name_box.open(context);
    const name_before = try arena.dupe(u8, filter.get("name"));
    const name_field = try window.widgets.openField(context, .str("knots.filter.name"), "Filter Name", "");
    try window.bind.textBox(context, filter, "name", "e.g., EVE Online");
    try name_field.close(context);
    try name_box.close(context);
    const name_after = filter.get("name");
    if (!std.mem.eql(u8, name_before, name_after)) carryRename(profile, std.mem.trim(u8, name_before, " "), std.mem.trim(u8, name_after, " "));
    try context.e(Rect{ .key = .str("knots.filter.head_spacer"), .style = &style.spacer });
    const is_removed = try window.widgets.deleteButton(context, .str("knots.filter.remove"), try lang.format(arena, "Remove {name}", .{ .name = try filterName(window, context, profile, filter.index) }));
    try card.close(context);
    return is_removed;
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
