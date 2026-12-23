//! The configuration window's EVE Settings tab: a reorderable list of copy rules beside the selected one's source, targets and state, then the backups that undo a copy; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const character_names = @import("../../../eve_settings/character_names.zig");
const layout_copier = @import("../../../eve_settings/layout_copier.zig");
const running_clients = @import("../../../eve_settings/running_clients.zig");
const session = @import("../session.zig");
const roster_mod = @import("../roster.zig");
const copy_state = @import("copy_state.zig");
const settings_backups = @import("settings_backups.zig");
const settings_characters = @import("settings_characters.zig");
const pills = @import("pills.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Rect = ui.component.Rect;
const Button = ui.component.Button;
const CharacterId = running_clients.CharacterId;
const CopyRule = config.CopyRule;
const Pill = pills.Pill;
const ProfileRef = session.Ref(config.Config);
const RuleRef = session.Ref(CopyRule);
const Scan = settings_characters.Scan;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const RULE_ROW_KEY: ui.Key = .str("knots.copy_rules.row");
const LINE_KEY: ui.Key = .str("knots.copy_rules.line");

/// One window's, reset as each opens.
pub const State = struct {
    /// Null until read, or if that failed.
    scan: ?Scan = null,
    /// Done before the next frame's lists, since a rescan frees what this frame drew.
    is_rescan_due: bool = true,
    names: character_names.Lookup = .{},
    /// LayoutCopier's report_count as last shown; null until the first look, which only takes note.
    seen_report_count: ?usize = null,
    backups: settings_backups.State = .{},

    pub fn deinit(self: *State) void {
        if (self.scan) |*scan| scan.deinit();
        self.names.deinit();
        self.backups.deinit();
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// The selected rule's id; its rule may be gone.
    selected_id: u32 = 0,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const state = &window.copy_rules;
    if (state.is_rescan_due) {
        state.is_rescan_due = false;
        if (state.scan) |*scan| scan.deinit();
        state.scan = .read(window);
        state.backups.is_rescan_due = true;
    }
    const profile = window.session.profile();
    const rules = profile.target.copy_rules.items;
    const section = try window.widgets.openSection(context, "Copy EVE Settings", "Gives your other characters the overview and in-game window layout of one, whenever its client closes.", if (rules.len == 0) &style.section else &style.card_columns_fit);
    if (rules.len == 0) {
        const empty = try window.widgets.openEmptyState(context, .str("knots.copy_rules.empty"), "Set one character up, and the others follow", "Add a rule and pick the character to copy from. Everyone else gets its overview and window layout.");
        if (try widgets.glyphButton(context, .str("knots.copy_rules.empty.add"), .add, "Add Rule", &style.add_button, false)) addRule(window, profile);
        try empty.close(context);
    } else {
        const index = selectedIndex(window, rules);
        try roster(window, context, profile, index);
        const stack = Rect{ .key = .src(@src()), .style = &style.subsection_column };
        _ = try stack.open(context);
        try detail(window, context, profile, index);
        try stack.close(context);
    }
    try section.close(context);
    if (state.scan) |*scan| {
        if (scan.folders.len > 0) try settings_backups.show(window, context, scan.folders);
    }
}

/// Between frames, whichever tab is open; whether a name lookup or a pass over the rules ended, and the window needs a frame to show it.
pub fn takeNews(window: *Window) bool {
    const has_names = takeLookup(window);
    const state = &window.copy_rules;
    const copier = window.session.appContext().layout_copier;
    const seen_count = state.seen_report_count orelse copier.report_count;
    state.seen_report_count = copier.report_count;
    if (seen_count == copier.report_count) return has_names;
    if (copier.report) |report| {
        if (report.outcome.written_count + report.outcome.switched_count > 0) state.backups.is_rescan_due = true;
        copy_state.showOutcome(window, &report.outcome);
    }
    return true;
}

fn takeLookup(window: *Window) bool {
    if (!window.copy_rules.names.isFinished()) return false;
    // Sorted by name again.
    window.copy_rules.is_rescan_due = true;
    const found_count = window.copy_rules.names.finish(window.session.appContext().character_ids) catch |err| {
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

fn addRule(window: *Window, profile: ProfileRef) void {
    if (profile.append("copy_rules", .{})) |added| window.kept.copy_rules.selected_id = added.get("id");
}

/// The selected rule, else the first, so a removed or never-picked selection still shows one; `rules` isn't empty.
fn selectedIndex(window: *Window, rules: []const CopyRule) usize {
    for (rules, 0..) |rule, index| {
        if (rule.id == window.kept.copy_rules.selected_id) return index;
    }
    window.kept.copy_rules.selected_id = rules[0].id;
    return 0;
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef, selected_index: usize) !void {
    const rules = profile.target.copy_rules.items;
    const list = try window.widgets.openCardRoster(context, .str("knots.copy_rules.roster"), true);
    var order: widgets.ReorderList = .begin(&window.widgets, context, RULE_ROW_KEY, rules.len, 0);
    for (0..rules.len) |index| {
        try window.widgets.reorderRow(context, RULE_ROW_KEY, index);
        if (try order.next(context, index)) try ruleRow(window, context, &rules[index], index, null);
    }
    if (try order.end(context)) |lifted| {
        try ruleRow(window, context, &rules[lifted], lifted, try order.liftedStyle(context, list.rowsKey(), roster_mod.rowStyle(lifted == selected_index)));
    }
    if (try list.close(context, .{ .add_label = "Add Rule" }) == .add) addRule(window, profile);
    if (window.widgets.reorderFinish(context, RULE_ROW_KEY, rules.len)) |moved| profile.move("copy_rules", moved.from, moved.before);
}

/// `lifted_style` while it's being dragged, otherwise the roster's own.
fn ruleRow(window: *Window, context: *ui.Frame, rule: *const CopyRule, index: usize, lifted_style: ?*const ui.Style) !void {
    const row: roster_mod.Row = try .open(&window.widgets, context, RULE_ROW_KEY.indexed(index), rule.id == window.kept.copy_rules.selected_id, lifted_style);
    if (row.is_picked) window.kept.copy_rules.selected_id = rule.id;
    const name = try ruleName(window, context, rule, index);
    window.search.captureText(name);
    var badge: roster_mod.Badge = .{};
    if (!rule.enabled) {
        badge = .{ .text = lang.text("Off") };
    } else if (rule.source.len == 0) {
        badge = .{ .text = lang.text("No source"), .text_style = &style.roster_badge_warning };
    } else if (copy_state.reportOf(window, rule.id)) |report| {
        if (report.source_clients.count() + report.skipped.in_use.count() > 0) badge = .{ .text = lang.text("Waiting") };
    }
    try row.close(context, name, 0, badge);
}

/// An unnamed rule goes by its source.
fn ruleName(window: *Window, context: *ui.Frame, rule: *const CopyRule, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, window.session.profile().item("copy_rules", index), "name");
    if (name.len > 0) return name;
    return if (rule.source.len > 0) sourceLabel(window, context.arena(), rule.source) else lang.text("New Rule");
}

fn sourceLabel(window: *Window, arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const character = try layout_copier.lookUp(arena, window.session.appContext().character_ids, source) orelse return source;
    return settings_characters.labelOf(window, arena, character);
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const rule = profile.item("copy_rules", index);
    const id = rule.get("id");
    const identity = try window.widgets.openSubsection(context, .str("knots.copy_rules.identity"), "", "");
    if (try window.bind.textWithRemove(context, rule, "name", "Name", "e.g., Miners")) {
        try identity.close(context);
        const rules = profile.target.copy_rules.items;
        window.kept.copy_rules.selected_id = if (index + 1 < rules.len) rules[index + 1].id else if (index > 0) rules[index - 1].id else 0;
        profile.remove("copy_rules", index);
        return;
    }
    var is_enabled: bool = rule.get("enabled");
    if (try window.widgets.switchRow(context, ui.Key.str("knots.copy_rules.enabled").indexed(id), "Enabled", &is_enabled)) rule.set("enabled", is_enabled);
    try window.widgets.hintText(context, .src(@src()), "When off, its characters go to the next rule that has them.");
    try identity.close(context);

    try stateCard(window, context, rule);
    const settings = try window.widgets.openSubsectionGroup(context, .src(@src()), is_enabled);
    try sourceCard(window, context, rule);
    try targetCard(window, context, profile, rule);
    try settings.close(context);
}

fn stateCard(window: *Window, context: *ui.Frame, rule: RuleRef) !void {
    const card = try window.widgets.openSubsection(context, .str("knots.copy_rules.state"), "Copying", "Files a running client may still save are left until it has closed.");
    try window.bind.toggle(context, rule, "automatic", "Copy Automatically");
    try window.widgets.hintText(context, .src(@src()), "Copies whenever the source's overview or window layout has changed. A character you change yourself stays that way until then.");
    const row = try window.widgets.openBinding(context, .src(@src()), "Copy Again");
    const copier = window.session.appContext().layout_copier;
    const can_copy = rule.get("enabled") and rule.target.source.len > 0 and !window.session.isProfileDirty() and !copier.isBusy();
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Copy Now"), .disabled = !can_copy, .style = if (can_copy) &style.plain_button else &style.disabled_button })).clicked) {
        copier.copyNow(rule.get("id"));
        context.requestRedraw();
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Copies what EVE last saved, even to characters you've changed since.");
    for (try copy_state.lines(window, context.arena(), rule.target), 0..) |line, index| try window.widgets.paragraph(context, LINE_KEY.indexed(index), line);
    try card.close(context);
}

fn sourceCard(window: *Window, context: *ui.Frame, rule: RuleRef) !void {
    const card = try window.widgets.openSubsection(context, .str("knots.copy_rules.source"), "Copy From", "The character you set up by hand, and what the others get from it.");
    const row = try window.widgets.openBinding(context, .src(@src()), "Character");
    try sourceSelect(window, context, rule);
    if (try widgets.glyphButton(context, .src(@src()), .refresh, "", &style.icon_button, false)) {
        window.copy_rules.is_rescan_due = true;
        context.requestRedraw();
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "EVE saves a character's settings when its client closes, so changes are copied from then on.");
    try lookupRow(window, context);
    try window.bind.toggle(context, rule, "copies_overview", "Copy Overview");
    try window.widgets.hintText(context, .src(@src()), "Tabs, presets, columns and colors. EVE keeps one overview per account, so it changes for every character on it.");
    try window.bind.toggle(context, rule, "copies_window_layout", "Copy Window Layout");
    try window.widgets.hintText(context, .src(@src()), "Where the windows inside EVE are and how they're stacked, with the Neocom's width and the ship HUD's position.");
    const setups = try window.widgets.openGroup(context, .src(@src()), rule.get("copies_window_layout") and rule.get("automatic"));
    try window.bind.toggle(context, rule, "keeps_layout_per_setup", "Keep a Layout per Monitor Setup");
    try window.widgets.hintText(context, .src(@src()), "Arrange the windows once on each set of monitors. When you connect it again, this character gets that layout back once its client is closed, and the others get it from there. Needs Remember Places per Monitor Setup on the Placement tab.");
    try setups.close(context);
    try window.bind.toggle(context, rule, "copies_to_all_profiles", "Copy to All EVE Settings Profiles");
    try window.widgets.hintText(context, .src(@src()), "When off, only the profile the source last played with gets the copy.");
    try card.close(context);
}

fn sourceSelect(window: *Window, context: *ui.Frame, rule: RuleRef) !void {
    const arena = context.arena();
    const characters = scannedCharacters(window);
    const source = rule.target.source;
    const source_character = try layout_copier.lookUp(arena, window.session.appContext().character_ids, source);
    const labels = try arena.alloc([]const u8, characters.len + 1);
    // What it's set to now, when that isn't one of the characters below it.
    labels[0] = if (source.len > 0) try sourceLabel(window, arena, source) else lang.text("Pick a character\u{2026}");
    var selected_index: usize = 0;
    for (characters, labels[1..], 1..) |character, *label, index| {
        label.* = try settings_characters.labelOf(window, arena, character);
        if (character == source_character) selected_index = index;
    }
    const first_index: usize = if (selected_index == 0) 0 else 1;
    const picked = try window.bind.indexSelect(context, ui.Key.str("knots.copy_rules.source").indexed(rule.get("id")), labels[first_index..], selected_index - first_index) orelse return;
    rule.set("source", labels[picked + first_index]);
}

/// Only pressing it goes online.
fn lookupRow(window: *Window, context: *ui.Frame) !void {
    const scan = if (window.copy_rules.scan) |*scan| scan else return;
    const unnamed = try scan.unnamed(window, context.arena());
    if (unnamed.len == 0) return;
    const is_busy = window.copy_rules.names.isBusy();
    const row = try window.widgets.openBinding(context, .src(@src()), "Character Names");
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Look Up Names"), .disabled = is_busy, .style = if (is_busy) &style.disabled_button else &style.plain_button })).clicked) {
        window.copy_rules.names.start(window.allocator, unnamed) catch |err| {
            slog.err("Failed to look up character names: {}", .{err});
            window.status.show(.failure, "Failed to look up names: {err}", .{ .err = err });
        };
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Asks EVE's public server for the names of the characters shown by their ID.");
}

fn targetCard(window: *Window, context: *ui.Frame, profile: ProfileRef, rule: RuleRef) !void {
    const card = try window.widgets.openSubsection(context, .str("knots.copy_rules.targets"), "Copy To", "Who gets the copy. If two rules have the same character, the higher one in the list wins.");
    try window.bind.toggle(context, rule, "copies_to_everyone", "Everyone");
    try window.widgets.hintText(context, .src(@src()), "Every character that has played on this computer, and any that joins later.");
    if (!rule.get("copies_to_everyone")) {
        if (profile.target.hotkey_groups.items.len > 0) {
            try window.widgets.subheading(context, .src(@src()), "Hotkey Groups");
            try pills.hotkeyGroups(window, context, .str("knots.copy_rules.groups"), profile, rule);
        }
        try window.widgets.subheading(context, .src(@src()), "Characters");
        try characterPills(window, context, .str("knots.copy_rules.characters"), rule, "characters");
    }
    try window.widgets.subheading(context, .src(@src()), "Leave Out");
    try characterPills(window, context, .str("knots.copy_rules.left_out"), rule, "left_out_characters");
    try card.close(context);
}

/// A pill per character, filled while the rule's `field` lists it; one listed that has no settings here stays until clicked off.
fn characterPills(window: *Window, context: *ui.Frame, key: ui.Key, rule: RuleRef, comptime field: []const u8) !void {
    const arena = context.arena();
    const character_ids = window.session.appContext().character_ids;
    const listed = @field(rule.target, field).items;
    const source = try layout_copier.lookUp(arena, character_ids, rule.target.source);
    const characters = scannedCharacters(window);
    var shown: std.ArrayList(Pill) = .empty;
    // Where each pill's character is in `listed`.
    var listed_at: std.ArrayList(?usize) = .empty;
    const is_shown = try arena.alloc(bool, listed.len);
    @memset(is_shown, false);
    for (characters) |character| {
        if (character == source) continue;
        const at = for (listed, 0..) |name, index| {
            if (try layout_copier.lookUp(arena, character_ids, name) == character) break index;
        } else null;
        if (at) |index| is_shown[index] = true;
        try shown.append(arena, .{ .label = try settings_characters.labelOf(window, arena, character), .is_held = at != null });
        try listed_at.append(arena, at);
    }
    for (listed, is_shown, 0..) |name, is_already_shown, index| {
        if (is_already_shown) continue;
        try shown.append(arena, .{ .label = try sourceLabel(window, arena, name), .is_held = true });
        try listed_at.append(arena, index);
    }
    if (shown.items.len == 0) return window.widgets.paragraph(context, key, "No other character has played on this computer yet.");
    const clicked = try pills.show(window, context, key, shown.items) orelse return;
    if (listed_at.items[clicked]) |index| rule.remove(field, index) else rule.appendString(field, shown.items[clicked].label);
}

fn scannedCharacters(window: *Window) []const CharacterId {
    return if (window.copy_rules.scan) |*scan| scan.characters else &.{};
}
