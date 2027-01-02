//! The Alerts tab's Chat Alerts page: a list of rules for which chat messages raise an alert, beside the selected rule's settings; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const cards = @import("alerts/cards.zig");
const head = @import("alerts/head.zig");
const listening = @import("alerts/listening.zig");
const preview = @import("alerts/preview.zig");
const subject_mod = @import("alerts/subject.zig");
const chatlog = @import("chatlog.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const ProfileRef = session.Ref(config.Config);
const RuleRef = subject_mod.RuleRef;
const Subject = subject_mod.Subject;
const Window = window_mod.Window;

const TITLE = "Chat Alerts";
const ADD_LABEL = "Add Chat Alert";
const PAGE_NAME = "rules";

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: selection.Selection = .{},
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    if (!window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .str("knots.chat_alerts.logs"), "Chat alerts come from EVE's chat logs, so they need Log Monitoring.", "Go to Log Monitoring", chatlog.PLACE);
    }
    const options = try window.widgets.openPageGroup(context, .str("knots.chat_alerts.all"), profile.target.notifications.enabled);
    const rule_count = profile.target.chat_alerts.items.len;
    if (rule_count == 0) {
        try emptyState(window, context, profile);
    } else {
        window.kept.chat_alerts.selected.clamp(rule_count);
        try rules(window, context, profile);
    }
    try options.close(context);
}

/// Instead of the list and settings, until there's a rule.
fn emptyState(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const state = try window.widgets.openEmptyBench(context, TITLE, "No chat alerts yet", "Get alerted to intel near your clients, or to words you choose.");
    if (try widgets.glyphButton(context, .str("knots.chat_alerts.empty.add"), .add, ADD_LABEL, &style.add_button, false)) addRule(window, profile);
    try state.close(context);
}

fn addRule(window: *Window, profile: ProfileRef) void {
    const added = profile.append("chat_alerts", .{}) orelse return;
    window.kept.chat_alerts.selected.index = added.index;
}

fn rules(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    var bench = try window.widgets.openBench(context, TITLE);
    const shown_index = window.kept.chat_alerts.selected.index;
    const deleted_index = try roster(window, context, profile);
    if (window.kept.chat_alerts.selected.index != shown_index) bench.scrollDetailToTop(context);
    try bench.openDetail(context);
    try detail(window, context, window.kept.chat_alerts.selected.index);
    try bench.close(context);
    // Last, as the details read the rule.
    if (deleted_index) |index| {
        profile.remove("chat_alerts", index);
        window.kept.chat_alerts.selected.afterRemove(index, profile.target.chat_alerts.items.len);
    }
}

/// Returns the index of a rule whose deletion was confirmed.
fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef) !?usize {
    const list = try window.widgets.openRoster(context, .str("knots.chat_alerts.roster"));
    var deleted_index: ?usize = null;
    for (0..profile.target.chat_alerts.items.len) |index| {
        if (try ruleRow(window, context, index)) deleted_index = index;
    }
    if (try list.close(context, .{ .add_label = ADD_LABEL }) == .add) addRule(window, profile);
    return deleted_index;
}

/// Returns whether deleting the rule was confirmed.
fn ruleRow(window: *Window, context: *ui.Frame, index: usize) !bool {
    const subject: Subject = .{ .rule = index };
    var row: roster_mod.Row = try .open(&window.widgets, context, ui.Key.str("knots.chat_alerts.row").indexed(index), index == window.kept.chat_alerts.selected.index, null);
    if (row.is_picked) window.kept.chat_alerts.selected.index = index;
    row.is_off = !subject.isOn(window);
    const badge: roster_mod.Badge = .{ .text = if (row.is_off) lang.text("Disabled") else "" };
    const line = try listening.line(context.arena(), try subject_mod.ruleAsTyped(window, context, index));
    row.detail = try widgets.fittedText(context, line, &style.row_hint, try window.widgets.rosterDetailRoom(context, badge.text));
    return row.close(context, try subject.name(window, context), 0, badge);
}

fn detail(window: *Window, context: *ui.Frame, index: usize) !void {
    const subject: Subject = .{ .rule = index };
    try head.showRule(window, context, index);
    var columns = try window.widgets.openColumns(context, .str("knots.chat_alerts.columns"));
    try whatItListensFor(window, context, subject_mod.ruleAt(window, index));
    try cards.when(window, context, PAGE_NAME, subject);
    try cards.whatYouHear(window, context, PAGE_NAME, subject);
    try columns.next(context);
    try preview.show(window, context, PAGE_NAME, subject, .under);
    try cards.whatYouSee(window, context, PAGE_NAME, subject);
    try columns.close(context);
}

/// Which messages raise the alert.
fn whatItListensFor(window: *Window, context: *ui.Frame, rule: RuleRef) !void {
    const card = try window.widgets.openCard(context, "What It Listens For", .{});
    try listRow(window, context, rule, "channels", "Channels", "Separate with commas. * is any text, ? one character, # one digit.", "e.g. *.imperium, Fleet");
    switch (rule.get("kind")) {
        .intel => {
            window.widgets.describeRow("From the nearest client; 0 is its own system.");
            try window.bind.number(context, rule, "max_jumps", "Max Jumps", .{ .unit = "jumps", .singular_unit = "jump" });
        },
        .keyword => try listRow(window, context, rule, "keywords", "Keywords", "Words or phrases, separated by commas. Whole words only.", "e.g. bubble, gate camp"),
    }
    try listRow(window, context, rule, "exclude", "Exclude", "A message holding any of these never alerts.", "e.g. clr, nv");
    try card.close(context);
}

/// A text box under its label, for a comma-separated list; `label`, `hint` and `placeholder` are English.
fn listRow(window: *Window, context: *ui.Frame, rule: RuleRef, comptime field: []const u8, label: []const u8, hint: []const u8, placeholder: []const u8) !void {
    window.widgets.describeRow(hint);
    const row = try window.widgets.openStackedBinding(context, ui.Key.str("knots.chat_alerts.list:" ++ field).indexed(rule.index), label);
    try window.bind.textBox(context, rule, field, placeholder);
    try row.close(context);
}
