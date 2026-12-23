//! The EVE Settings tab's Backups card: undoing a copy, or deleting its backup, one EVE settings profile at a time; main thread only.
const std = @import("std");
const ui = @import("ui");
const copy_plan = @import("../../../eve_settings/copy_plan.zig");
const layout_copy = @import("../../../eve_settings/layout_copy.zig");
const copy_state = @import("copy_state.zig");
const style = @import("../style.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Text = ui.component.Text;
const BackupSet = layout_copy.BackupSet;
const Folder = copy_plan.Folder;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const LINE_KEY: ui.Key = .str("knots.settings_backups.line");

const BackupScan = struct {
    arena: std.heap.ArenaAllocator,
    /// Newest first; owned by `arena`.
    sets: []const BackupSet,
    selected_index: usize = 0,
};

/// One window's, reset as each opens.
pub const State = struct {
    /// The chosen EVE settings profile, as an index into the scanned ones.
    folder_index: usize = 0,
    /// The chosen profile's; null until read, or if that failed.
    scan: ?BackupScan = null,
    /// Done before the next frame's dropdown, since a rescan frees what this frame drew.
    is_rescan_due: bool = true,

    pub fn deinit(self: *State) void {
        if (self.scan) |*scan| scan.arena.deinit();
    }
};

/// `folders`: at least one.
pub fn show(window: *Window, context: *ui.Frame, folders: []const Folder) !void {
    const state = &window.copy_rules.backups;
    if (state.folder_index >= folders.len) {
        state.folder_index = 0;
        state.is_rescan_due = true;
    }
    if (state.is_rescan_due) readBackups(window, folders[state.folder_index].path);

    const section = try window.widgets.openSection(context, "Backups", "Every copy first backs up the files it changes. Restoring one lasts until the character it came from changes again.", &style.section);
    const folder_row = try window.widgets.openBinding(context, .src(@src()), "EVE Settings Profile");
    const labels = try context.arena().alloc([]const u8, folders.len);
    for (folders, labels) |folder, *label| label.* = folder.label;
    if (try window.bind.indexSelect(context, .str("knots.settings_backups.folder"), labels, state.folder_index)) |index| {
        state.folder_index = index;
        state.is_rescan_due = true;
        context.requestRedraw();
    }
    try folder_row.close(context);
    try backupRow(window, context, folders[state.folder_index].path);
    for (try copy_state.restoreLines(window, context.arena()), 0..) |line, index| try window.widgets.paragraph(context, LINE_KEY.indexed(index), line);
    try section.close(context);
}

fn backupRow(window: *Window, context: *ui.Frame, profile_dir: []const u8) !void {
    const row = try window.widgets.openBinding(context, .src(@src()), "Backup");
    const key: ui.Key = .str("knots.settings_backups.backup");
    if (window.copy_rules.backups.scan) |*scan| {
        if (scan.sets.len == 0) {
            try context.e(Text{ .selectable = false, .key = key, .content = lang.text("No backups yet."), .style = &style.muted_text });
        } else {
            try backupControls(window, context, key, profile_dir, scan);
        }
    } else {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("Failed to list backups"), .style = &style.muted_text });
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Restore puts the files back as they were; \u{00D7} deletes the backup. The newest 20 automatic ones are kept, and yours until you delete them.");
}

fn backupControls(window: *Window, context: *ui.Frame, key: ui.Key, profile_dir: []const u8, scan: *BackupScan) !void {
    const arena = context.arena();
    const labels = try arena.alloc([]const u8, scan.sets.len);
    for (scan.sets, labels) |set, *label| {
        const time = try set.taken_at.text(arena);
        label.* = switch (set.kind) {
            .user => time,
            .automatic => try lang.format(arena, "{time} (automatic)", .{ .time = time }),
        };
    }
    if (try window.bind.indexSelect(context, key, labels, scan.selected_index)) |index| scan.selected_index = index;
    const set = scan.sets[scan.selected_index];
    // Of this backup alone, so a click confirms only the one it was armed for.
    const set_key = ui.Key.str("knots.settings_backups.set").indexed(set.taken_at.order()).indexed(@backingInt(set.kind));
    if (try window.widgets.confirmButton(context, set_key.indexed(0), "Restore", "Confirm", &style.plain_button, &style.confirm_button)) {
        window.session.appContext().layout_copier.restore(profile_dir, set) catch |err| {
            slog.err("Failed to restore '{s}': {}", .{ profile_dir, err });
            window.status.show(.failure, "Failed to restore: {err}", .{ .err = err });
        };
    }
    if (try window.widgets.confirmButton(context, set_key.indexed(1), "\u{00D7}", "OK", &style.icon_button_danger_text, &style.icon_button_confirm)) {
        deleteBackup(window, profile_dir, set);
        context.requestRedraw();
    }
}

/// Keeps the chosen backup chosen if it's still there, else picks the newest.
fn readBackups(window: *Window, profile_dir: []const u8) void {
    const state = &window.copy_rules.backups;
    state.is_rescan_due = false;
    var chosen: ?BackupSet = null;
    if (state.scan) |*scan| {
        // The newest gives way to a newer one.
        if (scan.selected_index > 0) chosen = scan.sets[scan.selected_index];
        scan.arena.deinit();
    }
    state.scan = null;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    const sets = layout_copy.listBackups(arena.allocator(), window.session.appContext().io, profile_dir) catch |err| {
        arena.deinit();
        slog.err("Failed to list the backups in '{s}': {}", .{ profile_dir, err });
        return;
    };
    var selected_index: usize = 0;
    if (chosen) |set| {
        for (sets, 0..) |candidate, index| {
            if (candidate.eql(set)) selected_index = index;
        }
    }
    state.scan = .{ .arena = arena, .sets = sets, .selected_index = selected_index };
}

fn deleteBackup(window: *Window, profile_dir: []const u8, set: BackupSet) void {
    window.copy_rules.backups.is_rescan_due = true;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena.deinit();
    layout_copy.deleteBackups(arena.allocator(), window.session.appContext().io, profile_dir, set) catch |err| {
        window.status.show(.failure, "Failed to delete the backup: {err}", .{ .err = err });
        return;
    };
    window.status.show(.success, "Backup deleted.", .{});
}
