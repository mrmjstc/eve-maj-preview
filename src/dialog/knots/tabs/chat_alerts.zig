//! The configuration window's Chat Events tab: rules for which chat messages raise an alert; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const bind = @import("../bind.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const search = @import("../search.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const event_alerts = @import("event_alerts.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Button = ui.component.Button;
const ProfileRef = session.Ref(config.Config);
const Window = window_mod.Window;

const UNNAMED = "New Chat Alert";

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: selection.Selection = .{},
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const is_enabled = profile.ptr.notifications.enabled;
    if (!is_enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Chat Events requires alerts switched on in the Alert Options tab.", "Go to Alert Options", .notifications);
    } else if (!window.session.global().ptr.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Chat Events reads EVE's chat logs, so it needs Log Monitoring.", "Go to Log Monitoring", .log_monitoring);
    }
    const section = try window.widgets.openSection(context, "Chat Events", "Alert on messages in the chat channels you choose.", &style.fill_section);
    const options = try window.widgets.openFillGroup(context, .src(@src()), is_enabled);
    const rule_count = profile.ptr.chat_alerts.items.len;
    if (rule_count == 0) {
        try emptyState(window, context, profile);
    } else {
        window.kept.chat_alerts.selected.clamp(rule_count);
        const master_detail = Rect{ .key = .src(@src()), .style = &style.master_detail_fill };
        _ = try master_detail.open(context);
        try roster(window, context, profile);
        try detail(window, context, profile, window.kept.chat_alerts.selected.index);
        try master_detail.close(context);
    }
    try options.close(context);
    try section.close(context);
}

/// Instead of the list and details, until there's a rule.
fn emptyState(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const state = try window.widgets.openEmptyState(context, .str("knots.chat_alerts.empty"), "No chat alerts yet", "Get alerted to intel near your clients, or to words you choose.");
    if (try widgets.glyphButton(context, .str("knots.chat_alerts.empty.add"), .add, "Add Chat Alert", &style.add_button, false)) addRule(window, profile);
    try state.close(context);
}

fn addRule(window: *Window, profile: ProfileRef) void {
    const added = profile.append("chat_alerts", .{}) orelse return;
    window.kept.chat_alerts.selected.index = added.index;
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const list = try window.widgets.openRoster(context, .str("knots.chat_alerts.roster"), &style.roster, true);
    for (profile.ptr.chat_alerts.items, 0..) |entry, index| {
        const row = try roster_mod.Row.open(&window.widgets, context, ui.Key.str("knots.chat_alerts.row").indexed(index), index == window.kept.chat_alerts.selected.index, null);
        if (row.is_picked) window.kept.chat_alerts.selected.index = index;
        try context.e(Rect{ .key = ui.Key.str("knots.chat_alerts.dot").indexed(index), .style = if (entry.enabled) &style.event_dot_on else &style.event_dot_off });
        try row.close(context, try rowName(window, context, profile, index), style.EVENT_DOT_SIZE, .{});
    }
    if (try list.close(context, .{ .add_label = "Add Chat Alert" }) == .add) addRule(window, profile);
}

fn rowName(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, profile.item("chat_alerts", index), "name");
    return if (name.len > 0) name else lang.text(UNNAMED);
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const entry = profile.item("chat_alerts", index);
    const alert = entry.child("alert");
    const notification_type = entry.get("kind").notificationType();
    var is_enabled: bool = entry.get("enabled");
    const stack = try window.widgets.openScrollPane(context, .str("knots.chat_alerts.detail"), style.detail_scroll);
    const previous_rows = window.widgets.useDetailRows();
    defer window.widgets.restoreRows(previous_rows);

    const header = try window.widgets.openDetailHeader(context, .src(@src()), "Name");
    try window.bind.textBox(context, entry, "name", "e.g. Home intel");
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("\u{25B6} Test"), .disabled = !is_enabled, .style = &style.plain_button })).clicked) {
        event_alerts.testAlert(window, notification_type, alert.ptr.*);
    }
    const removed = try window.widgets.removeButton(context, ui.Key.str("knots.chat_alerts.remove").indexed(index));
    try header.close(context);

    if (try window.widgets.switchRow(context, ui.Key.str("knots.chat_alerts.enabled").indexed(index), "Enabled", &is_enabled)) entry.set("enabled", is_enabled);
    try window.widgets.hintText(context, .src(@src()), "Turns this rule on or off.");
    try window.widgets.separator(context, .str("knots.chat_alerts.separator.enabled"));

    const rest = try window.widgets.openGroup(context, .src(@src()), is_enabled);
    const matching = try window.widgets.openFieldGroup(context, .str("knots.chat_alerts.matching"), "Matching");
    const kind_before = entry.get("kind");
    try window.bind.segmented(context, entry, "kind", "Type", &.{ "Intel", "Keyword" });
    if (entry.get("kind") != kind_before) alert.set("show_text", entry.get("kind").showsTextByDefault());
    try window.widgets.hintText(context, .src(@src()), switch (entry.get("kind")) {
        .intel => "Alerts when a message names a system near one of your clients, on the nearest client.",
        .keyword => "Alerts when a message holds one of your words.",
    });

    try window.bind.styledText(context, entry, "channels", "Channels", "e.g. *.imperium, Fleet", &style.custom_text_input);
    try window.widgets.hintText(context, .src(@src()), "Separate channel names with commas. Wildcards: * any text, ? one character, # one digit. Only these channels are read.");

    switch (entry.get("kind")) {
        .intel => {
            try window.bind.number(context, entry, "max_jumps", "Max Jumps", .{ .unit = "jumps", .singular_unit = "jump" });
            try window.widgets.hintText(context, .src(@src()), "How far a named system can be from a client; 0 means only the same system.");
        },
        .keyword => {
            try window.bind.styledText(context, entry, "keywords", "Keywords", "e.g. bubble, gate camp", &style.custom_text_input);
            try window.widgets.hintText(context, .src(@src()), "Separate words or phrases with commas. Whole words only; case doesn't matter.");
        },
    }

    try window.bind.styledText(context, entry, "exclude", "Exclude", "e.g. clr, nv", &style.custom_text_input);
    try window.widgets.hintText(context, .src(@src()), "A message holding any of these never alerts for this rule.");
    try matching.close(context);
    try window.widgets.separator(context, .str("knots.chat_alerts.separator.matching"));

    const timing = try window.widgets.openFieldGroup(context, .str("knots.chat_alerts.timing"), "Timing");
    try window.bind.number(context, alert, "duration_ms", "Duration", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long the alert shows; 0 keeps it until dismissed.");
    try window.bind.number(context, entry, "cooldown_ms", "Cooldown", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "The same system or keyword stays quiet for this long.");
    try timing.close(context);
    try window.widgets.separator(context, .str("knots.chat_alerts.separator.timing"));

    // The search's index draws every tab in one frame, and Game Events' own alert settings already give it these words.
    if (!window.search.needsIndex()) try event_alerts.alertSettings(window, context, alert, notification_type, .rule_sound_file, index);
    try rest.close(context);
    try stack.close(context);

    if (removed) {
        profile.remove("chat_alerts", index);
        window.kept.chat_alerts.selected.afterRemove(index, profile.ptr.chat_alerts.items.len);
    }
}
