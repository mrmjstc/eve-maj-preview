//! How a copy rule stands, a line for each thing worth knowing: when it last copied, whom it waits for, and what's in the way; main thread only.
const std = @import("std");
const config = @import("../../../config.zig");
const copy_pass = @import("../../../eve_settings/copy_pass.zig");
const layout_copier = @import("../../../eve_settings/layout_copier.zig");
const settings_characters = @import("settings_characters.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const CopyRule = config.CopyRule;
const Outcome = copy_pass.Outcome;
const RuleReport = copy_pass.RuleReport;
const Skipped = copy_pass.Skipped;
const Window = window_mod.Window;

/// The last pass's word on the rule with `id`, unless the profile was edited since.
pub fn reportOf(window: *Window, id: u32) ?*const RuleReport {
    if (window.session.isProfileDirty()) return null;
    const report = window.session.appContext().layout_copier.report orelse return null;
    return report.ruleById(id);
}

/// In `arena`, the most telling line first.
pub fn lines(window: *Window, arena: std.mem.Allocator, rule: *const CopyRule) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    const app_context = window.session.appContext();
    if (rule.source.len == 0) {
        try found.append(arena, lang.text("Pick the character to copy from."));
        return found.items;
    }
    const source_character = try layout_copier.lookUp(arena, app_context.character_ids, rule.source);
    const source = if (source_character) |character| try settings_characters.labelOf(window, arena, character) else rule.source;
    if (source_character == null) try found.append(arena, try lang.format(arena, "{name}'s character ID isn't known yet. Log it in once while EVE-Maj Preview is running, or click Look Up Names.", .{ .name = source }));
    if (!rule.copies_overview and !rule.copies_window_layout) try found.append(arena, lang.text("Nothing to copy: turn on Copy Overview or Copy Window Layout."));
    if (!rule.copies_to_everyone and rule.groups.items.len == 0 and rule.characters.items.len == 0) try found.append(arena, lang.text("Pick who gets the copy."));
    if (window.session.isProfileDirty()) {
        try found.append(arena, lang.text("Save your changes for this rule to follow them."));
    } else if (!rule.enabled) {
        try found.append(arena, lang.text("Off: nothing is copied."));
    } else if (app_context.layout_copier.isBusy()) {
        try found.append(arena, lang.text("Checking\u{2026}"));
    } else if (reportOf(window, rule.id)) |report| {
        try reportLines(window, arena, &found, report, source);
    } else if (app_context.layout_copier.has_pass_failed) {
        try found.append(arena, lang.text("The last check failed. The log says why."));
    }
    try unknownTargets(window, arena, &found, rule);
    return found.items;
}

/// Shows how a copy or restore the user asked for went.
pub fn showOutcome(window: *Window, outcome: *const Outcome) void {
    const skipped_count = outcome.skipped.count();
    switch (outcome.task) {
        .check => {},
        .copy => if (skipped_count > 0) {
            window.status.show(.failure, "Copied to {n} settings file(s), skipped {skipped}.", .{ .n = outcome.written_count, .skipped = skipped_count });
        } else if (outcome.written_count > 0) {
            window.status.show(.success, "Copied to {n} settings file(s).", .{ .n = outcome.written_count });
        } else if (outcome.settled_count > 0) {
            window.status.show(.success, "They already match.", .{});
        } else {
            window.status.show(.failure, "Nothing copied. The rule says why.", .{});
        },
        .restore => if (skipped_count > 0) {
            window.status.show(.failure, "Restored {n} settings file(s), skipped {skipped}.", .{ .n = outcome.written_count, .skipped = skipped_count });
        } else {
            window.status.show(.success, "Backup restored.", .{});
        },
    }
}

/// Why the last restore left files alone, in `arena`; empty once a later pass is done.
pub fn restoreLines(window: *Window, arena: std.mem.Allocator) ![]const []const u8 {
    const report = window.session.appContext().layout_copier.report orelse return &.{};
    if (report.outcome.task != .restore) return &.{};
    var found: std.ArrayList([]const u8) = .empty;
    try skippedLines(window, arena, &found, &report.outcome.skipped, "Skipped, as they may be in use: {names}. Close {clients} and try again.");
    return found.items;
}

/// Why `skipped`'s files were left alone, a line for each reason; `in_use_format` takes `.names` and `.clients`.
fn skippedLines(window: *Window, arena: std.mem.Allocator, found: *std.ArrayList([]const u8), skipped: *const Skipped, in_use_format: []const u8) !void {
    if (skipped.in_use.count() > 0) {
        const clients = try settings_characters.clientLabels(window, arena, skipped.clients.keys());
        try found.append(arena, try lang.format(arena, in_use_format, .{ .clients = clients, .names = try settings_characters.ownerLabels(window, arena, skipped.in_use.keys()) }));
    }
    if (skipped.locked.count() > 0) try found.append(arena, try lang.format(arena, "Skipped, as their settings are locked: {names}. Turn off Lock EVE Settings on the Performance tab.", .{ .names = try settings_characters.ownerLabels(window, arena, skipped.locked.keys()) }));
    if (skipped.failed.count() > 0) try found.append(arena, try lang.format(arena, "Failed: {names}. The log says why.", .{ .names = try settings_characters.ownerLabels(window, arena, skipped.failed.keys()) }));
}

fn reportLines(window: *Window, arena: std.mem.Allocator, found: *std.ArrayList([]const u8), report: *const RuleReport, source: []const u8) !void {
    if (!report.has_source) {
        try found.append(arena, try lang.format(arena, "EVE hasn't saved any settings for {name} on this computer yet.", .{ .name = source }));
        return;
    }
    if (report.copied_at) |stamp| {
        try found.append(arena, try lang.format(arena, "Last copied {time}.", .{ .time = try stamp.text(arena) }));
    } else {
        try found.append(arena, lang.text(if (report.settled_count > 0) "They already match." else "Nothing copied yet."));
    }
    if (report.source_clients.count() > 0) {
        try found.append(arena, try lang.format(arena, "Waiting for {clients} to close, as that's when EVE saves {name}'s settings.", .{ .clients = try settings_characters.clientLabels(window, arena, report.source_clients.keys()), .name = source }));
    }
    if (report.has_source_failed) try found.append(arena, try lang.format(arena, "Failed: {names}. The log says why.", .{ .names = source }));
    try skippedLines(window, arena, found, &report.skipped, "Waiting for {clients} to close, to copy to: {names}.");
    if (report.is_source_account_unknown) {
        try found.append(arena, try lang.format(arena, "{name}'s overview can't be copied until it has logged in once while EVE-Maj Preview is running, which shows which account it's on.", .{ .name = source }));
    } else if (report.unknown_accounts.len > 0) {
        try found.append(arena, try lang.format(arena, "These won't get the overview until each has logged in once while EVE-Maj Preview is running, which shows which account it's on: {names}.", .{ .names = try settings_characters.labelsOf(window, arena, report.unknown_accounts) }));
    }
    if (report.unknown_left_out.len > 0) {
        try found.append(arena, try lang.format(arena, "Nobody gets the overview until each of these left out has logged in once while EVE-Maj Preview is running, as they may share an account with the others: {names}.", .{ .names = try settings_characters.labelsOf(window, arena, report.unknown_left_out) }));
    }
    if (report.missing.len > 0) {
        try found.append(arena, try lang.format(arena, "Skipped, as EVE hasn't saved their settings in this profile yet: {names}.", .{ .names = try settings_characters.labelsOf(window, arena, report.missing) }));
    }
    if (report.covered_count > 0) try found.append(arena, try lang.format(arena, "{n} settings file(s) are left to a rule higher in the list.", .{ .n = report.covered_count }));
}

/// Those listed by a name no ID is known for, whose files can't be told.
fn unknownTargets(window: *Window, arena: std.mem.Allocator, found: *std.ArrayList([]const u8), rule: *const CopyRule) !void {
    var unknown: std.array_hash_map.String(void) = .empty;
    const character_ids = window.session.appContext().character_ids;
    for (try rule.listedTargets(arena, window.session.profile().target.hotkey_groups.items)) |name| {
        if (try layout_copier.lookUp(arena, character_ids, name) == null) try unknown.put(arena, name, {});
    }
    for (rule.left_out_characters.items) |name| {
        if (try layout_copier.lookUp(arena, character_ids, name) == null) try unknown.put(arena, name, {});
    }
    if (unknown.count() == 0) return;
    try found.append(arena, try lang.format(arena, "These characters' IDs aren't known yet: {names}. Log each in once while EVE-Maj Preview is running, or click Look Up Names.", .{ .names = try std.mem.join(arena, ", ", unknown.keys()) }));
}
