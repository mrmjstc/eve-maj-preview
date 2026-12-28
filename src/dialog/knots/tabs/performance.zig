//! The configuration window's Performance tab: CPU Priority and Ultra Potato Mode; main thread only.
const std = @import("std");
const ui = @import("ui");
const process_priority = @import("../../../platform/process_priority.zig");
const config = @import("../../../config.zig");
const scout = @import("../../../clients/scout.zig");
const settings_lock = @import("../../tools/settings_lock.zig");
const settings_profiles = @import("../../tools/settings_profiles.zig");
const ultra_potato = @import("../../tools/ultra_potato.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Text = ui.component.Text;
const Button = ui.component.Button;
const SelectInput = ui.component.SelectInput;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

pub const HAS_CPU_PRIORITY = process_priority.IS_SUPPORTED;
const CPU_PRIORITY_TITLE = "CPU Priority";
pub const CPU_PRIORITY_PLACE: widgets.Place = .{ .tab = .performance, .section = widgets.sectionKey(CPU_PRIORITY_TITLE) };

const PotatoScan = union(enum) {
    not_scanned,
    failed,
    found: FoundProfiles,
};

const FoundProfiles = struct {
    arena: std.heap.ArenaAllocator,
    /// Owned by `arena`.
    profiles: []const settings_profiles.Profile,
    /// Of the dropdown's options, which All Profiles leads when hasAllOption.
    selected_index: u32 = 0,

    fn hasAllOption(self: *const FoundProfiles) bool {
        return self.profiles.len > 1;
    }

    /// Null for All Profiles, or with none found.
    fn picked(self: *const FoundProfiles) ?*const settings_profiles.Profile {
        if (self.profiles.len == 0) return null;
        if (!self.hasAllOption()) return &self.profiles[0];
        return if (self.selected_index == 0) null else &self.profiles[self.selected_index - 1];
    }

    /// Leaves All Profiles picked if none is at `path`.
    fn pick(self: *FoundProfiles, path: []const u8) void {
        for (self.profiles, @intFromBool(self.hasAllOption())..) |profile, option| {
            if (std.mem.eql(u8, profile.path, path)) self.selected_index = @intCast(option);
        }
    }
};

const BackupScan = struct {
    arena: std.heap.ArenaAllocator,
    /// The settings file the list is for; owned by `arena`.
    path: []const u8,
    /// Newest first; owned by `arena`.
    backups: []const ultra_potato.Backup,
    is_failed: bool,
    selected_index: u32 = 0,
};

const LockScan = struct {
    /// The profile dropdown's selected_index it was read for.
    selected_index: u32,
    state: settings_lock.LockState,
};

/// Reset each time the window opens.
pub const State = struct {
    potato: PotatoScan = .not_scanned,
    /// Done before the next frame's dropdown, since a rescan frees the names this frame drew.
    is_potato_rescan_due: bool = false,
    /// For the one profile picked; null until one is.
    backups: ?BackupScan = null,
    /// Done before the next frame's dropdown, since a rescan frees the paths this frame drew.
    is_backup_rescan_due: bool = false,
    /// Null until read.
    lock: ?LockScan = null,
    is_lock_rescan_due: bool = false,

    pub fn deinit(self: *State) void {
        switch (self.potato) {
            .found => |*found| found.arena.deinit(),
            .not_scanned, .failed => {},
        }
        if (self.backups) |*scan| scan.arena.deinit();
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    if (HAS_CPU_PRIORITY) try cpuPriority(window, context);
    try ultraPotato(window, context);
}

fn cpuPriority(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSharedSection(context, CPU_PRIORITY_TITLE, "How much of the PC each EVE client gets. Undone when EVE-Maj Preview exits.", &style.section);
    const cpu_priority = window.session.global().child("cpu_priority");
    try window.bind.toggle(context, cpu_priority, "raise_focused_client", "Raise the Focused Client's Priority");
    try window.widgets.hintText(context, .src(@src()), "Above Normal CPU priority for the client you're in.");
    try window.bind.toggle(context, cpu_priority, "lower_background_clients", "Lower Background Clients' Priority");
    try window.widgets.hintText(context, .src(@src()), "Below Normal CPU priority for the others, once you stop switching.");
    try window.bind.toggle(context, cpu_priority, "background_efficiency_mode", "Efficiency Mode for Background Clients");
    try window.widgets.hintText(context, .src(@src()), "Less power and heat; their thumbnails may update less smoothly.");
    try window.widgets.hintText(context, .src(@src()), "Characters excluded from CPU Priority are never slowed down.");
    try section.close(context);
}

fn ultraPotato(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Ultra Potato Mode", "Sets EVE's heaviest graphics options to their lowest quality.", &style.section);
    if (window.performance.potato == .not_scanned or window.performance.is_potato_rescan_due) scanPotato(window);
    // EVE writes its settings back as it exits, undoing a change made while it runs.
    const is_eve_running = scout.anyEveClient(window.session.appContext().scout.eveWindows());
    const row = try window.widgets.openBinding(context, .src(@src()), "EVE Settings Profile");
    const paths = try potatoSelect(window, context);
    if (try widgets.glyphButton(context, .src(@src()), .refresh, "", &style.icon_button, false)) {
        window.performance.is_potato_rescan_due = true;
        window.performance.is_backup_rescan_due = true;
        window.performance.is_lock_rescan_due = true;
        context.requestRedraw();
    }
    const lock_state = if (paths) |chosen| readLock(window, chosen) else .unlocked;
    const can_write = !is_eve_running or lock_state == .locked;
    const can_apply = paths != null and can_write;
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Apply"), .disabled = !can_apply, .style = if (can_apply) &style.plain_button else &style.disabled_button })).clicked) {
        if (paths) |chosen| applyPotato(window, chosen);
    }
    const can_back_up = paths != null;
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Back Up"), .disabled = !can_back_up, .style = if (can_back_up) &style.plain_button else &style.disabled_button })).clicked) {
        if (paths) |chosen| backUpFiles(window, chosen);
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Apply backs each file up before changing it.");
    if (paths) |chosen| {
        var is_locked = lock_state == .locked;
        if (try window.widgets.checkbox(context, .src(@src()), "Lock EVE Settings", &is_locked)) setLock(window, chosen, is_locked);
        try window.widgets.hintText(context, .src(@src()), "Stops EVE saving any settings change to the profile, from graphics to window layouts.");
        try backupRow(window, context, chosen, can_write);
    }
    if (!can_write) try window.widgets.paragraph(context, .src(@src()), "Close every EVE client, or lock the settings, to apply or restore.");
    try section.close(context);
}

/// Restore and delete, for one profile only.
fn backupRow(window: *Window, context: *ui.Frame, paths: []const []const u8, can_write: bool) !void {
    const row = try window.widgets.openBinding(context, .src(@src()), "Backups");
    const key: ui.Key = .str("knots.potato.backup");
    const chosen = if (paths.len == 1) try backupSelect(window, context, key, paths[0]) else blk: {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("Pick one profile to restore"), .style = &style.muted_text });
        break :blk null;
    };
    const restorable = if (can_write) chosen else null;
    if (restorable) |backup_path| {
        if (try window.widgets.confirmButton(context, .src(@src()), "Restore", "Confirm", &style.plain_button, &style.confirm_button)) restoreBackup(window, backup_path, paths[0]);
    } else {
        _ = try context.interact(Button{ .key = .src(@src()), .label = lang.text("Restore"), .disabled = true, .style = &style.disabled_button });
    }
    if (chosen) |backup_path| {
        if (try window.widgets.confirmButton(context, .src(@src()), "\u{00D7}", "OK", &style.icon_button_danger_text, &style.icon_button_confirm)) deleteBackup(window, backup_path);
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Restore replaces the profile's settings with the chosen backup; \u{00D7} deletes it.");
}

/// The chosen backup's path, or null with the reason shown.
fn backupSelect(window: *Window, context: *ui.Frame, key: ui.Key, path: []const u8) !?[]const u8 {
    const is_stale = if (window.performance.backups) |scan| !std.mem.eql(u8, scan.path, path) else true;
    if (is_stale or window.performance.is_backup_rescan_due) scanBackups(window, path);
    const scan = if (window.performance.backups) |*scanned| scanned else return null;
    if (scan.is_failed or scan.backups.len == 0) {
        const message = if (scan.is_failed) "Failed to list backups" else "No backups yet.";
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text(message), .style = &style.muted_text });
        return null;
    }
    const arena = context.arena();
    const labels = try arena.alloc([]const u8, scan.backups.len);
    const values = try arena.alloc(u32, scan.backups.len);
    for (scan.backups, labels, values, 0..) |backup, *label, *value, index| {
        label.* = if (backup.taken_at) |stamp| try arena.print("{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}", .{ stamp.year, stamp.month, stamp.day, stamp.hour, stamp.minute, stamp.second }) else lang.text("Before Ultra Potato Mode");
        value.* = @intCast(index);
    }
    scan.selected_index = @min(scan.selected_index, scan.backups.len - 1);
    widgets.syncSelect(context, key, scan.selected_index);
    const response = try context.interact(SelectInput(u32){ .key = key, .labels = labels, .values = values, .initial_selected = scan.selected_index, .style = try widgets.fittedSelect(context, labels), .parts = .{ .popup = &style.select_popup } });
    if (response.selected) |selected| scan.selected_index = selected.value;
    try window.widgets.nameSelect(context, key, labels[scan.selected_index]);
    return scan.backups[scan.selected_index].path;
}

/// The paths the selection covers: one profile, or every one for All Profiles.
fn potatoSelect(window: *Window, context: *ui.Frame) !?[]const []const u8 {
    const key: ui.Key = .str("knots.potato.profile");
    const found = switch (window.performance.potato) {
        .found => |*found| found,
        .not_scanned, .failed => {
            const message = if (window.performance.potato == .failed) "Failed to scan for EVE settings profiles" else "Scanning for EVE settings profiles...";
            try context.e(Text{ .selectable = false, .key = key, .content = lang.text(message), .style = &style.muted_text });
            return null;
        },
    };
    if (found.profiles.len == 0) {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("No EVE settings profiles found"), .style = &style.muted_text });
        return null;
    }
    const arena = context.arena();
    const has_all = found.hasAllOption();
    const option_count = found.profiles.len + @intFromBool(has_all);
    const labels = try arena.alloc([]const u8, option_count);
    const values = try arena.alloc(u32, option_count);
    if (has_all) labels[0] = lang.text("All Profiles");
    for (found.profiles, @intFromBool(has_all)..) |profile, index| labels[index] = profile.label;
    for (values, 0..) |*value, index| value.* = @intCast(index);
    widgets.syncSelect(context, key, found.selected_index);
    const response = try context.interact(SelectInput(u32){ .key = key, .labels = labels, .values = values, .initial_selected = found.selected_index, .style = try widgets.fittedSelect(context, labels), .parts = .{ .popup = &style.select_popup } });
    if (response.selected) |selected| found.selected_index = selected.value;
    try window.widgets.nameSelect(context, key, labels[found.selected_index]);

    if (found.picked()) |profile| return try arena.dupe([]const u8, &.{profile.path});
    const all_paths = try arena.alloc([]const u8, found.profiles.len);
    for (found.profiles, all_paths) |profile, *path| path.* = profile.path;
    return all_paths;
}

fn scanPotato(window: *Window) void {
    window.performance.is_potato_rescan_due = false;
    const scanned: PotatoScan = if (scanProfiles(window)) |found| .{ .found = found } else |err| blk: {
        slog.err("Failed to scan EVE settings profiles: {}", .{err});
        break :blk .failed;
    };
    switch (window.performance.potato) {
        .found => |*found| found.arena.deinit(),
        .not_scanned, .failed => {},
    }
    window.performance.potato = scanned;
}

/// Keeps the picked profile picked when it's still there.
fn scanProfiles(window: *Window) !FoundProfiles {
    const environ_map = config.environMap() orelse return error.MissingEnvironment;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    errdefer arena.deinit();
    const profiles = try settings_profiles.scan(arena.allocator(), window.session.appContext().io, environ_map);
    var found: FoundProfiles = .{ .arena = arena, .profiles = profiles };
    switch (window.performance.potato) {
        .found => |*previous| if (previous.picked()) |profile| found.pick(profile.path),
        .not_scanned, .failed => {},
    }
    return found;
}

/// Done before the dropdown is drawn, since it frees the paths the last scan drew; selects the newest.
fn scanBackups(window: *Window, path: []const u8) void {
    window.performance.is_backup_rescan_due = false;
    if (window.performance.backups) |*scan| scan.arena.deinit();
    window.performance.backups = null;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    const path_copy = arena.allocator().dupe(u8, path) catch |err| {
        arena.deinit();
        slog.err("Failed to list backups of '{s}': {}", .{ path, err });
        return;
    };
    const backups = ultra_potato.listBackups(arena.allocator(), window.session.appContext().io, path) catch |err| blk: {
        slog.warn("Failed to list backups of '{s}': {}", .{ path, err });
        break :blk null;
    };
    window.performance.backups = .{ .arena = arena, .path = path_copy, .backups = backups orelse &.{}, .is_failed = backups == null };
}

fn backUpFiles(window: *Window, paths: []const []const u8) void {
    window.performance.is_backup_rescan_due = true;
    var backed_up_count: usize = 0;
    for (paths) |path| {
        const is_new = ultra_potato.backUp(window.allocator, window.session.appContext().io, path) catch |err| {
            window.status.show(.failure, "Failed to back up {path}: {err}", .{ .path = path, .err = err });
            return;
        };
        if (is_new) backed_up_count += 1;
    }
    if (backed_up_count == 0) {
        window.status.show(.success, "Unchanged since the last backup.", .{});
    } else {
        window.status.show(.success, "Backed up {n} profile(s).", .{ .n = backed_up_count });
    }
}

fn restoreBackup(window: *Window, backup_path: []const u8, path: []const u8) void {
    ultra_potato.restore(window.allocator, window.session.appContext().io, backup_path, path) catch |err| {
        window.status.show(.failure, "Failed to restore: {err}", .{ .err = err });
        return;
    };
    window.status.show(.success, "Backup restored.", .{});
}

/// Every profile in `paths` together: `mixed` unless all agree.
fn readLock(window: *Window, paths: []const []const u8) settings_lock.LockState {
    const selected_index = switch (window.performance.potato) {
        .found => |found| found.selected_index,
        .not_scanned, .failed => return .unlocked,
    };
    if (window.performance.lock) |scan| {
        if (scan.selected_index == selected_index and !window.performance.is_lock_rescan_due) return scan.state;
    }
    window.performance.is_lock_rescan_due = false;
    var combined: ?settings_lock.LockState = null;
    for (paths) |path| {
        const profile_dir = std.Io.Dir.path.dirname(path) orelse continue;
        const profile_state = settings_lock.lockState(window.allocator, window.session.appContext().io, profile_dir) catch |err| blk: {
            slog.warn("Failed to read whether '{s}' is locked: {}", .{ profile_dir, err });
            break :blk .unlocked;
        };
        combined = if (combined) |so_far| (if (so_far == profile_state) profile_state else .mixed) else profile_state;
    }
    const state = combined orelse .unlocked;
    window.performance.lock = .{ .selected_index = selected_index, .state = state };
    return state;
}

fn setLock(window: *Window, paths: []const []const u8, should_lock: bool) void {
    window.performance.is_lock_rescan_due = true;
    for (paths) |path| {
        const profile_dir = std.Io.Dir.path.dirname(path) orelse continue;
        settings_lock.setLocked(window.allocator, window.session.appContext().io, profile_dir, should_lock) catch |err| {
            window.status.show(.failure, "Failed to change the lock: {err}", .{ .err = err });
            return;
        };
    }
    if (should_lock) {
        window.status.show(.success, "EVE settings locked.", .{});
    } else {
        window.status.show(.success, "EVE settings unlocked.", .{});
    }
}

fn deleteBackup(window: *Window, backup_path: []const u8) void {
    window.performance.is_backup_rescan_due = true;
    ultra_potato.deleteBackup(window.allocator, window.session.appContext().io, backup_path) catch |err| {
        window.status.show(.failure, "Failed to delete the backup: {err}", .{ .err = err });
        return;
    };
    window.status.show(.success, "Backup deleted.", .{});
}

fn applyPotato(window: *Window, paths: []const []const u8) void {
    window.performance.is_backup_rescan_due = true;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena.deinit();
    const results = ultra_potato.applyToFiles(arena.allocator(), window.session.appContext().io, paths) catch |err| {
        slog.err("Failed to apply Ultra Potato Mode: {}", .{err});
        window.status.show(.failure, "Failed: {err}", .{ .err = err });
        return;
    };
    var changed_count: usize = 0;
    var already_set_count: usize = 0;
    var first_failure: ?ultra_potato.ApplyResult = null;
    for (results) |result| {
        if (!result.succeeded) {
            if (first_failure == null) first_failure = result;
        } else if (result.changed) changed_count += 1 else already_set_count += 1;
    }
    if (first_failure) |failure| {
        window.status.show(.failure, "Applied to {done}/{total}. Failed: {path} ({err})", .{
            .done = changed_count + already_set_count,
            .total = results.len,
            .path = failure.path,
            .err = lang.text(failure.error_message orelse "unknown error"),
        });
    } else if (changed_count > 0 and already_set_count > 0) {
        window.status.show(.success, "Applied to {changed}, already set on {already} profile(s).", .{ .changed = changed_count, .already = already_set_count });
    } else if (changed_count > 0) {
        window.status.show(.success, "Applied to {n} profile(s).", .{ .n = changed_count });
    } else {
        window.status.show(.success, "Already applied to {n} profile(s).", .{ .n = already_set_count });
    }
}
