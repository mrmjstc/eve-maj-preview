//! A grid of pills, each filled while what it names is picked, and the one of hotkey groups that thumbnail spaces and copy rules hold by name; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const hotkey_groups = @import("hotkey_groups.zig");
const style = @import("../style.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Button = ui.component.Button;
// knots doesn't export its grid types by name.
const GridTemplate = @typeInfo(@FieldType(ui.Style, "grid")).optional.child;
const GridTrack = @typeInfo(@FieldType(GridTemplate, "rows")).pointer.child;
const ProfileRef = session.Ref(config.Config);
const Window = window_mod.Window;

const COLUMNS: [3]GridTrack = @splat(.{ .fr = 1 });

pub const Pill = struct {
    label: []const u8,
    is_held: bool,
};

const GroupPill = struct {
    /// The group name it toggles; null for an unnamed group, which is named when clicked.
    name: ?[]const u8,
    /// The unnamed group's index in hotkey_groups.
    group_index: usize = 0,
};

/// The index of the one clicked, if any; `key` is of this grid alone.
pub fn show(window: *Window, context: *ui.Frame, key: ui.Key, pills: []const Pill) !?usize {
    if (pills.len == 0) return null;
    const arena = context.arena();
    const rows = try arena.alloc(GridTrack, (pills.len + COLUMNS.len - 1) / COLUMNS.len);
    @memset(rows, .{ .fixed = style.GROUP_CHIP_HEIGHT });
    const grid_style = try arena.create(ui.Style);
    grid_style.* = style.group_chip_grid.with(.{ .grid = .{ .cols = &COLUMNS, .rows = rows } });
    const grid = Rect{ .key = key, .style = grid_style };
    _ = try grid.open(context);
    var clicked: ?usize = null;
    for (pills, 0..) |pill, index| {
        window.search.captureText(pill.label);
        const pill_style = try arena.create(ui.Style);
        const look = if (pill.is_held) &style.group_chip_held else &style.group_chip;
        pill_style.* = look.with(.{
            .grid_cell = .{ .row = @intCast(index / COLUMNS.len), .col = @intCast(index % COLUMNS.len) },
        });
        if ((try context.interact(Button{
            .key = key.indexed(index + 1),
            .label = pill.label,
            .style = pill_style,
            .parts = .{ .label = if (pill.is_held) &style.group_chip_label_held else &style.group_chip_label },
        })).clicked) clicked = index;
    }
    try grid.close(context);
    return clicked;
}

/// A pill per hotkey group, filled while `holder` lists it in `groups`; a name no group has stays until clicked off.
pub fn hotkeyGroups(window: *Window, context: *ui.Frame, key: ui.Key, profile: ProfileRef, holder: anytype) !void {
    const arena = context.arena();
    var pills: std.ArrayList(Pill) = .empty;
    var groups: std.ArrayList(GroupPill) = .empty;
    for (profile.target.hotkey_groups.items, 0..) |group, group_index| {
        if (group.name.len == 0) {
            try pills.append(arena, .{ .label = try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = group_index + 1 }), .is_held = false });
            try groups.append(arena, .{ .name = null, .group_index = group_index });
            continue;
        }
        try pills.append(arena, .{ .label = group.name, .is_held = holder.target.groupIndex(group.name) != null });
        try groups.append(arena, .{ .name = group.name });
    }
    for (holder.target.groups.items) |name| {
        if (profile.target.hasHotkeyGroupNamed(name)) continue;
        try pills.append(arena, .{ .label = try lang.format(arena, "{name} (no such group)", .{ .name = name }), .is_held = true });
        try groups.append(arena, .{ .name = name });
    }
    const clicked = groups.items[try show(window, context, key, pills.items) orelse return];
    const name = clicked.name orelse try nameUnnamedGroup(arena, profile, clicked.group_index);
    if (holder.target.groupIndex(name)) |at| {
        holder.remove("groups", at);
    } else {
        holder.appendString("groups", name);
    }
}

/// Groups are held by name, so an unnamed one takes its pill's name, or the next free number.
fn nameUnnamedGroup(arena: std.mem.Allocator, profile: ProfileRef, group_index: usize) ![]const u8 {
    var number = group_index + 1;
    const name = while (true) : (number += 1) {
        const candidate = try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = number });
        if (!profile.target.hasHotkeyGroupNamed(candidate)) break candidate;
    };
    profile.item("hotkey_groups", group_index).set("name", name);
    return name;
}
