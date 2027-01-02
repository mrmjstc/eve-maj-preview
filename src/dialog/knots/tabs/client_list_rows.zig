//! The configuration window's Client List tab, its Rows page: what each row says, over a table of its rates; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const list_look = @import("../../../panels/list_look.zig");
const palette = @import("../../../palette.zig");
const session = @import("../session.zig");
const widgets = @import("../widgets.zig");
const chatlog = @import("chatlog.zig");
const panel_settings = @import("panel_settings.zig");
const preview_card = @import("preview_card.zig");
const rates = @import("client_list/rates.zig");
const scene = @import("client_list/scene.zig");
const system_colors = @import("thumbnails/system_colors.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const ListRef = session.Ref(config.ListView);
const Window = window_mod.Window;

/// Leaves the rates in sight under it.
const PREVIEW_HEIGHT: f32 = 242;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const list_view = window.session.profile().child("list_view");
    if (!window.session.global().target.chatlog.enabled) try window.widgets.noticeWithButton(context, .str("knots.client_list.logs"), "Systems, rates and most alerts need Log Monitoring.", "Go to Log Monitoring", chatlog.PLACE);
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "client_list_rows", .height = PREVIEW_HEIGHT });
    try scene.show(window, context, &preview.scene, .str("knots.client_list_rows.scene"));
    try preview.close(context, window.session.showsClientList());
    try characterNames(window, context, list_view);
    try columns.next(context);
    try systemNames(window, context, list_view);
    try alerts(window, context, list_view);
    try columns.close(context);
    try rates.show(window, context, list_view);
}

pub fn characterNames(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    const card = try window.widgets.openNamedCard(context, "Character Names:list", "Character Names", .{});
    window.widgets.describeRow("Each character's name gets its own color.");
    try window.bind.toggle(context, list_view, "use_unique_character_name_colors", "Unique Colors");
    try card.close(context);
}

fn systemNames(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    const card = try window.widgets.openNamedCard(context, "System Names:list", "System Names", .{});
    window.widgets.describeRow("Where each client is.");
    try window.bind.toggle(context, list_view, "show_system_name", "Show System Names");
    window.widgets.describeRow("Beside the name, in the game's colors.");
    try window.bind.toggle(context, list_view, "show_system_security", "Show Security Status");
    window.widgets.describeRowWithLink("Each system gets its own. Chosen ones win.", .{ .label = system_colors.TITLE, .place = system_colors.PLACE });
    try window.bind.toggle(context, list_view, "use_unique_system_colors", "Unique Colors");
    const color = try widgets.openGroup(context, .str("knots.client_list.system_color"), !list_view.get("use_unique_system_colors"));
    window.widgets.describeRow("Used while unique colors are off.");
    try window.bind.rgb(context, list_view, "system_name_color", "Text Color");
    try color.close(context);
    try card.close(context);
}

fn alerts(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    const card = try window.widgets.openNamedCard(context, "Alerts:list", "Alerts", .{});
    const are_alerts_on = window.session.profile().target.notifications.enabled;
    window.widgets.describeRowWithLink(if (are_alerts_on) "The newest one, in place of the system." else "Alerts are switched off.", .toPage(.event_alerts));
    try window.bind.toggle(context, list_view, "show_notifications", "Show Alerts");
    const shown = try widgets.openGroup(context, .str("knots.client_list.alert_colors"), list_view.get("show_notifications"));
    window.widgets.describeRow("For alerts without colors of their own.");
    const row = try window.widgets.openBinding(context, .str("knots.client_list.alert_colors.row"), "Text and Chip Color");
    window.widgets.useRowPart(lang.text("Text Color"));
    try window.bind.rgbBox(context, list_view, "notification_color");
    window.widgets.useRowPart(lang.text("Chip Color"));
    try window.bind.optionalColorBox(context, list_view, "notification_chip_color", list_look.pillFill(panel_settings.themeOf(window), palette.ERROR, null));
    try row.close(context);
    try shown.close(context);
    try card.close(context);
}
