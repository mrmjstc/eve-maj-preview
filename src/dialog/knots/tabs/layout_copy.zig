//! The Performance tab's Copy EVE Settings section: one character's overview and window layout copied to others, and the backups that undo it; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const character_names = @import("../../../eve_settings/character_names.zig");
const running_clients = @import("../../../eve_settings/running_clients.zig");
const dated_backup = @import("../../tools/dated_backup.zig");
const layout_copy = @import("../../tools/layout_copy.zig");
const settings_profiles = @import("../../tools/settings_profiles.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Text = ui.component.Text;
const Button = ui.component.Button;
const SelectInput = ui.component.SelectInput;
const CharacterId = running_clients.CharacterId;
const Report = layout_copy.Report;
const Stamp = dated_backup.Stamp;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const TARGET_KEY: ui.Key = .str("knots.layout_copy.target");
const SKIPPED_KEY: ui.Key = .str("knots.layout_copy.skipped");

const ProfileScan = struct {
    arena: std.heap.ArenaAllocator,
    /// Owned by `arena`.
    profiles: []const settings_profiles.Profile,
    selected_index: u32 = 0,
};

/// One settings profile's characters and backups.
const CharacterScan = struct {
    arena: std.heap.ArenaAllocator,
    /// Owned by `arena`.
    characters: []const CharacterId,
    /// Whether each of `characters` gets the copy; owned by `arena`.
    is_target: []bool,
    source_index: u32 = 0,
    /// Newest first; owned by `arena`.
    backups: []const Stamp,
    backup_index: u32 = 0,
};

/// The scanned characters as this frame names them.
const Names = struct {
    /// Each character's name, or its ID until that's known.
    labels: []const []const u8,
    unnamed: []const CharacterId,
};

const Counts = struct { written: usize = 0, skipped: usize = 0 };

/// One window's, reset as each opens.
pub const State = struct {
    /// Null until scanned, or if that failed.
    profiles: ?ProfileScan = null,
    /// The chosen profile's; null until read, or if that failed.
    characters: ?CharacterScan = null,
    /// Done before the next frame's dropdowns, since a rescan frees what this frame drew.
    is_profile_rescan_due: bool = true,
    is_character_rescan_due: bool = true,
    /// In the dropdowns' keys, as a dropdown remembers which row was picked, and a rescan can change what the rows are.
    profile_scan_count: usize = 0,
    character_scan_count: usize = 0,
    copies_overview: bool = true,
    copies_windows: bool = true,
    /// Holds `skipped`.
    skipped_arena: ?std.heap.ArenaAllocator = null,
    /// Why the last copy or restore left files alone, a line for each reason.
    skipped: []const []const u8 = &.{},
    names: character_names.Lookup = .{},

    pub fn deinit(self: *State) void {
        if (self.profiles) |*scan| scan.arena.deinit();
        if (self.characters) |*scan| scan.arena.deinit();
        if (self.skipped_arena) |*arena| arena.deinit();
        self.names.deinit();
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const state = &window.layout_copy;
    if (state.is_profile_rescan_due) scanProfiles(window);
    const section = try window.widgets.openSection(context, "Copy EVE Settings", "Gives one character's overview and window layout to your others.", &style.section);
    const row = try window.widgets.openBinding(context, .src(@src()), "EVE Settings Profile");
    const profile_dir = try profileSelect(window, context);
    if (try widgets.glyphButton(context, .src(@src()), .refresh, "", &style.icon_button, false)) {
        state.is_profile_rescan_due = true;
        context.requestRedraw();
    }
    try row.close(context);
    if (profile_dir) |chosen| {
        if (state.is_character_rescan_due) scanCharacters(window, chosen);
        if (state.characters) |*scan| {
            if (scan.characters.len > 0) {
                try copyRows(window, context, chosen, scan);
            } else {
                try window.widgets.paragraph(context, .src(@src()), "No character has used this profile yet.");
            }
        }
    }
    try section.close(context);
}

/// Between frames, whichever tab is open; whether a lookup ended, and the window needs a frame to show it.
pub fn takeLookup(window: *Window) bool {
    if (!window.layout_copy.names.isFinished()) return false;
    // Sorted by name again.
    window.layout_copy.is_character_rescan_due = true;
    const found_count = window.layout_copy.names.finish(window.session.appContext().character_ids) catch |err| {
        slog.err("Failed to save the names looked up: {}", .{err});
        window.status.show(.failure, "Failed to look up names: {err}", .{ .err = err });
        return true;
    };
    if (found_count == 0) {
        window.status.show(.failure, "No names found. The log says why.", .{});
    } else {
        window.status.show(.success, "Found {n} name(s).", .{ .n = found_count });
    }
    return true;
}

fn copyRows(window: *Window, context: *ui.Frame, profile_dir: []const u8, scan: *CharacterScan) !void {
    const state = &window.layout_copy;
    const names = try characterNames(window, context.arena(), scan.characters);
    try sourceRow(window, context, scan, &names);
    if (names.unnamed.len > 0) try lookupRow(window, context, names.unnamed);
    _ = try window.widgets.checkbox(context, .src(@src()), "Copy Overview", &state.copies_overview);
    try window.widgets.hintText(context, .src(@src()), "Tabs, presets, columns and colors. EVE keeps one overview per account, so it changes for every character on it.");
    _ = try window.widgets.checkbox(context, .src(@src()), "Copy Window Layout", &state.copies_windows);
    try window.widgets.hintText(context, .src(@src()), "Where the windows inside EVE are and how they're stacked, with the Neocom's width and the ship HUD's position.");
    if (state.copies_overview) try unknownAccounts(window, context, scan, &names);
    try targetRows(window, context, profile_dir, scan, &names);
    try backupRow(window, context, profile_dir, scan);
    // Last, as a copy or restore above frees the lines before these.
    for (state.skipped, 0..) |line, index| try window.widgets.paragraph(context, SKIPPED_KEY.indexed(index), line);
}

fn sourceRow(window: *Window, context: *ui.Frame, scan: *CharacterScan, names: *const Names) !void {
    const row = try window.widgets.openBinding(context, .src(@src()), "Copy From");
    const key: ui.Key = .str("knots.layout_copy.source");
    if (try indexSelect(window, context, key.indexed(window.layout_copy.character_scan_count), names.labels, scan.source_index)) |index| scan.source_index = index;
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "EVE saves a character's settings when its client closes, so close it before copying from it.");
    const source_name = names.labels[scan.source_index];
    for (window.session.appContext().scout.eveWindows()) |client| {
        if (!client.is_eve_client or !std.mem.eql(u8, client.character_name, source_name)) continue;
        return window.widgets.paragraph(context, .src(@src()), try lang.format(context.arena(), "{name} is logged in, so any change made since then isn't saved yet and won't be copied.", .{ .name = source_name }));
    }
}

/// Only pressing it goes online.
fn lookupRow(window: *Window, context: *ui.Frame, unnamed: []const CharacterId) !void {
    const is_busy = window.layout_copy.names.isBusy();
    const row = try window.widgets.openBinding(context, .src(@src()), "Character Names");
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Look Up Names"), .disabled = is_busy, .style = if (is_busy) &style.disabled_button else &style.plain_button })).clicked) {
        window.layout_copy.names.start(window.allocator, unnamed) catch |err| {
            slog.err("Failed to look up character names: {}", .{err});
            window.status.show(.failure, "Failed to look up names: {err}", .{ .err = err });
        };
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Asks EVE's public server for the names of the characters shown by their ID.");
}

/// Says who the overview can't be copied from or to until their account is learned.
fn unknownAccounts(window: *Window, context: *ui.Frame, scan: *const CharacterScan, names: *const Names) !void {
    const arena = context.arena();
    if (!isAccountKnown(window, scan.characters[scan.source_index])) {
        return window.widgets.paragraph(context, .src(@src()), try lang.format(arena, "{name}'s overview can't be copied until it has logged in once while EVE-Maj Preview is running, which shows which account it's on.", .{ .name = names.labels[scan.source_index] }));
    }
    var unknown: std.ArrayList([]const u8) = .empty;
    for (scan.characters, scan.is_target, names.labels, 0..) |character, is_target, label, index| {
        if (is_target and index != scan.source_index and !isAccountKnown(window, character)) try unknown.append(arena, label);
    }
    if (unknown.items.len == 0) return;
    try window.widgets.paragraph(context, .src(@src()), try lang.format(arena, "These won't get the overview until each has logged in once while EVE-Maj Preview is running, which shows which account it's on: {names}.", .{ .names = try std.mem.join(arena, ", ", unknown.items) }));
}

fn targetRows(window: *Window, context: *ui.Frame, profile_dir: []const u8, scan: *CharacterScan, names: *const Names) !void {
    const state = &window.layout_copy;
    const row = try window.widgets.openBinding(context, .src(@src()), "Copy To");
    if (try widgets.link(context, .src(@src()), lang.text("Select All"))) @memset(scan.is_target, true);
    if (try widgets.link(context, .src(@src()), lang.text("Select None"))) @memset(scan.is_target, false);
    const has_target = for (scan.is_target, 0..) |is_target, index| {
        if (is_target and index != scan.source_index) break true;
    } else false;
    const can_copy_overview = !state.copies_overview or isAccountKnown(window, scan.characters[scan.source_index]);
    const can_copy = has_target and can_copy_overview and (state.copies_overview or state.copies_windows);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Copy"), .disabled = !can_copy, .style = if (can_copy) &style.plain_button else &style.disabled_button })).clicked) {
        copy(window, profile_dir, scan);
        context.requestRedraw();
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Skips accounts that are logged in, as EVE would undo the change when their client closes.");
    for (names.labels, scan.is_target, 0..) |label, *is_target, index| {
        if (index == scan.source_index) continue;
        _ = try window.widgets.checkbox(context, TARGET_KEY.indexed(index), label, is_target);
    }
}

fn backupRow(window: *Window, context: *ui.Frame, profile_dir: []const u8, scan: *CharacterScan) !void {
    const row = try window.widgets.openBinding(context, .src(@src()), "Backups");
    const key: ui.Key = .str("knots.layout_copy.backup");
    if (scan.backups.len == 0) {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("No backups yet."), .style = &style.muted_text });
    } else {
        const labels = try context.arena().alloc([]const u8, scan.backups.len);
        for (scan.backups, labels) |stamp, *label| label.* = try stamp.text(context.arena());
        if (try indexSelect(window, context, key.indexed(window.layout_copy.character_scan_count), labels, scan.backup_index)) |index| scan.backup_index = index;
        const stamp = scan.backups[scan.backup_index];
        // Of this backup alone, so a click confirms only the one it was armed for.
        const restore_key: ui.Key = .str("knots.layout_copy.restore");
        const delete_key: ui.Key = .str("knots.layout_copy.delete");
        if (try window.widgets.confirmButton(context, restore_key.indexed(stamp.order()), "Restore", "Confirm", &style.plain_button, &style.confirm_button)) {
            restore(window, profile_dir, scan, stamp);
            context.requestRedraw();
        }
        if (try window.widgets.confirmButton(context, delete_key.indexed(stamp.order()), "\u{00D7}", "OK", &style.icon_button_danger_text, &style.icon_button_confirm)) {
            deleteBackups(window, profile_dir, stamp);
            context.requestRedraw();
        }
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Each copy first backs up the files it changes. Restore puts them back as they were; \u{00D7} deletes the backup.");
}

/// The chosen profile's folder, or null with the reason shown.
fn profileSelect(window: *Window, context: *ui.Frame) !?[]const u8 {
    const state = &window.layout_copy;
    const key: ui.Key = .str("knots.layout_copy.profile");
    const scan = if (state.profiles) |*scan| scan else {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("Failed to scan for EVE settings profiles"), .style = &style.muted_text });
        return null;
    };
    if (scan.profiles.len == 0) {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("No EVE settings profiles found"), .style = &style.muted_text });
        return null;
    }
    const labels = try context.arena().alloc([]const u8, scan.profiles.len);
    for (scan.profiles, labels) |profile, *label| label.* = profile.label;
    if (try indexSelect(window, context, key.indexed(state.profile_scan_count), labels, scan.selected_index)) |index| {
        scan.selected_index = index;
        state.is_character_rescan_due = true;
        clearSkipped(state);
    }
    return std.Io.Dir.path.dirname(scan.profiles[scan.selected_index].path);
}

/// A dropdown of `labels`, returning the index picked this frame.
fn indexSelect(window: *Window, context: *ui.Frame, key: ui.Key, labels: []const []const u8, selected_index: u32) !?u32 {
    const values = try context.arena().alloc(u32, labels.len);
    for (values, 0..) |*value, index| value.* = @intCast(index);
    const response = try context.interact(SelectInput(u32){ .key = key, .labels = labels, .values = values, .initial_selected = selected_index, .style = try widgets.fittedSelect(context, labels), .parts = .{ .popup = &style.select_popup } });
    const picked: ?u32 = if (response.selected) |selected| selected.value else null;
    try window.widgets.nameSelect(context, key, labels[picked orelse selected_index]);
    return picked;
}

fn isAccountKnown(window: *Window, character: CharacterId) bool {
    return window.session.appContext().character_accounts.get(character) != null;
}

fn characterNames(window: *Window, arena: std.mem.Allocator, characters: []const CharacterId) !Names {
    const labels = try arena.alloc([]const u8, characters.len);
    var unnamed: std.ArrayList(CharacterId) = .empty;
    for (characters, labels) |character, *label| {
        const id = try arena.print("{d}", .{@backingInt(character)});
        label.* = try window.session.appContext().character_ids.nameOf(arena, id) orelse blk: {
            try unnamed.append(arena, character);
            break :blk id;
        };
    }
    return .{ .labels = labels, .unnamed = unnamed.items };
}

fn scanProfiles(window: *Window) void {
    const state = &window.layout_copy;
    state.is_profile_rescan_due = false;
    state.profile_scan_count += 1;
    state.is_character_rescan_due = true;
    const selected_index = if (state.profiles) |scan| scan.selected_index else 0;
    if (state.profiles) |*scan| scan.arena.deinit();
    state.profiles = null;
    const environ_map = config.environMap() orelse {
        slog.err("Failed to scan EVE settings profiles: the environment isn't loaded yet", .{});
        return;
    };
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    const profiles = settings_profiles.scanProfiles(arena.allocator(), window.session.appContext().io, environ_map) catch |err| {
        arena.deinit();
        slog.err("Failed to scan EVE settings profiles: {}", .{err});
        return;
    };
    state.profiles = .{ .arena = arena, .profiles = profiles, .selected_index = if (selected_index < profiles.len) selected_index else 0 };
}

/// Keeps what was picked for the characters the last scan had too.
fn scanCharacters(window: *Window, profile_dir: []const u8) void {
    const state = &window.layout_copy;
    state.is_character_rescan_due = false;
    state.character_scan_count += 1;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    const scanned = readCharacters(window, &arena, profile_dir) catch |err| blk: {
        arena.deinit();
        slog.err("Failed to list the characters in '{s}': {}", .{ profile_dir, err });
        window.status.show(.failure, "Failed to list the profile's characters: {err}", .{ .err = err });
        break :blk null;
    };
    if (state.characters) |*previous| previous.arena.deinit();
    state.characters = scanned;
}

fn readCharacters(window: *Window, arena_state: *std.heap.ArenaAllocator, profile_dir: []const u8) !CharacterScan {
    const arena = arena_state.allocator();
    const io = window.session.appContext().io;
    const characters = try layout_copy.listCharacters(arena, io, profile_dir);
    try sortByName(window, characters);
    const backups = try layout_copy.listBackups(arena, io, profile_dir);
    const is_target = try arena.alloc(bool, characters.len);
    @memset(is_target, true);
    var source_index: u32 = 0;
    if (window.layout_copy.characters) |previous| {
        for (characters, is_target, 0..) |character, *is_chosen, index| {
            const previous_index = std.mem.findScalar(CharacterId, previous.characters, character) orelse continue;
            is_chosen.* = previous.is_target[previous_index];
            if (previous_index == previous.source_index) source_index = @intCast(index);
        }
    }
    return .{ .arena = arena_state.*, .characters = characters, .is_target = is_target, .source_index = source_index, .backups = backups };
}

/// Those known only by ID first, as digits sort before letters.
fn sortByName(window: *Window, characters: []CharacterId) !void {
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena.deinit();
    const names = try characterNames(window, arena.allocator(), characters);
    const labels = try arena.allocator().dupe([]const u8, names.labels);
    const Sort = struct {
        characters: []CharacterId,
        labels: [][]const u8,

        pub fn lessThan(self: @This(), first: usize, second: usize) bool {
            return std.ascii.lessThanIgnoreCase(self.labels[first], self.labels[second]);
        }

        pub fn swap(self: @This(), first: usize, second: usize) void {
            std.mem.swap(CharacterId, &self.characters[first], &self.characters[second]);
            std.mem.swap([]const u8, &self.labels[first], &self.labels[second]);
        }
    };
    std.mem.sortUnstableContext(0, characters.len, Sort{ .characters = characters, .labels = labels });
}

fn copy(window: *Window, profile_dir: []const u8, scan: *const CharacterScan) void {
    const state = &window.layout_copy;
    state.is_character_rescan_due = true;
    clearSkipped(state);
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena.deinit();
    const report = runCopy(window, arena.allocator(), profile_dir, scan) catch |err| {
        window.status.show(.failure, "Failed to copy: {err}", .{ .err = err });
        return;
    };
    const counts = countResults(&report);
    if (counts.skipped > 0) {
        window.status.show(.failure, "Copied to {n} settings file(s), skipped {skipped}.", .{ .n = counts.written, .skipped = counts.skipped });
    } else if (counts.written > 0) {
        window.status.show(.success, "Copied to {n} settings file(s).", .{ .n = counts.written });
    } else {
        window.status.show(.success, "They already match.", .{});
    }
    explainSkipped(window, scan, &report);
}

/// Logs its own failures.
fn runCopy(window: *Window, arena: std.mem.Allocator, profile_dir: []const u8, scan: *const CharacterScan) !Report {
    const app_context = window.session.appContext();
    var targets: std.ArrayList(CharacterId) = .empty;
    for (scan.characters, scan.is_target) |character, is_target| {
        if (is_target) try targets.append(arena, character);
    }
    return layout_copy.copy(&.{
        .arena = arena,
        .io = app_context.io,
        .accounts = app_context.character_accounts,
        .clients = try running_clients.list(arena),
    }, &.{
        .profile_dir = profile_dir,
        .source = scan.characters[scan.source_index],
        .targets = targets.items,
        .parts = .init(.{ .windows = window.layout_copy.copies_windows, .overview = window.layout_copy.copies_overview }),
    });
}

fn restore(window: *Window, profile_dir: []const u8, scan: *const CharacterScan, stamp: Stamp) void {
    clearSkipped(&window.layout_copy);
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena.deinit();
    const report = runRestore(window, arena.allocator(), profile_dir, stamp) catch |err| {
        window.status.show(.failure, "Failed to restore: {err}", .{ .err = err });
        return;
    };
    const counts = countResults(&report);
    if (counts.skipped > 0) {
        window.status.show(.failure, "Restored {n} settings file(s), skipped {skipped}.", .{ .n = counts.written, .skipped = counts.skipped });
    } else {
        window.status.show(.success, "Backup restored.", .{});
    }
    explainSkipped(window, scan, &report);
}

/// Logs its own failures.
fn runRestore(window: *Window, arena: std.mem.Allocator, profile_dir: []const u8, stamp: Stamp) !Report {
    const app_context = window.session.appContext();
    return layout_copy.restore(&.{
        .arena = arena,
        .io = app_context.io,
        .accounts = app_context.character_accounts,
        .clients = try running_clients.list(arena),
    }, profile_dir, stamp);
}

fn deleteBackups(window: *Window, profile_dir: []const u8, stamp: Stamp) void {
    window.layout_copy.is_character_rescan_due = true;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena.deinit();
    layout_copy.deleteBackups(arena.allocator(), window.session.appContext().io, profile_dir, stamp) catch |err| {
        window.status.show(.failure, "Failed to delete the backup: {err}", .{ .err = err });
        return;
    };
    window.status.show(.success, "Backup deleted.", .{});
}

fn countResults(report: *const Report) Counts {
    var counts: Counts = .{};
    for (report.results) |result| {
        switch (result.outcome) {
            .written => counts.written += 1,
            .unchanged => {},
            .in_use, .locked, .missing, .unknown_account, .failed => counts.skipped += 1,
        }
    }
    return counts;
}

fn clearSkipped(state: *State) void {
    if (state.skipped_arena) |*arena| arena.deinit();
    state.skipped_arena = null;
    state.skipped = &.{};
}

/// Fills State.skipped, once cleared, from `report`.
fn explainSkipped(window: *Window, scan: *const CharacterScan, report: *const Report) void {
    const state = &window.layout_copy;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    const lines = skippedLines(window, arena.allocator(), scan, report) catch |err| {
        arena.deinit();
        slog.err("Failed to say which settings files were skipped: {}", .{err});
        return;
    };
    state.skipped_arena = arena;
    state.skipped = lines;
}

fn skippedLines(window: *Window, arena: std.mem.Allocator, scan: *const CharacterScan, report: *const Report) ![]const []const u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    if (try affectedNames(window, arena, scan, report, .in_use)) |names| {
        const clients = try clientNames(window, arena, report.blocking_clients);
        try lines.append(arena, try lang.format(arena, "Skipped, as they may be in use: {names}. Close {clients} and try again.", .{ .names = names, .clients = clients }));
    }
    if (try affectedNames(window, arena, scan, report, .locked)) |names| {
        try lines.append(arena, try lang.format(arena, "Skipped, as their settings are locked: {names}. Turn off Lock EVE Settings and try again.", .{ .names = names }));
    }
    if (try affectedNames(window, arena, scan, report, .unknown_account)) |names| {
        try lines.append(arena, try lang.format(arena, "Overview not copied, as their account isn't known: {names}.", .{ .names = names }));
    }
    if (try affectedNames(window, arena, scan, report, .missing)) |names| {
        try lines.append(arena, try lang.format(arena, "Skipped, as EVE hasn't saved their settings in this profile yet: {names}.", .{ .names = names }));
    }
    if (try affectedNames(window, arena, scan, report, .failed)) |names| {
        try lines.append(arena, try lang.format(arena, "Failed: {names}. The log says why.", .{ .names = names }));
    }
    return lines.items;
}

/// Who the files with `outcome` belong to, e.g. "Pilot One, Pilot Two"; null if none has it.
fn affectedNames(window: *Window, arena: std.mem.Allocator, scan: *const CharacterScan, report: *const Report, outcome: layout_copy.Outcome) !?[]const u8 {
    const names = try characterNames(window, arena, scan.characters);
    var affected: std.array_hash_map.String(void) = .empty;
    for (report.results) |result| {
        if (result.outcome != outcome) continue;
        var is_listed = false;
        for (scan.characters, names.labels) |character, label| {
            const is_owner = switch (result.owner) {
                .character => |owner| owner == character,
                .account => |owner| window.session.appContext().character_accounts.get(character) == owner,
            };
            if (!is_owner) continue;
            is_listed = true;
            try affected.put(arena, label, {});
        }
        if (is_listed) continue;
        const id = switch (result.owner) {
            .character => |owner| @backingInt(owner),
            .account => |owner| @backingInt(owner),
        };
        try affected.put(arena, try arena.print("{d}", .{id}), {});
    }
    if (affected.count() == 0) return null;
    return try std.mem.join(arena, ", ", affected.keys());
}

/// The characters logged in on `process_ids`, or EVE for a client at the login screen or still closing.
fn clientNames(window: *Window, arena: std.mem.Allocator, process_ids: []const u32) ![]const u8 {
    var names: std.array_hash_map.String(void) = .empty;
    for (process_ids) |process_id| {
        const name = for (window.session.appContext().scout.eveWindows()) |client| {
            if (client.process_id == process_id) break client.character_name;
        } else "EVE";
        try names.put(arena, name, {});
    }
    return std.mem.join(arena, ", ", names.keys());
}
