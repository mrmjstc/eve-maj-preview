//! At the top of the selected alert's settings: what it's called, a button that tests it and whether it's on; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const notification = @import("../../../../notifications/notification.zig");
const style = @import("../../style.zig");
const listening = @import("listening.zig");
const subject_mod = @import("subject.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");
const log = @import("../../../../log.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Subject = subject_mod.Subject;
const Text = ui.component.Text;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

pub fn showEvent(window: *Window, context: *ui.Frame, event: notification.Kind) !void {
    const subject: Subject = .{ .event = event };
    const card = Rect{ .key = .str("knots.alerts.event_head"), .style = &style.alert_event_head };
    _ = try card.open(context);
    try context.e(Text{ .selectable = false, .key = .str("knots.alerts.event_name"), .content = try subject.name(window, context), .style = &style.alert_head_name });
    try controls(window, context, .str("knots.alerts.event_controls"), subject, &style.alert_head_controls);
    try card.close(context);
}

/// A chat rule's name and type, over a sentence of what it listens for.
/// `index`: into the profile's chat_alerts.
pub fn showRule(window: *Window, context: *ui.Frame, index: usize) !void {
    const rule = subject_mod.ruleAt(window, index);
    const key = ui.Key.str("knots.chat_alerts.head").indexed(index);
    const card = Rect{ .key = key, .style = &style.alert_rule_head };
    _ = try card.open(context);
    const fields = try window.widgets.openHeadFields(context, key.indexed(1));
    const name_box = Rect{ .key = key.indexed(2), .style = &style.bench_head_name };
    _ = try name_box.open(context);
    const name = try window.widgets.openField(context, key.indexed(3), "Alert Name", "");
    try window.bind.textBox(context, rule, "name", "e.g. Home intel");
    try name.close(context);
    try name_box.close(context);

    const kind_before = rule.get("kind");
    const kind = try window.widgets.openField(context, key.indexed(4), "Type", "");
    try window.bind.segmentedBox(context, rule, "kind", &.{ "Intel", "Keyword" });
    try kind.close(context);
    const picked_kind = rule.get("kind");
    if (picked_kind != kind_before) rule.child("alert").set("show_text", picked_kind.showsTextByDefault());

    try controls(window, context, key.indexed(5), .{ .rule = index }, if (window.widgets.areHeadFieldsStacked()) &style.alert_head_controls else &style.alert_head_controls_lowered);
    try fields.close(context);

    const sentence = try listening.sentence(context.arena(), try subject_mod.ruleAsTyped(window, context, index));
    try context.e(Text{ .selectable = false, .key = key.indexed(6), .content = sentence, .style = &style.page_description });
    try card.close(context);
}

/// The Test button and the Enabled switch.
fn controls(window: *Window, context: *ui.Frame, key: ui.Key, subject: Subject, row_style: *const ui.Style) !void {
    const row = Rect{ .key = key, .style = row_style };
    _ = try row.open(context);
    const test_label = lang.text("\u{25B6} Test");
    window.search.captureText(test_label);
    if ((try context.interact(Button{ .key = key.indexed(22), .label = test_label, .style = &style.plain_button })).clicked) testAlert(window, subject.kind(window), subject.alert(window).target.*);

    const label = lang.text("Enabled");
    window.search.captureText(label);
    try context.e(Text{ .selectable = false, .key = key.indexed(20), .content = label, .style = &style.inline_label });
    const previous_name = window.widgets.useControlName(try subject.name(window, context));
    defer _ = window.widgets.useControlName(previous_name);
    window.widgets.useRowPart(label);
    defer window.widgets.useRowPart(null);
    var is_on = subject.isOn(window);
    if (try window.widgets.toggleSwitch(context, key.indexed(21), &is_on)) subject.setOn(window, is_on);
    try row.close(context);
}

/// Shows the alert on every client with the settings the window has for it, saved or not.
fn testAlert(window: *Window, kind: notification.Kind, alert: config.Alert) void {
    const notifier = window.session.notifier() orelse {
        slog.warn("Failed to test alert: the app isn't running", .{});
        return;
    };
    notifier.showTest(kind, alert) catch |err| {
        slog.err("Failed to test alert: {}", .{err});
        window.status.show(.failure, "Failed to test alert: {err}", .{ .err = err });
    };
}
