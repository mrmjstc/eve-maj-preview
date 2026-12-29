//! The configuration window's Hotkey Groups tab: a reorderable list of groups beside the selected group's keys, behaviour and members, only its cycle keys and members in Simple Mode; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const positions = @import("../positions.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const TextInput = ui.component.TextInput;
const ProfileRef = session.Ref(config.Config);
const GroupRef = session.Ref(config.HotkeyGroup);
const Window = window_mod.Window;

const GROUP_ROW_KEY: ui.Key = .str("knots.groups.row");
const MEMBER_ROW_KEY: ui.Key = .str("knots.groups.member");
const MEMBERS_KEY: ui.Key = .str("knots.groups.members");
const ADD_MEMBER_KEY: ui.Key = .str("knots.groups.add_member");
const MEMBER_PORTRAIT_KEY: ui.Key = .str("knots.groups.member.portrait");
const CYCLE_KEYS = [_]GroupKey{
    .{ .field = "backward_key", .label = "Cycle Backward", .hint = "Switches to the previous character in this group." },
    .{ .field = "forward_key", .label = "Cycle Forward", .hint = "Switches to the next character in this group." },
};
/// Left out in Simple Mode.
const ACTION_KEYS = [_]GroupKey{
    .{ .field = "assign_key", .label = "Assign Group", .hint = "Hover a thumbnail and press this to add or remove it." },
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
    const section = try window.widgets.openSection(context, "Hotkey Groups", "Characters to cycle through with hotkeys. List them here or assign them live.", if (group_count == 0) &style.fill_section else &style.card_columns);
    if (group_count == 0) {
        const state = try window.widgets.openEmptyState(context, .str("knots.groups.empty"), "No hotkey groups yet", "A group gives a set of characters their own cycle hotkeys.");
        if (try widgets.glyphButton(context, .str("knots.groups.empty.add"), .add, "Add Group", &style.add_button, false)) {
            if (profile.append("hotkey_groups", .{})) |added| window.kept.hotkey_groups.selected.index = added.index;
        }
        try state.close(context);
        try section.close(context);
        return;
    }
    window.kept.hotkey_groups.selected.clamp(group_count);
    try roster(window, context, profile);
    try detail(window, context, profile, window.kept.hotkey_groups.selected.index);
    try section.close(context);
    if (window.session.global().get("simple_mode")) return;

    // Its own card, so it doesn't read as a setting of the selected group.
    const all = try window.widgets.openSection(context, "All Groups", "", &style.section);
    try window.bind.toggle(context, profile.child("hotkeys"), "reset_group_index_on_non_group_focus", "Reset Cycle Position When Leaving a Group");
    try window.widgets.hintText(context, .src(@src()), "Cycling a group again starts from its first character.");
    try all.close(context);
}

fn groupName(window: *Window, context: *ui.Frame, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, window.session.profile().item("hotkey_groups", index), "name");
    return if (name.len > 0) name else try lang.format(context.arena(), UNNAMED_GROUP_FORMAT, .{ .n = index + 1 });
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const groups = profile.target.hotkey_groups.items;
    const list = try window.widgets.openCardRoster(context, .str("knots.groups.roster"), true);
    var order: widgets.ReorderList = .begin(&window.widgets, context, GROUP_ROW_KEY, groups.len, 0);
    for (groups, 0..) |*group, index| {
        try window.widgets.reorderRow(context, GROUP_ROW_KEY, index);
        if (try order.next(context, index)) try groupRow(window, context, group, index, null);
    }
    if (try order.end(context)) |lifted| {
        try groupRow(window, context, &groups[lifted], lifted, try order.liftedStyle(context, list.rowsKey(), roster_mod.rowStyle(lifted == window.kept.hotkey_groups.selected.index)));
    }
    if (try list.close(context, .{ .add_label = "Add Group" }) == .add) {
        if (profile.append("hotkey_groups", .{})) |added| window.kept.hotkey_groups.selected.index = added.index;
    }

    if (window.widgets.reorderFinish(context, GROUP_ROW_KEY, groups.len)) |moved| {
        profile.move("hotkey_groups", moved.from_index, moved.before_index);
        window.kept.hotkey_groups.selected.afterMove(moved.from_index, moved.before_index);
    }
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const group = profile.item("hotkey_groups", index);
    const stack = try window.widgets.openScrollPane(context, .str("knots.groups.detail"), style.subsection_scroll);

    const identity = try window.widgets.openSubsection(context, .str("knots.groups.identity"), "", "");
    const name_before = try context.arena().dupe(u8, group.get("name"));
    const removed = try window.bind.textWithRemove(context, group, "name", "Group Name", try lang.format(context.arena(), UNNAMED_GROUP_FORMAT, .{ .n = index + 1 }));
    carryToSpaces(profile, name_before, group.get("name"));
    try identity.close(context);

    const is_simple_mode = window.session.global().get("simple_mode");
    const keys = try window.widgets.openSubsection(context, .str("knots.groups.keys"), "Hotkeys", "Keys that act on this group's characters.");
    try keyRows(window, context, group, &CYCLE_KEYS);
    if (!is_simple_mode) try keyRows(window, context, group, &ACTION_KEYS);
    try keys.close(context);
    if (!is_simple_mode) try behavior(window, context, group);

    const characters = try window.widgets.openSubsection(context, .str("knots.groups.characters"), "Characters", "The characters this group cycles through, in order.");
    // Temporary members are assigned while the app runs, so there's no list to edit.
    if (!group.get("temporary_membership")) {
        try members(window, context, group);
        try addMemberRow(window, context, group);
    } else {
        // Simple Mode neither shows nor registers the Assign Group key.
        const how = if (is_simple_mode) "Members are assigned while the app runs, with the Assign Group key. Switch to Standard to set it." else "Members are assigned while the app runs: hover a thumbnail and press the Assign Group key to toggle it in or out.";
        try window.widgets.paragraph(context, .src(@src()), how);
    }
    try characters.close(context);
    try stack.close(context);

    if (removed) {
        const name = try context.arena().dupe(u8, group.get("name"));
        profile.remove("hotkey_groups", index);
        carryToSpaces(profile, name, null);
        window.kept.hotkey_groups.selected.afterRemove(index, profile.target.hotkey_groups.items.len);
    }
}

fn keyRows(window: *Window, context: *ui.Frame, group: GroupRef, comptime keys: []const GroupKey) !void {
    inline for (keys) |key| {
        const row = try window.widgets.openWrappingBinding(context, .str("knots.groups.key:" ++ key.field), key.label);
        try window.hotkey.field(context, group, key.field);
        try row.close(context);
        try window.widgets.hintText(context, .str("knots.groups.key.hint:" ++ key.field), key.hint);
    }
}

fn behavior(window: *Window, context: *ui.Frame, group: GroupRef) !void {
    const card = try window.widgets.openSubsection(context, .str("knots.groups.behavior"), "Behavior", "How the group cycles, and how it shows on thumbnails.");
    try window.bind.toggle(context, group, "include_not_logged_in", "Include Logged-Out Clients");
    try window.widgets.hintText(context, .src(@src()), "Clients at the login screen come after the group's characters.");
    try window.bind.toggle(context, group, "stop_at_ends", "Stop at First/Last Character");
    try window.widgets.hintText(context, .src(@src()), "Pressing again at the end goes back to that character if you've switched away.");
    try window.bind.toggle(context, group, "same_system_first", "Same System First Cycling");
    try window.widgets.hintText(context, .src(@src()), "Cycles through every character in one system before moving to the next. Needs Log Monitoring.");
    try window.bind.toggle(context, group, "temporary_membership", "Temporary Membership");
    try window.widgets.hintText(context, .src(@src()), "Changes made with Assign Group are undone on restart.");
    try window.bind.toggle(context, group, "show_badge", "Show Group Badge on Thumbnails");
    try window.widgets.hintText(context, .src(@src()), "Shows the group's name on its characters' thumbnails, once Group Badge is on in the Appearance tab's Text Overlays.");
    try card.close(context);
}

/// `lifted_style` while it's being dragged, otherwise the roster's own.
fn groupRow(window: *Window, context: *ui.Frame, group: *const config.HotkeyGroup, index: usize, lifted_style: ?*const ui.Style) !void {
    const row: roster_mod.Row = try .open(&window.widgets, context, GROUP_ROW_KEY.indexed(index), index == window.kept.hotkey_groups.selected.index, lifted_style);
    if (row.is_picked) window.kept.hotkey_groups.selected.index = index;
    const badge = if (group.temporary_membership) lang.text("Temporary") else try context.arena().print("{d}", .{group.characters.items.len});
    try row.close(context, try groupName(window, context, index), 0, .{ .text = badge });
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

fn members(window: *Window, context: *ui.Frame, group: GroupRef) !void {
    const list = try window.widgets.openScrollPane(context, MEMBERS_KEY, style.members_fit);
    const names = group.target.characters.items;
    if (names.len == 0) {
        try window.widgets.paragraph(context, .src(@src()), "No characters in this group yet. Add one below, or every open client with Add Open Clients.");
    }
    var order: widgets.ReorderList = .begin(&window.widgets, context, MEMBER_ROW_KEY, names.len, 0);
    var removed_index: ?usize = null;
    for (0..names.len) |member_index| {
        try window.widgets.reorderRowByHandle(context, MEMBER_ROW_KEY, member_index, memberHandleKey(member_index));
        if (!try order.next(context, member_index)) continue;
        if (try memberRow(window, context, group, member_index, &style.member_row)) removed_index = member_index;
    }
    if (try order.end(context)) |lifted| {
        _ = try memberRow(window, context, group, lifted, try order.liftedStyle(context, MEMBERS_KEY.indexed(1), &style.member_row_lift));
    }
    try list.close(context);
    if (removed_index) |member_index| group.remove("characters", member_index);
    if (window.widgets.reorderFinish(context, MEMBER_ROW_KEY, names.len)) |moved| group.move("characters", moved.from_index, moved.before_index);
}

fn addMemberRow(window: *Window, context: *ui.Frame, group: GroupRef) !void {
    const add_row = Rect{ .key = .src(@src()), .style = &style.member_add_row };
    _ = try add_row.open(context);
    const is_focused = context.ui().focused(ADD_MEMBER_KEY.hash());
    try context.e(TextInput{ .key = ADD_MEMBER_KEY, .buf = &window.hotkey_groups.new_member, .allocator = window.allocator, .style = &style.text_input, .placeholder = lang.text("Add character name\u{2026}") });
    const is_add_clicked = try widgets.glyphButton(context, .str("knots.groups.member.add"), .add, "Add", &style.add_button, false);
    if (is_add_clicked or (is_focused and context.ui().input.containsKey(.enter))) addMember(window, group);
    if (try window.widgets.addOpenClientsButton(context, .src(@src()), &style.plain_button)) fillFromClients(window, context, group);
    try add_row.close(context);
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

/// Returns whether remove was clicked.
fn memberRow(window: *Window, context: *ui.Frame, group: GroupRef, member_index: usize, row_style: *const ui.Style) !bool {
    const row = Rect{ .key = MEMBER_ROW_KEY.indexed(member_index), .style = row_style };
    _ = try row.open(context);
    const arena = context.arena();
    // Copied, since the box can replace it before the × is drawn.
    const name = try arena.dupe(u8, group.target.characters.items[member_index]);
    const box_label = lang.text("Character Name");
    // A blank name's box shows its label.
    const shown_name = if (name.len > 0) name else box_label;
    try widgets.dragHandle(context, memberHandleKey(member_index), try lang.format(arena, "Move {name}", .{ .name = shown_name }));
    try memberPortrait(window, context, name, member_index);
    const name_key = ui.Key.str("knots.groups.member.name").indexed(member_index);
    const previous_name = window.widgets.useControlName(try arena.print("{s}, {d}", .{ box_label, member_index + 1 }));
    if (try window.bind.stringBox(context, name_key, name, "Character Name", &style.text_input)) |typed| {
        group.setStringAt("characters", member_index, typed);
    }
    _ = window.widgets.useControlName(previous_name);
    const is_removed = try widgets.crossButton(context, ui.Key.str("knots.groups.member.remove").indexed(member_index), try lang.format(arena, "Remove {name}", .{ .name = shown_name }));
    try row.close(context);
    if (try window.suggest.openClients(window.session, context, name_key, window.bind.typedText(name_key), group.target.characters.items)) |picked| group.setStringAt("characters", member_index, picked);
    return is_removed;
}

/// The character's portrait, or the default one for a name with none yet.
fn memberPortrait(window: *Window, context: *ui.Frame, name: []const u8, member_index: usize) !void {
    const key = MEMBER_PORTRAIT_KEY.indexed(member_index);
    const portrait = window.host.portraits.image(context.arena(), key, name, &style.roster_portrait) orelse
        window.images.image(.default_portrait, key.indexed(1), &style.roster_portrait);
    if (portrait) |image| try context.e(image);
}

fn memberHandleKey(member_index: usize) ui.Key {
    return ui.Key.str("knots.groups.member.handle").indexed(member_index);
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
