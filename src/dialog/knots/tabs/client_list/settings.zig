//! The settings of each of the Client List tab's parts, and the switches that show them; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const list_look = @import("../../../../panels/list_look.zig");
const palette = @import("../../../../palette.zig");
const panel_menu_look = @import("../../../../panels/panel_menu_look.zig");
const session = @import("../../session.zig");
const chatlog = @import("../chatlog.zig");
const mining = @import("../mining.zig");
const panel_settings = @import("../panel_settings.zig");
const thumbnail_parts = @import("../thumbnails/parts.zig");
const parts = @import("parts.zig");
const widgets = @import("../../widgets.zig");
const window_mod = @import("../../window.zig");

const ListRef = session.Ref(config.ListView);
const Part = parts.Part;
const Window = window_mod.Window;

/// The panel menu's own words, so the two name each order alike.
const ORDER_LABELS = blk: {
    var labels: [panel_menu_look.ORDER_COUNT][]const u8 = undefined;
    for (panel_menu_look.ORDER_OPTIONS, &labels) |order, *label| label.* = panel_menu_look.orderLabel(order);
    break :blk labels;
};
const PERIODS = [_][]const u8{ "Minute", "Hour" };

/// The list's fields for one rate.
const RateFields = struct {
    show_field: []const u8,
    prefix_field: []const u8,
    /// English.
    prefix_label: []const u8,
    color_field: []const u8,
    window_field: []const u8,
    interval_field: []const u8,
};

/// `ref_index` keys the switch apart from the same one drawn elsewhere.
pub fn showSwitch(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const list_view = listRef(window, ref_index);
    switch (part) {
        .window, .layout, .active_client, .character_names => {},
        .system_names => try window.bind.switchBox(context, list_view, "show_system_name"),
        .alerts => try window.bind.switchBox(context, list_view, "show_notifications"),
        .totals => try window.bind.switchBox(context, list_view, "show_totals"),
        inline .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate => |known| try window.bind.switchBox(context, list_view, comptime rateFields(known.rate().?).show_field),
    }
}

pub fn show(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const list_view = listRef(window, ref_index);
    switch (part) {
        .window => try panel_settings.windowRows(window, context, list_view, .list),
        .layout => try layout(window, context, list_view),
        .active_client => try activeClient(window, context, list_view),
        .character_names => {
            window.widgets.describeRow("Each character's name gets its own color.");
            try window.bind.toggle(context, list_view, "use_unique_character_name_colors", "Unique Colors");
        },
        .system_names => try systemNames(window, context, list_view),
        .alerts => try alerts(window, context, list_view),
        .totals => {
            try logsNotice(window, context, part);
            try window.widgets.cardNote(context, .str("knots.client_list.totals.note"), "Needs at least one rate switched on.", null);
        },
        inline .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate => |known| {
            try logsNotice(window, context, known);
            try rateRows(window, context, list_view, comptime known.rate().?);
        },
    }
}

fn layout(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    window.widgets.describeRow("Custom is the Characters tab's order. Found is the order clients were found.");
    if (list_view.get("order") == .configured_characters) {
        if (try window.bind.segmentedWithLink(context, list_view, "order", "Order", &ORDER_LABELS, "Edit Order \u{203A}")) window.widgets.requestPlace(context, .{ .page = .characters });
    } else {
        try window.bind.segmented(context, list_view, "order", "Order", &ORDER_LABELS);
    }
    const is_simple_mode = window.session.global().get("simple_mode");
    // Grouping needs the game logs, which Simple Mode has no switch for.
    if (!is_simple_mode) {
        window.widgets.describeRow("A heading for each system.");
        try window.bind.toggle(context, list_view, "group_by_system", "Group by System");
    }
    window.widgets.describeRow("Splits a long list.");
    try window.bind.number(context, list_view, "columns", "Columns", .{});
    window.widgets.describeRow("Long names are cut short to fit.");
    try window.bind.number(context, list_view, "column_width", "Column Width", .{ .unit = "px" });
    if (is_simple_mode) return;
    window.widgets.describeRow("The mark beside each client.");
    try window.bind.segmented(context, list_view, "indicator_style", "Indicator", &.{ "Dot", "Square", "None" });
    try panel_settings.fontRow(window, context, list_view, "Used for names; other text is a little smaller.");
}

fn activeClient(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    window.widgets.describeRow("Each character's mark gets its own color.");
    try window.bind.toggle(context, list_view, "use_unique_active_colors", "Unique Colors");
    if (window.session.global().get("simple_mode")) return;
    const color = try widgets.openGroup(context, .str("knots.client_list.active_color"), !list_view.get("use_unique_active_colors"));
    window.widgets.describeRow("Used while unique colors are off.");
    try window.bind.optionalColor(context, list_view, "active_color", "Active Color", window.session.profile().target.accent_color);
    try color.close(context);
}

fn systemNames(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    try logsNotice(window, context, .system_names);
    window.widgets.describeRow("Beside the name, in the game's colors.");
    try window.bind.toggle(context, list_view, "show_system_security", "Show Security Status");
    window.widgets.describeRow("Each system gets its own; System Colors wins.");
    try window.bind.toggle(context, list_view, "use_unique_system_colors", "Unique Colors");
    const color = try widgets.openGroup(context, .str("knots.client_list.system_color"), !list_view.get("use_unique_system_colors"));
    window.widgets.describeRow("Used while unique colors are off.");
    try window.bind.rgb(context, list_view, "system_name_color", "Text Color");
    try color.close(context);
    try window.widgets.cardNote(context, .str("knots.client_list.systems.note"), "Chosen systems can have their own color.", .{ .label = "System Colors", .place = thumbnail_parts.SYSTEM_COLORS_PLACE });
}

fn alerts(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    if (!window.session.profile().target.notifications.enabled) {
        try window.widgets.noticeWithButton(context, .str("knots.client_list.alerts.off"), "Alerts are switched off, so none show here.", "Go to Alerts", .{ .page = .event_alerts });
    } else if (!window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .str("knots.client_list.alerts.logs"), "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.", "Go to Log Monitoring", chatlog.PLACE);
    }
    window.widgets.describeRow("Used when the alert has no color of its own.");
    try window.bind.rgb(context, list_view, "notification_color", "Text Color");
    window.widgets.describeRow("Used when the alert has none of its own. The default is a shade of its border.");
    try window.bind.optionalColor(context, list_view, "notification_chip_color", "Chip Color", list_look.pillFill(panel_settings.themeOf(window), palette.ERROR, null));
    try window.widgets.cardNote(context, .str("knots.client_list.alerts.note"), "Which alerts you get is set on their own tab.", .toPage(.event_alerts));
}

fn rateRows(window: *Window, context: *ui.Frame, list_view: ListRef, comptime stat: list_look.Stat) !void {
    const fields = comptime rateFields(stat);
    try window.bind.toggle(context, list_view, fields.prefix_field, fields.prefix_label);
    switch (stat) {
        .incoming_dps, .outgoing_dps => {},
        .mining_rate => try miningRows(window, context, list_view),
        .bounty_rate => try window.bind.segmented(context, list_view, "bounty_isk_rate_unit", "ISK Per", &PERIODS),
    }
    try window.bind.rgb(context, list_view, fields.color_field, "Text Color");
    window.widgets.describeRow("The rate is averaged over this time.");
    try window.bind.number(context, list_view, fields.window_field, "Averaging Window", .{ .unit = "s" });
    window.widgets.describeRow("How often the number changes.");
    try window.bind.number(context, list_view, fields.interval_field, "Update Interval", .{ .unit = "s", .shows_seconds = true });
}

/// What the rate is counted in, over how long, and whether it says where it's heading.
fn miningRows(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    const units = &.{ "m3", "ISK" };
    window.widgets.describeRow("The volume mined, or what it's worth.");
    switch (list_view.get("mining_measure")) {
        .volume => {
            try window.bind.segmented(context, list_view, "mining_measure", "Unit", units);
            try window.bind.segmented(context, list_view, "mining_m3_rate_unit", "m3 Per", &PERIODS);
        },
        .isk => {
            if (try window.bind.segmentedWithLink(context, list_view, "mining_measure", "Unit", units, "Ore Prices \u{203A}")) window.widgets.requestPlace(context, mining.PLACE);
            try window.bind.segmented(context, list_view, "mining_isk_rate_unit", "ISK Per", &PERIODS);
        },
    }
    window.widgets.describeRow("Climbing, steady or a laser idle.");
    try window.bind.toggle(context, list_view, "show_mining_trend", "Show Trend");
}

/// Above the settings of a part the game logs feed, while they aren't read.
fn logsNotice(window: *Window, context: *ui.Frame, part: Part) !void {
    if (window.session.global().target.chatlog.enabled) return;
    const key = ui.Key.str("knots.client_list.logs").indexed(@backingInt(part));
    try window.widgets.noticeWithButton(context, key, "Requires Log Monitoring to be enabled.", "Go to Log Monitoring", chatlog.PLACE);
}

fn rateFields(stat: list_look.Stat) RateFields {
    return switch (stat) {
        .incoming_dps => .{
            .show_field = "show_incoming_dps",
            .prefix_field = "show_incoming_prefix",
            .prefix_label = "Show IN: Prefix",
            .color_field = "incoming_dps_color",
            .window_field = "dps_window_seconds",
            .interval_field = "dps_update_interval_ms",
        },
        .outgoing_dps => .{
            .show_field = "show_outgoing_dps",
            .prefix_field = "show_outgoing_prefix",
            .prefix_label = "Show OUT: Prefix",
            .color_field = "outgoing_dps_color",
            .window_field = "dps_window_seconds",
            .interval_field = "dps_update_interval_ms",
        },
        .mining_rate => .{
            .show_field = "show_mining_rate",
            .prefix_field = "show_mining_prefix",
            .prefix_label = "Show M: Prefix",
            .color_field = "mining_rate_color",
            .window_field = "mining_window_seconds",
            .interval_field = "mining_update_interval_ms",
        },
        .bounty_rate => .{
            .show_field = "show_bounty_rate",
            .prefix_field = "show_bounty_prefix",
            .prefix_label = "Show ISK: Prefix",
            .color_field = "bounty_rate_color",
            .window_field = "bounty_window_seconds",
            .interval_field = "bounty_update_interval_ms",
        },
    };
}

fn listRef(window: *Window, ref_index: usize) ListRef {
    var list_view = window.session.profile().child("list_view");
    list_view.index = ref_index;
    return list_view;
}
