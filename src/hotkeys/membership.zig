//! Changes to cycle exclusions, check marks and hotkey-group membership.
const std = @import("std");
const window_id = @import("../platform/window_id.zig");
const animation = @import("../clients/animation.zig");
const scout = @import("../clients/scout.zig");
const config = @import("../config.zig");
const set = @import("../thumbnail/set.zig");
const commands_mod = @import("commands.zig");
const log = @import("../log.zig");

const Commands = commands_mod.Commands;
const ThumbnailSet = set.ThumbnailSet;
const WindowId = window_id.WindowId;
const slog = log.Scoped("hotkeys");

const Clearing = struct {
    clears_exclusion: bool,
    clears_check_mark: bool,
};

const Departure = enum { logout, close };

pub fn toggleExclusion(commands: *const Commands, source: WindowId) void {
    if (!commands.live().allowsClientMarks()) {
        slog.debug("Ignoring exclusion toggle in Simple Mode", .{});
        return;
    }
    const client = commands.roster.byWindow(source) orelse return;
    const character_name = client.character_name;

    // Exclusions are by name, and every login-screen window shares "EVE", so one toggle would hit them all.
    if (scout.isGenericCharacterName(character_name)) {
        slog.debug("Ignoring exclusion toggle for a login-screen client", .{});
        return;
    }

    const is_excluded = commands.exclusions.toggle(character_name) catch |err| {
        slog.err("Failed to toggle exclusion for '{s}': {}", .{ character_name, err });
        return;
    };
    // The excluded list's order changed, so its cycle position no longer means anything.
    commands.cycle.excluded_index = null;
    commands.roster.bumpByName(character_name);

    if (is_excluded and commands.live().exclusion.auto_minimize_excluded) {
        animation.minimizeClient(commands.live(), source);
    }

    commands.notifier.notify(source, .{ .notification_type = .cycle_exclusion, .state = if (is_excluded) .excluded else .included });

    slog.info("Toggled cycle exclusion for {s}: {s}", .{
        character_name,
        if (is_excluded) "Excluded" else "Included",
    });
}

/// After the roster's sync: each character who logged out or closed their client loses their cycle exclusion and check mark, if the profile asks.
pub fn clearDeparted(commands: *const Commands, scout_result: *const scout.UpdateResult) void {
    const clearing: Clearing = .{
        .clears_exclusion = commands.live().exclusion.logout_clears_exclusion,
        .clears_check_mark = commands.live().check_mark.logout_clears_check_mark,
    };
    if (!clearing.clears_exclusion and !clearing.clears_check_mark) return;
    for (scout_result.name_changes.items) |change| {
        if (!scout.isGenericCharacterName(change.new_name) or scout.isGenericCharacterName(change.old_name)) continue;
        clearMarks(commands, clearing, change.old_name, .logout);
    }
    for (scout_result.closed_windows.items) |closed| {
        // A filter's windows all share its name, so its marks stay while any of them is open.
        if (isOpen(scout_result.windows, closed.character_name)) continue;
        clearMarks(commands, clearing, closed.character_name, .close);
    }
}

pub fn toggleCheckMark(commands: *const Commands, source: WindowId) void {
    if (!commands.live().allowsClientMarks()) {
        slog.debug("Ignoring check mark toggle in Simple Mode", .{});
        return;
    }
    const client = commands.roster.byWindow(source) orelse return;
    const character_name = client.character_name;

    // Check marks are by name, and every login-screen window shares "EVE", so one toggle would hit them all.
    if (scout.isGenericCharacterName(character_name)) {
        slog.debug("Ignoring check mark toggle for a login-screen client", .{});
        return;
    }

    const is_checked = commands.check_marks.toggle(character_name) catch |err| {
        slog.err("Failed to toggle check mark for '{s}': {}", .{ character_name, err });
        return;
    };
    commands.roster.bumpByName(character_name);
    slog.info("Toggled check mark for {s}: {s}", .{ character_name, if (is_checked) "Checked" else "Unchecked" });
}

/// No-op if nothing's hovered.
pub fn assignHoveredToGroup(commands: *const Commands, thumbnail_set: *ThumbnailSet, group_index: usize) void {
    if (group_index >= commands.config.hotkey_groups.items.len) {
        slog.err("Failed to assign to group: index {} is out of range", .{group_index});
        return;
    }

    const thumbnail = thumbnail_set.thumbnailUnderCursor() orelse {
        slog.debug("Group {} assign pressed but no thumbnail is under the cursor", .{group_index});
        return;
    };

    const group = &commands.config.hotkey_groups.items[group_index];
    const character_name = thumbnail.character_name;

    const added = commands.store.toggleGroupMember(group_index, character_name) catch |err| {
        slog.err("Failed to toggle '{s}' in group {} '{s}': {}", .{ character_name, group_index, group.name, err });
        return;
    };
    if (added) {
        slog.info("Added {s} to group {} [{s}]", .{ character_name, group_index, group.name });
    } else {
        slog.info("Removed {s} from group {} [{s}]", .{ character_name, group_index, group.name });
    }

    // The old index may now point at a shifted member.
    if (group_index < commands.cycle.group_cursors.items.len) commands.cycle.group_cursors.items[group_index] = null;

    // Before the reflow, so the reflow's render already has the new label.
    thumbnail_set.refreshGroupBadge(thumbnail);
    // Membership decides which space a character goes to, and its order there.
    thumbnail_set.reflowIfSpacesActive();
    thumbnail_set.renderThumbnail(thumbnail) catch |err| {
        slog.err("Failed to render thumbnail after group assignment: {}", .{err});
    };

    var group_label_buffer: [config.HotkeyGroup.display_name_size]u8 = undefined;
    const group_label = group.displayName(&group_label_buffer, group_index);
    commands.notifier.notify(thumbnail.source_window, .{
        .notification_type = .group_membership,
        .state = if (added) .added else .removed,
        .target = group_label,
    });
}

fn clearMarks(commands: *const Commands, clearing: Clearing, character_name: []const u8, departure: Departure) void {
    if (clearing.clears_exclusion and commands.exclusions.remove(character_name)) {
        commands.cycle.excluded_index = null;
        slog.info("Cleared cycle exclusion for {s} on {t}", .{ character_name, departure });
    }
    if (clearing.clears_check_mark and commands.check_marks.remove(character_name)) {
        slog.info("Cleared check mark for {s} on {t}", .{ character_name, departure });
    }
}

fn isOpen(windows: []const scout.EveWindow, character_name: []const u8) bool {
    for (windows) |window| {
        if (std.mem.eql(u8, window.character_name, character_name)) return true;
    }
    return false;
}
