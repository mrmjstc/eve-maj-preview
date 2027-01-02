//! The configuration window's Client List tab, its Panel page: the panel's preview, how its rows are set out, and its window; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const panel_menu_look = @import("../../../panels/panel_menu_look.zig");
const session = @import("../session.zig");
const widgets = @import("../widgets.zig");
const client_list_rows = @import("client_list_rows.zig");
const panel_settings = @import("panel_settings.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("client_list/scene.zig");
const window_mod = @import("../window.zig");

const ListRef = session.Ref(config.ListView);
const Window = window_mod.Window;

/// The panel menu's own words, so the two name each order alike.
const ORDER_LABELS = blk: {
    var labels: [panel_menu_look.ORDER_COUNT][]const u8 = undefined;
    for (panel_menu_look.ORDER_OPTIONS, &labels) |order, *label| label.* = panel_menu_look.orderLabel(order);
    break :blk labels;
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const list_view = window.session.profile().child("list_view");
    const is_simple_mode = window.session.global().get("simple_mode");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "client_list", .has_theme = true });
    try scene.show(window, context, &preview.scene, .str("knots.client_list.scene"));
    try preview.close(context, window.session.showsClientList());
    try layout(window, context, list_view, is_simple_mode);
    try columns.next(context);
    if (!is_simple_mode) {
        const panel_window = try window.widgets.openNamedCard(context, "Window:list", "Window", .{});
        try panel_settings.windowRows(window, context, list_view, .list);
        try panel_window.close(context);
    }
    try activeClient(window, context, list_view, is_simple_mode);
    // Simple Mode has no Rows page.
    if (is_simple_mode) try client_list_rows.characterNames(window, context, list_view);
    try columns.close(context);
}

fn layout(window: *Window, context: *ui.Frame, list_view: ListRef, is_simple_mode: bool) !void {
    const card = try window.widgets.openNamedCard(context, "Layout:list", "Layout", .{});
    window.widgets.describeRowWithLink("Custom is set on Characters.", .{ .label = "Edit", .place = .{ .page = .characters } });
    try window.bind.wrappingSegmented(context, list_view, "order", "Order", &ORDER_LABELS);
    // Grouping needs the game logs, which Simple Mode has no switch for.
    if (!is_simple_mode) {
        window.widgets.describeRow("A heading for each system.");
        try window.bind.toggle(context, list_view, "group_by_system", "Group by System");
    }
    window.widgets.describeRow("Splits a long list.");
    try window.bind.number(context, list_view, "columns", "Columns", .{});
    window.widgets.describeRow("Long names are cut short to fit.");
    try window.bind.number(context, list_view, "column_width", "Column Width", .{ .unit = "px" });
    if (!is_simple_mode) {
        window.widgets.describeRow("The mark beside each client.");
        try window.bind.segmented(context, list_view, "indicator_style", "Indicator", &.{ "Dot", "Square", "None" });
        try panel_settings.fontRow(window, context, list_view, "Used for names; other text is a little smaller.");
    }
    try card.close(context);
}

fn activeClient(window: *Window, context: *ui.Frame, list_view: ListRef, is_simple_mode: bool) !void {
    const card = try window.widgets.openNamedCard(context, "Active Client:list", "Active Client", .{});
    window.widgets.describeRow("Each character's mark gets its own color.");
    try window.bind.toggle(context, list_view, "use_unique_active_colors", "Unique Colors");
    if (!is_simple_mode) {
        const color = try widgets.openGroup(context, .str("knots.client_list.active_color"), !list_view.get("use_unique_active_colors"));
        window.widgets.describeRow("Used while unique colors are off.");
        try window.bind.optionalColor(context, list_view, "active_color", "Active Color", window.session.profile().target.accent_color);
        try color.close(context);
    }
    try card.close(context);
}
