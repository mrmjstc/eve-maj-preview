//! The Alerts tab's Chat Alerts page: a table of rules for which chat messages raise an alert, beside the selected rule's settings; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const selection = @import("../selection.zig");
const cards = @import("alerts/cards.zig");
const head = @import("alerts/head.zig");
const subject_mod = @import("alerts/subject.zig");
const table = @import("alerts/table.zig");
const chatlog = @import("chatlog.zig");
const window_mod = @import("../window.zig");

const ProfileRef = session.Ref(config.Config);
const Rect = ui.component.Rect;
const RuleRef = subject_mod.RuleRef;
const Window = window_mod.Window;

const TITLE = "Chat Alerts";
const ADD_LABEL = "Add Chat Alert";

const TableAction = union(enum) {
    none,
    add,
    /// Once confirmed, the index of the rule.
    delete: usize,
};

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

/// Instead of the table and settings, until there's a rule.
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
    const table_width = try table.width(context);
    var bench = try window.widgets.openSizedBench(context, TITLE, table_width);
    const column = Rect{ .key = .str("knots.chat_alerts.column"), .style = try widgets.withWidth(context, &style.alert_rules_column, table_width) };
    _ = try column.open(context);
    const left = try window.widgets.openScrollPane(context, .str("knots.chat_alerts.left"), style.alert_rules_scroll);
    const action = try ruleTable(window, context, profile, table_width);
    // After the table, whose row clicks change it.
    const selected_index = window.kept.chat_alerts.selected.index;
    try whatItListensFor(window, context, subject_mod.ruleAt(window, selected_index));
    try left.close(context);
    try column.close(context);
    try bench.openDetail(context);
    try head.show(window, context, .{ .rule = selected_index });
    try cards.show(window, context, "rules", .{ .rule = selected_index });
    try bench.close(context);

    // Both change the list, so they come after everything that reads it.
    switch (action) {
        .none => {},
        .add => addRule(window, profile),
        .delete => |index| {
            profile.remove("chat_alerts", index);
            window.kept.chat_alerts.selected.afterRemove(index, profile.target.chat_alerts.items.len);
        },
    }
}

fn ruleTable(window: *Window, context: *ui.Frame, profile: ProfileRef, table_width: f32) !TableAction {
    const card = Rect{ .key = .str("knots.chat_alerts.table"), .style = &style.card };
    _ = try card.open(context);
    try table.header(context, .str("knots.chat_alerts.header"), .{ .title = "Chat Alert", .is_first = true, .has_delete_column = true });
    var action: TableAction = .none;
    for (0..profile.target.chat_alerts.items.len) |index| {
        const subject: subject_mod.Subject = .{ .rule = index };
        const row_action = try table.row(window, context, ui.Key.str("knots.chat_alerts.row").indexed(index), subject, try subject.name(window, context), table_width, index == window.kept.chat_alerts.selected.index);
        switch (row_action) {
            .none => {},
            .picked => window.kept.chat_alerts.selected.index = index,
            .deleted => action = .{ .delete = index },
        }
    }
    const foot = Rect{ .key = .str("knots.chat_alerts.foot"), .style = &style.item_add_row_divided };
    _ = try foot.open(context);
    if (try widgets.glyphButton(context, .str("knots.chat_alerts.add"), .add, ADD_LABEL, &style.add_button, false)) action = .add;
    try foot.close(context);
    try card.close(context);
    return action;
}

/// Which messages raise the alert.
fn whatItListensFor(window: *Window, context: *ui.Frame, rule: RuleRef) !void {
    const card = try window.widgets.openCard(context, "What It Listens For", .{});
    const name = try window.widgets.openStackedBinding(context, ui.Key.str("knots.chat_alerts.name").indexed(rule.index), "Name");
    try window.bind.textBox(context, rule, "name", "e.g. Home intel");
    try name.close(context);

    const kind_before = rule.get("kind");
    window.widgets.describeRow(switch (kind_before) {
        .intel => "A message naming a system near your clients.",
        .keyword => "A message that holds one of your words.",
    });
    try window.bind.segmented(context, rule, "kind", "Type", &.{ "Intel", "Keyword" });
    const kind = rule.get("kind");
    if (kind != kind_before) rule.child("alert").set("show_text", kind.showsTextByDefault());

    try listRow(window, context, rule, "channels", "Channels", "Separate with commas. * is any text, ? one character, # one digit.", "e.g. *.imperium, Fleet");
    switch (kind) {
        .intel => {
            window.widgets.describeRow("From the nearest client; 0 is the same system only.");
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
