//! The configuration window's Hotkey Groups tab: a reorderable list of groups beside the selected group's members, keys and behaviour, of which Simple Mode shows only the members and cycle keys; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const faces = @import("../faces.zig");
const glyphs = @import("../glyphs.zig");
const hotkey = @import("../hotkey.zig");
const positions = @import("../positions.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Canvas = ui.component.Canvas;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const TextInput = ui.component.TextInput;
const ProfileRef = session.Ref(config.Config);
const GroupRef = session.Ref(config.HotkeyGroup);
const Window = window_mod.Window;

const GROUP_ROW_KEY: ui.Key = .str("knots.groups.row");
const MEMBER_ROW_KEY: ui.Key = .str("knots.groups.member");
const MEMBERS_KEY: ui.Key = .str("knots.groups.members");
const ADD_MEMBER_KEY: ui.Key = .str("knots.groups.add_member");
/// English, for lang.format.
const REMOVE_FORMAT = "Remove {name}";
const CYCLE_KEYS = [_]GroupKey{
    .{ .field = "forward_key", .label = "Cycle Forward", .hint = "Next character in this group." },
    .{ .field = "backward_key", .label = "Cycle Backward", .hint = "Previous character in this group." },
};
/// Left out in Simple Mode.
const ACTION_KEYS = [_]GroupKey{
    .{ .field = "assign_key", .label = "Assign Group", .hint = "Adds or removes the character under the mouse." },
    .{ .field = "minimize_key", .label = "Minimize Group", .hint = "Minimizes every open client in this group." },
    .{ .field = "close_key", .label = "Close Group", .hint = "Closes every open client in this group." },
};
/// An unnamed group's name wherever the dialog shows it; English, for lang.format with `.n` counting from 1.
pub const UNNAMED_GROUP_FORMAT = "Hotkey Group {n}";

const GroupKey = struct { field: []const u8, label: []const u8, hint: []const u8 };

/// Reset each time the window opens.
pub const State = struct {
    /// The name typed into the add-member box; owned, freed in deinit.
    new_member: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        self.new_member.deinit(allocator);
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: selection.Selection = .{},
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const group_count = profile.target.hotkey_groups.items.len;
    if (group_count == 0) return emptyState(window, context, profile);
    window.kept.hotkey_groups.selected.clamp(group_count);
    const logged_in_names = try positions.openClients(window.session, context.arena());
    var bench = try window.widgets.openBench(context, "Hotkey Groups");
    const list_column = try window.widgets.openRosterColumn(context, .str("knots.groups.list_column"));
    try roster(window, context, profile, logged_in_names);
    if (!window.session.global().get("simple_mode")) try everyGroup(window, context, profile);
    try list_column.close(context);
    try bench.openDetail(context);
    try detail(window, context, profile, logged_in_names);
    try bench.close(context);
}

/// How many of a group's `names` are logged in, in `arena`.
pub fn loggedInCount(arena: std.mem.Allocator, names: []const []const u8, logged_in_names: []const []const u8) ![]const u8 {
    var online_count: usize = 0;
    for (names) |name| online_count += @intFromBool(positions.isListed(logged_in_names, name));
    return lang.format(arena, "{online} of {total} logged in", .{ .online = online_count, .total = names.len });
}

/// A cycle key after which way it goes, which is English, or nothing while it isn't set; compact where its caps would be wider than `room`.
pub fn showCycleKey(context: *ui.Frame, key: ui.Key, direction: []const u8, keys: config.KeyList, room: ?f32) !void {
    if (keys.isEmpty()) return;
    const labelled = Rect{ .key = key, .style = &style.cycle_key };
    _ = try labelled.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(direction), .style = &style.muted_text });
    try hotkey.showCombo(context, key.indexed(2), keys.slice()[0], room);
    try labelled.close(context);
}

/// Instead of the list and details, until there's a group.
fn emptyState(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const state = try window.widgets.openEmptyBench(context, "Hotkey Groups", "No hotkey groups yet", "A group gives a set of characters their own cycle hotkeys.");
    if (try widgets.glyphButton(context, .str("knots.groups.empty.add"), .add, "Add Group", &style.add_button, false)) addGroup(window, profile);
    try state.close(context);
}

fn addGroup(window: *Window, profile: ProfileRef) void {
    if (profile.append("hotkey_groups", .{})) |added| window.kept.hotkey_groups.selected.index = added.index;
}

fn groupName(window: *Window, context: *ui.Frame, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, window.session.profile().item("hotkey_groups", index), "name");
    return if (name.len > 0) name else try lang.format(context.arena(), UNNAMED_GROUP_FORMAT, .{ .n = index + 1 });
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef, logged_in_names: []const []const u8) !void {
    const groups = profile.target.hotkey_groups.items;
    const list = try window.widgets.openRoster(context, .str("knots.groups.roster"));
    var order: widgets.ReorderList = .begin(&window.widgets, context, GROUP_ROW_KEY, groups.len, 0);
    for (groups, 0..) |*group, index| {
        try window.widgets.reorderRow(context, GROUP_ROW_KEY, index);
        if (try order.next(context, index)) try groupRow(window, context, group, index, logged_in_names, null);
    }
    if (try order.end(context)) |lifted| {
        const lifted_style = try order.liftedStyle(context, list.rowsKey(), roster_mod.rowStyle(lifted == window.kept.hotkey_groups.selected.index));
        try groupRow(window, context, &groups[lifted], lifted, logged_in_names, lifted_style);
    }
    const action = try list.close(context, .{ .add_label = "Add Group" });

    if (window.widgets.reorderFinish(context, GROUP_ROW_KEY, groups.len)) |moved| {
        profile.move("hotkey_groups", moved.from_index, moved.before_index);
        window.kept.hotkey_groups.selected.afterMove(moved.from_index, moved.before_index);
    }
    // After the reorder, which reads `groups`, since adding can move the list.
    if (action == .add) addGroup(window, profile);
}

fn everyGroup(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const card = try window.widgets.openCard(context, "Every Group", .{});
    window.widgets.describeRow("Coming back starts from the top.");
    try window.bind.toggle(context, profile.child("hotkeys"), "reset_group_index_on_non_group_focus", "Start Over When Leaving");
    try card.close(context);
}

/// `lifted_style` while it's being dragged, otherwise the roster's own; `logged_in_names` borrows from positions.openClients.
fn groupRow(window: *Window, context: *ui.Frame, group: *const config.HotkeyGroup, index: usize, logged_in_names: []const []const u8, lifted_style: ?*const ui.Style) !void {
    var row: roster_mod.Row = try .open(&window.widgets, context, GROUP_ROW_KEY.indexed(index), index == window.kept.hotkey_groups.selected.index, lifted_style);
    if (row.is_picked) window.kept.hotkey_groups.selected.index = index;
    row.detail = if (group.temporary_membership) lang.text("Temporary") else try loggedInCount(context.arena(), group.characters.items, logged_in_names);
    const has_keys = !group.backward_key.isEmpty() or !group.forward_key.isEmpty();
    try row.close(context, try groupName(window, context, index), 0, .{
        .text = if (has_keys) "" else lang.text("No keys"),
        .keys = firstKey(group.backward_key),
        .more_keys = firstKey(group.forward_key),
        .conflicts = window.hotkey.conflicts,
    });
}

/// A list row has no room for the others that do the same.
fn firstKey(keys: config.KeyList) config.KeyList {
    return if (keys.isEmpty()) .empty else .one(keys.slice()[0]);
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, logged_in_names: []const []const u8) !void {
    const index = window.kept.hotkey_groups.selected.index;
    const group = profile.item("hotkey_groups", index);
    const is_removed = try identity(window, context, profile, group);

    const is_simple_mode = window.session.global().get("simple_mode");
    var columns = try window.widgets.openColumns(context, .str("knots.group.columns"));
    try memberCard(window, context, group, logged_in_names, is_simple_mode);
    try columns.next(context);
    const keys = try window.widgets.openCard(context, "Keys", .{});
    try keyRows(window, context, group, &CYCLE_KEYS);
    if (!is_simple_mode) try keyRows(window, context, group, &ACTION_KEYS);
    try keys.close(context);
    if (!is_simple_mode) try behavior(window, context, group);
    try columns.close(context);

    if (is_removed) {
        const name = try context.arena().dupe(u8, group.get("name"));
        profile.remove("hotkey_groups", index);
        carryToSpaces(profile, name, null);
        window.kept.hotkey_groups.selected.afterRemove(index, profile.target.hotkey_groups.items.len);
    }
}

/// The group's name and cycle keys; returns whether removing the group was confirmed.
fn identity(window: *Window, context: *ui.Frame, profile: ProfileRef, group: GroupRef) !bool {
    const arena = context.arena();
    const card = Rect{ .key = .str("knots.group.head"), .style = &style.bench_head_short };
    _ = try card.open(context);
    const name_box = Rect{ .key = .str("knots.group.name_box"), .style = &style.bench_head_name };
    _ = try name_box.open(context);
    const name_before = try arena.dupe(u8, group.get("name"));
    const name_field = try window.widgets.openField(context, .str("knots.group.name"), "Group Name", "");
    try window.bind.textBox(context, group, "name", try lang.format(arena, UNNAMED_GROUP_FORMAT, .{ .n = group.index + 1 }));
    try name_field.close(context);
    try name_box.close(context);
    carryToSpaces(profile, name_before, group.get("name"));

    const summary = Rect{ .key = .str("knots.group.cycle_keys"), .style = &style.bench_head_summary };
    _ = try summary.open(context);
    try showCycleKey(context, .str("knots.group.cycle_keys.back"), "Back", group.get("backward_key"), null);
    try showCycleKey(context, .str("knots.group.cycle_keys.forward"), "Forward", group.get("forward_key"), null);
    try summary.close(context);

    const is_removed = try window.widgets.deleteButton(context, .str("knots.group.remove"), try lang.format(arena, REMOVE_FORMAT, .{ .name = try groupName(window, context, group.index) }));
    try card.close(context);
    return is_removed;
}

fn keyRows(window: *Window, context: *ui.Frame, group: GroupRef, comptime keys: []const GroupKey) !void {
    inline for (keys) |key| {
        try window.hotkey.describeRow(context, &.{group.get(key.field)}, key.hint);
        const row = try window.widgets.openWrappingBinding(context, .str("knots.groups.key:" ++ key.field), key.label);
        try window.hotkey.field(context, group, key.field);
        try row.close(context);
    }
}

fn behavior(window: *Window, context: *ui.Frame, group: GroupRef) !void {
    const card = try window.widgets.openCard(context, "Behavior", .{});
    window.widgets.describeRow("Clients at the login screen come last.");
    try window.bind.toggle(context, group, "include_not_logged_in", "Include Logged-Out Clients");
    window.widgets.describeRow("The cycle doesn't wrap round.");
    try window.bind.toggle(context, group, "stop_at_ends", "Stop at First/Last Character");
    window.widgets.describeRow("Finishes one system before the next. Needs Log Monitoring.");
    try window.bind.toggle(context, group, "same_system_first", "Same System First");
    window.widgets.describeRow("Changes made with Assign Group are undone on restart.");
    try window.bind.toggle(context, group, "temporary_membership", "Temporary Membership");
    window.widgets.describeRow("The group's name, on its characters' thumbnails.");
    try window.bind.toggle(context, group, "show_badge", "Show Group Badge on Thumbnails");
    try card.close(context);
}

/// Carries a group's rename to spaces holding it, or drops it (`new_name` null), unless another group shares the name.
fn carryToSpaces(profile: ProfileRef, old_name: []const u8, new_name: ?[]const u8) void {
    if (old_name.len == 0 or profile.target.hasHotkeyGroupNamed(old_name)) return;
    // An emptied name box is mid-edit, not a removal.
    if (new_name) |name| if (name.len == 0) return;
    for (0..profile.target.thumbnail_spaces.items.len) |space_index| {
        const space = profile.item("thumbnail_spaces", space_index);
        const group_index = space.target.groupIndex(old_name) orelse continue;
        const renamed = new_name orelse {
            space.remove("groups", group_index);
            continue;
        };
        if (space.target.groupIndex(renamed) != null) {
            space.remove("groups", group_index);
        } else {
            space.setStringAt("groups", group_index, renamed);
        }
    }
}

/// The characters the group cycles through, in order; `logged_in_names` borrows from positions.openClients.
fn memberCard(window: *Window, context: *ui.Frame, group: GroupRef, logged_in_names: []const []const u8, is_simple_mode: bool) !void {
    // Temporary members are assigned while the app runs, so there's no list to edit.
    if (group.get("temporary_membership")) {
        const card = try window.widgets.openCard(context, "Members", .{ .fills_column = true });
        // Simple Mode neither shows nor registers the Assign Group key.
        const how = if (is_simple_mode) "Members are assigned while the app runs, with the Assign Group key. Switch to Standard to set it." else "Members are assigned while the app runs: hover a thumbnail and press the Assign Group key to toggle it in or out.";
        try widgets.cardText(context, .str("knots.group.members.temporary"), &.{how});
        return card.close(context);
    }
    const names = group.target.characters.items;
    const card = try window.widgets.openCard(context, "Members", .{
        .hint = if (names.len > 1) "Drag to reorder." else "",
        .fills_column = true,
    });
    try memberRows(window, context, group, logged_in_names);
    try context.e(Rect{ .key = .str("knots.group.members.spacer"), .style = &style.item_spacer });
    try addMemberRow(window, context, group);
    try card.close(context);
}

fn memberRows(window: *Window, context: *ui.Frame, group: GroupRef, logged_in_names: []const []const u8) !void {
    const names = group.target.characters.items;
    if (names.len == 0) return widgets.cardText(context, .str("knots.group.members.none"), &.{"No characters in this group yet."});
    const ui_state = context.ui();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, MEMBERS_KEY.hash());
    const rows = Rect{ .key = MEMBERS_KEY, .style = &style.item_rows };
    _ = try rows.open(context);
    var order: widgets.ReorderList = .begin(&window.widgets, context, MEMBER_ROW_KEY, names.len, 0);
    var removed_index: ?usize = null;
    for (0..names.len) |member_index| {
        try window.widgets.reorderRowAroundButton(context, MEMBER_ROW_KEY, member_index, memberRemoveKey(member_index));
        if (!try order.next(context, member_index)) continue;
        const is_lit = ui_state.isHoveredWithin(MEMBER_ROW_KEY.indexed(member_index).hash());
        if (try memberRow(window, context, group, member_index, logged_in_names, memberRowStyle(member_index, is_lit))) removed_index = member_index;
    }
    if (try order.end(context)) |lifted| {
        _ = try memberRow(window, context, group, lifted, logged_in_names, try order.liftedStyle(context, MEMBERS_KEY, &style.item_row));
    }
    try rows.close(context);
    if (removed_index) |member_index| group.remove("characters", member_index);
    if (window.widgets.reorderFinish(context, MEMBER_ROW_KEY, names.len)) |moved| group.move("characters", moved.from_index, moved.before_index);
}

/// Returns whether remove was clicked.
fn memberRow(window: *Window, context: *ui.Frame, group: GroupRef, member_index: usize, logged_in_names: []const []const u8, row_style: *const ui.Style) !bool {
    const arena = context.arena();
    const key = MEMBER_ROW_KEY.indexed(member_index);
    const row = Rect{ .key = key, .interactive = true, .style = row_style };
    _ = try row.open(context);
    const name = group.target.characters.items[member_index];
    const shown_name = if (name.len > 0) name else try lang.format(arena, "Character {n}", .{ .n = member_index + 1 });
    try context.e(Canvas{ .key = widgets.partKey(key, .grip), .commands = try glyphs.commands(arena, .grip, style.DRAG_GRIP_SIZE, style.MUTED.value), .style = &style.drag_grip });
    const number = Rect{ .key = key.indexed(1), .style = &style.item_number };
    _ = try number.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = try arena.print("{d}", .{member_index + 1}), .style = &style.muted_text });
    try number.close(context);
    try faces.show(window, context, key.indexed(3), name, .small, positions.isListed(logged_in_names, name));

    const lines = Rect{ .key = key.indexed(4), .style = &style.item_lines };
    _ = try lines.open(context);
    window.search.captureText(shown_name);
    try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = shown_name, .style = &style.item_name });
    const system_name = try positions.systemName(window.session, arena, name);
    if (system_name.len > 0) try context.e(Text{ .selectable = false, .key = key.indexed(6), .content = system_name, .style = &style.row_hint });
    try lines.close(context);
    const is_removed = try widgets.crossButton(context, memberRemoveKey(member_index), try lang.format(arena, REMOVE_FORMAT, .{ .name = shown_name }));
    try row.close(context);
    return is_removed;
}

fn memberRowStyle(member_index: usize, is_lit: bool) *const ui.Style {
    if (member_index == 0) return if (is_lit) &style.item_row_lit else &style.item_row;
    return if (is_lit) &style.item_row_divided_lit else &style.item_row_divided;
}

fn addMemberRow(window: *Window, context: *ui.Frame, group: GroupRef) !void {
    const taken = group.target.characters.items;
    const row = Rect{ .key = .str("knots.groups.member.add_row"), .style = if (taken.len > 0) &style.item_add_row_divided else &style.item_add_row };
    _ = try row.open(context);
    const is_focused = context.ui().focused(ADD_MEMBER_KEY.hash());
    try context.e(TextInput{ .key = ADD_MEMBER_KEY, .buf = &window.hotkey_groups.new_member, .allocator = window.allocator, .style = &style.text_input, .placeholder = lang.text("Add character name\u{2026}") });
    const is_add_clicked = try widgets.glyphButton(context, .str("knots.groups.member.add"), .add, "Add", &style.add_button, false);
    if (is_add_clicked or (is_focused and context.ui().input.containsKey(.enter))) addMember(window, group);
    const room = window.widgets.columnRowRoom() - style.MIN_ADD_BOX_WIDTH - try widgets.glyphButtonWidth(context, "Add") - 2 * style.item_add_row.gap.?;
    if (try window.widgets.fittedAddOpenClientsButton(context, .str("knots.groups.member.add_open"), room)) fillFromClients(window, context, group);
    try row.close(context);
    if (try window.suggest.openClients(window.session, context, ADD_MEMBER_KEY, window.hotkey_groups.new_member.items, group.target.characters.items)) |picked| {
        window.hotkey_groups.new_member.clearRetainingCapacity();
        try window.hotkey_groups.new_member.appendSlice(window.allocator, picked);
    }
}

fn addMember(window: *Window, group: GroupRef) void {
    const name = std.mem.trim(u8, window.hotkey_groups.new_member.items, " ");
    if (name.len == 0) return;
    group.appendString("characters", name);
    window.hotkey_groups.new_member.clearRetainingCapacity();
}

fn memberRemoveKey(member_index: usize) ui.Key {
    return MEMBER_ROW_KEY.indexed(member_index).indexed(7);
}

/// Adds every logged-in client the group doesn't list yet.
fn fillFromClients(window: *Window, context: *ui.Frame, group: GroupRef) void {
    const names = positions.clientsNotIn(window.session, &window.status, context.arena(), group.target.characters.items) orelse return;
    for (names) |name| group.appendString("characters", name);
    if (names.len > 0) {
        window.status.show(.success, "Added {n} character(s) to hotkey group", .{ .n = names.len });
    } else {
        window.status.show(.info, "All open EVE clients are already in this group", .{});
    }
}
