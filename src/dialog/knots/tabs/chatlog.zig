//! The General tab's Log Monitoring cards: where the chat and game logs are, and how often they're polled; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const pickers = @import("../pickers.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Button = ui.component.Button;
const Tooltip = ui.component.Tooltip;
const ChatlogRef = session.Ref(config.Chatlog);
const Window = window_mod.Window;

const SECTION_TITLE = "Log Monitoring";
pub const PLACE: widgets.Place = .{ .page = .logs_and_prices, .section = widgets.sectionKey(SECTION_TITLE) };

const DirectoryRow = struct {
    field: []const u8,
    label: []const u8,
    placeholder: []const u8,
    target: pickers.Target,
    title: []const u8,
    hint: []const u8,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const chatlog = window.session.global().child("chatlog");
    try monitoring(window, context, chatlog);
    if (window.session.global().get("advanced_mode")) try polling(window, context, chatlog);
}

fn monitoring(window: *Window, context: *ui.Frame, chatlog: ChatlogRef) !void {
    const card = try window.widgets.openCard(context, SECTION_TITLE, .{});
    window.widgets.describeRow("Shows each client's system, and finds alerts and DPS, mining and bounty rates.");
    try window.bind.toggle(context, chatlog, "enabled", "Enable Log Monitoring");
    const options = try window.widgets.openGroup(context, .src(@src()), chatlog.get("enabled"));
    try directory(window, context, chatlog, .{
        .field = "chatlog_dir",
        .label = "Chatlog Folder",
        .placeholder = "C:\\Users\\...\\Chatlogs",
        .target = .chatlog_dir,
        .title = "Select Chatlog Folder",
        .hint = "Usually Documents\\EVE\\logs\\Chatlogs. In EVE, turn on Esc > Chat Channel Settings > Log chat to file.",
    });
    try directory(window, context, chatlog, .{
        .field = "gamelog_dir",
        .label = "Gamelog Folder",
        .placeholder = "C:\\Users\\...\\Gamelogs",
        .target = .gamelog_dir,
        .title = "Select Gamelog Folder",
        .hint = "Usually Documents\\EVE\\logs\\Gamelogs. EVE writes these on its own.",
    });
    try options.close(context);
    try card.close(context);
}

/// Browse's picker sets the path once it closes; hovering shows a path too long for the box.
fn directory(window: *Window, context: *ui.Frame, chatlog: ChatlogRef, comptime row_settings: DirectoryRow) !void {
    const field = row_settings.field;
    window.widgets.describeRow(row_settings.hint);
    const row = try window.widgets.openStackedBinding(context, .str("knots.chatlog.dir:" ++ field), row_settings.label);
    // Copied, since the box can replace the path before the tooltip draws it.
    const path = try context.arena().dupe(u8, chatlog.get(field));
    const tip: ?Tooltip = if (path.len > 0) .{
        .key = .str("knots.chatlog.path:" ++ field),
        .content = path,
        .style = &style.path_trigger,
        .parts = .{ .popup = &style.path_tooltip },
    } else null;
    if (tip) |t| _ = try t.open(context);
    try window.bind.textBox(context, chatlog, field, row_settings.placeholder);
    if (tip) |t| try t.close(context);
    const browse_key: ui.Key = .str("knots.chatlog.browse:" ++ field);
    if ((try context.interact(Button{ .key = browse_key, .label = lang.text("Browse"), .style = &style.plain_button })).clicked) {
        window.host.browseFolder(row_settings.target, row_settings.title);
    }
    try context.ui().setAccessibilityName(browse_key.hash(), try window.widgets.rowAction(context, lang.text("Browse")));
    try row.close(context);
}

fn polling(window: *Window, context: *ui.Frame, chatlog: ChatlogRef) !void {
    const card = try window.widgets.openCard(context, "Polling", .{ .hint = "How often the logs are read." });
    const options = try window.widgets.openGroup(context, .src(@src()), chatlog.get("enabled"));
    window.widgets.describeRow("How often logs are checked for new lines.");
    try window.bind.number(context, chatlog, "poll_interval_ms", "Poll Interval", .{ .shows_seconds = true, .unit = "s" });
    window.widgets.describeRow("Checks with nothing new before a quiet log is checked less often.");
    try window.bind.number(context, chatlog, "idle_poll_threshold", "Polls Before Idle", .{ .unit = "polls", .singular_unit = "poll" });
    window.widgets.describeRow("How much less often a quiet log can be checked.");
    try window.bind.number(context, chatlog, "max_poll_multiplier", "Max Poll Multiplier", .{ .unit = "\u{00D7}" });
    try options.close(context);
    try card.close(context);
}
