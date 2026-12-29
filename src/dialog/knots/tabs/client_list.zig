//! The Appearance tab's Client List sections: the panel's preview, pinned above the tab, whose parts are clicked to edit them, then where the panel shows; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const types = @import("../../../config/types.zig");
const color_mod = @import("../../../util/color.zig");
const list_look = @import("../../../panels/list_look.zig");
const stat_text = @import("../../../activity/stat_text.zig");
const trend_mark = @import("../../../activity/trend_mark.zig");
const palette = @import("../../../palette.zig");
const security = @import("../../../map/security.zig");
const panel_menu_look = @import("../../../panels/panel_menu_look.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const color_convert = @import("../color_convert.zig");
const mining = @import("mining.zig");
const panel_preview = @import("panel_preview.zig");
const panel_settings = @import("panel_settings.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const ListRef = session.Ref(config.ListView);
const PART_PADDING = panel_preview.PART_PADDING;
const Window = window_mod.Window;

const ROW_KEY: ui.Key = .str("knots.client_list.row");
const LINE_KEY: ui.Key = .str("knots.client_list.line");
const BENCH_KEY: ui.Key = .str("knots.client_list.bench");
const PINNED_KEY: ui.Key = .str("knots.client_list.pinned");
const TOTALS_KEY: ui.Key = .str("knots.client_list.totals");
const HEADING_KEY: ui.Key = .str("knots.client_list.heading");
const EMPTY_CELL_KEY: ui.Key = .str("knots.client_list.empty");
const SECTION_TITLE = "Client List";
pub const PLACE: widgets.Place = .{ .tab = .appearance, .section = widgets.sectionKey(SECTION_TITLE) };
/// The panel menu's own words, so the two name each order alike.
const ORDER_LABELS = blk: {
    var labels: [panel_menu_look.ORDER_COUNT][]const u8 = undefined;
    for (panel_menu_look.ORDER_OPTIONS, &labels) |order, *label| label.* = panel_menu_look.orderLabel(order);
    break :blk labels;
};
const PART_COUNT = std.enums.values(Part).len;
/// One line of sample rows, one per column.
const SAMPLE_LINE: ui.Style = .{ .width = .grow(), .direction = .row };

/// Each rate's sample: mining's per minute, converted to its period when drawn; bounty's per whichever period is set.
const SAMPLE_VALUES: std.EnumArray(stat_text.Kind, f32) = .init(.{ .incoming_dps = 412, .outgoing_dps = 980, .mining_volume = 21.4, .mining_isk = 107_000, .bounty_isk = 38_200_000 });
/// Drawn in Fleet Invite's own colour, or the list's notification colour when it has none.
const SAMPLE_NOTIFICATION = "Fleet Invite";
/// As few as show every part; two share each system, so grouping by system adds only two headings.
const SAMPLES = [_]Sample{
    .{ .name = "Pilot Alpha", .state = .active, .system = "Jita", .security_tenths = 9 },
    .{ .name = "Pilot Bravo", .state = .inactive, .system = "Jita", .security_tenths = 9, .is_name_part = true, .is_system_part = true, .stats = &.{ .incoming_dps, .outgoing_dps } },
    .{ .name = "Pilot Delta", .state = .inactive, .right = .notification, .system = "Tama", .security_tenths = 3, .stats = &.{ .mining_rate, .bounty_rate } },
    .{ .name = "Pilot Charlie", .state = .excluded, .system = "Tama", .security_tenths = 3 },
};
const NAME_PART_INDEX = for (SAMPLES, 0..) |sample, index| {
    if (sample.is_name_part) break index;
} else unreachable;
const SYSTEM_PART_INDEX = for (SAMPLES, 0..) |sample, index| {
    if (sample.is_system_part) break index;
} else unreachable;
const INITIAL_PICKER: panel_preview.Picker(Part) = .{ .part_key = .str("knots.client_list.part"), .selected = .panel, .settings_section = PLACE.section.? };

/// What a click on the preview selects: the panel itself, then one per text, as on the thumbnail preview.
const Part = enum {
    panel,
    active,
    names,
    systems,
    notifications,
    incoming_dps,
    outgoing_dps,
    mining_rate,
    bounty_rate,
    totals,

    fn label(self: Part) []const u8 {
        return switch (self) {
            .panel => "Panel",
            .active => "Active Client",
            .names => "Character Names",
            .systems => "System Names",
            .notifications => "Alerts",
            .incoming_dps => "Incoming DPS",
            .outgoing_dps => "Outgoing DPS",
            .mining_rate => "Mining Rate",
            .bounty_rate => "Bounty Rate",
            .totals => "Totals",
        };
    }

    fn ofStat(stat: list_look.Stat) Part {
        return switch (stat) {
            .incoming_dps => .incoming_dps,
            .outgoing_dps => .outgoing_dps,
            .mining_rate => .mining_rate,
            .bounty_rate => .bounty_rate,
        };
    }
};

const Sample = struct {
    name: []const u8,
    state: enum { active, inactive, excluded },
    /// What its right-hand slot shows; the system's name is `system`.
    right: enum { system, notification } = .system,
    system: []const u8 = "",
    security_tenths: i8 = 0,
    /// Rates on a line under its name, at most two so each fits a column.
    stats: []const list_look.Stat = &.{},
    /// Only one row's name opens Character Names, since a part has one key.
    is_name_part: bool = false,
    /// Only one row's system opens System Names, for the same reason.
    is_system_part: bool = false,
};

/// One rate as the panel draws it; faded while the list doesn't show it.
const StatLabel = struct {
    /// Borrows from the frame's arena.
    text: []const u8,
    color: u32,
    is_shown: bool,
    /// Drawn after the rate on a row, not on the totals line.
    has_trend: bool,
};

/// The preview's colours and text sizes, read from the edited settings.
const Look = struct {
    active_color: u32,
    /// One per sample, in SAMPLES order, so unique colours differ row to row.
    name_colors: [SAMPLES.len]u32,
    /// One per sample, in SAMPLES order.
    system_colors: [SAMPLES.len]u32,
    notification_color: u32,
    /// The sample notification's pill, from Fleet Invite's settings as notification_color is.
    chip_color: ?u32,
    name_size: f32,
    small_size: f32,
    shows_systems: bool,
    shows_security: bool,
    shows_notifications: bool,
    shows_totals: bool,
    /// Rows sit under their system's heading, without the system on the row.
    is_grouped: bool,
    indicator: types.ListIndicatorStyle,
    stat_labels: std.EnumArray(list_look.Stat, StatLabel),
    sizes: list_look.Metrics,
    column_count: usize,
    /// Shrinks the preview to fit its section; 1 at real size.
    scale: f32,

    /// `pixels` real pixels at the preview's scale.
    fn scaled(self: *const Look, pixels: i32) f32 {
        return panel_preview.scaled(self.scale, pixels);
    }
};

/// The list's own prefix and colour fields for one rate, then its tracker's settings shared with the thumbnails.
const StatRows = struct {
    /// Keys its rows apart from the other rates'.
    show_field: []const u8,
    prefix_field: []const u8,
    prefix_label: []const u8,
    prefix_hint: []const u8,
    color_field: []const u8,
    /// The rate's tracker section, whose settings the Text Overlays preview edits too.
    tracker: []const u8,
    /// Null for DPS, always per second.
    unit: ?struct { field: []const u8, label: []const u8, hint: []const u8 } = null,
    /// Mining's only.
    trend_field: ?[]const u8 = null,
    /// Mining's only: whether it's in m3 or ISK.
    measure_field: ?[]const u8 = null,
};

/// Reset each time the window opens.
pub const State = struct {
    picker: panel_preview.Picker(Part) = INITIAL_PICKER,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const list_view = window.session.profile().child("list_view");
    const profile = window.session.profile().target;
    const section = try window.widgets.openSection(context, SECTION_TITLE, "A compact panel of client names. Click a part to edit it.", &style.bench_section);
    var bench: panel_preview.Bench = try .open(context, BENCH_KEY);
    const look = try lookOf(context.arena(), profile, &bench);
    const part_rows = partRows(&look);
    try bench.openDesk(context, &style.bench_desk_flush, try panel_preview.Picker(Part).listWidth(context, &part_rows));
    try window.client_list.picker.partList(window, context, &part_rows, partSwitch);
    try bench.openInspector(context);
    var inspector_ref = list_view;
    inspector_ref.index = panel_preview.INSPECTOR_INDEX;
    try settings(window, context, inspector_ref, window.client_list.picker.selected);
    try bench.close(context);
    try section.close(context);

    // Beside thumbnails, the list hides with them.
    try panel_settings.visibility(window, context, list_view, .list, .{ .has_auto_hide = !window.session.showsThumbnails(), .link_title = "Client List Visibility" });
}

/// Simple Mode's few list settings, in place of show's parts and inspector.
pub fn showSimple(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, SECTION_TITLE, "", &style.section);
    const list_view = window.session.profile().child("list_view");
    // Grouping needs the game logs, which Simple Mode has no switch for.
    try arrangement(window, context, list_view, false);
    try window.bind.toggle(context, list_view, "use_unique_character_name_colors", "Unique Name Colors");
    try window.widgets.hintText(context, .src(@src()), "Each character's name gets its own color.");
    // Beside thumbnails, the mark takes the thumbnails' active border color instead.
    if (!window.session.showsThumbnails()) {
        try window.bind.toggle(context, list_view, "use_unique_active_colors", "Unique Active Colors");
        try window.widgets.hintText(context, .src(@src()), "Each character's mark gets its own color.");
    }
    try section.close(context);
}

/// The panel's preview, which form pins above the Appearance tab's scrolling sections.
pub fn showPinned(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile().target;
    const card = Rect{ .key = PINNED_KEY.indexed(1), .style = &style.bench_section };
    _ = try card.open(context);
    var bench: panel_preview.Bench = try .open(context, PINNED_KEY);
    const look = try lookOf(context.arena(), profile, &bench);
    try bench.openStage(context, look.scale, &window.client_list.picker.shows_off);
    try preview(window, context, profile, &look);
    try bench.endStage(context);
    try bench.close(context);
    try card.close(context);
}

/// Every part's row in the parts list, its dot in the part's colour.
fn partRows(look: *const Look) [PART_COUNT]panel_preview.Picker(Part).Row {
    var part_rows: [PART_COUNT]panel_preview.Picker(Part).Row = undefined;
    for (std.enums.values(Part), &part_rows) |part, *part_row| {
        const is_shown, const color = switch (part) {
            .panel => .{ true, palette.TEXT_SECONDARY },
            .active => .{ true, look.active_color },
            .names => .{ true, look.name_colors[NAME_PART_INDEX] },
            .systems => .{ look.shows_systems, look.system_colors[SYSTEM_PART_INDEX] },
            .notifications => .{ look.shows_notifications, list_look.BADGE_ALERT },
            .incoming_dps => statChip(look, .incoming_dps),
            .outgoing_dps => statChip(look, .outgoing_dps),
            .mining_rate => statChip(look, .mining_rate),
            .bounty_rate => statChip(look, .bounty_rate),
            .totals => .{ look.shows_totals, list_look.MUTED },
        };
        part_row.* = .{
            .part = part,
            .label = part.label(),
            .is_shown = is_shown,
            .color = color,
            .starts_group = part == .active or part == .incoming_dps,
        };
    }
    return part_rows;
}

/// The part's on switch in the parts list, where it has one.
fn partSwitch(window: *Window, context: *ui.Frame, part: Part) !void {
    var list_view = window.session.profile().child("list_view");
    // At the inspector's index, as the search draws every tab too.
    list_view.index = panel_preview.INSPECTOR_INDEX;
    switch (part) {
        .panel, .active, .names => {},
        .systems => try window.bind.toggle(context, list_view, "show_system_name", ""),
        .notifications => try window.bind.toggle(context, list_view, "show_notifications", ""),
        .incoming_dps => try window.bind.toggle(context, list_view, "show_incoming_dps", ""),
        .outgoing_dps => try window.bind.toggle(context, list_view, "show_outgoing_dps", ""),
        .mining_rate => try window.bind.toggle(context, list_view, "show_mining_rate", ""),
        .bounty_rate => try window.bind.toggle(context, list_view, "show_bounty_rate", ""),
        .totals => try window.bind.toggle(context, list_view, "show_totals", ""),
    }
}

/// Whether the rate shows, and its colour.
fn statChip(look: *const Look, stat: list_look.Stat) struct { bool, u32 } {
    const label = look.stat_labels.get(stat);
    return .{ label.is_shown, label.color };
}

/// The Panel part's settings: how the list orders and arranges its clients, and its font.
fn layout(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    try arrangement(window, context, list_view, true);
    try window.bind.segmented(context, list_view, "indicator_style", "Indicator", &.{ "Dot", "Square", "None" });
    try window.widgets.hintText(context, .src(@src()), "The mark beside each client that shows its state.");
    const font = try window.widgets.openWrappingBinding(context, .src(@src()), "Font");
    try window.bind.fontBoxes(context, list_view, "font_name", "font_size", "font_weight");
    try font.close(context);
    try window.widgets.hintText(context, .src(@src()), "Used for names; other text is drawn a little smaller.");
}

/// The list's order, grouping and columns.
fn arrangement(window: *Window, context: *ui.Frame, list_view: ListRef, shows_grouping: bool) !void {
    if (list_view.get("order") == .configured_characters) {
        if (try window.bind.segmentedWithLink(context, list_view, "order", "Order", &ORDER_LABELS, "Edit Order \u{203A}")) window.widgets.requestPlace(context, .{ .tab = .characters });
    } else {
        try window.bind.segmented(context, list_view, "order", "Order", &ORDER_LABELS);
    }
    try window.widgets.hintText(context, .src(@src()), "Custom is the Characters tab's order, also used by the Logged-In Clients hotkeys and by thumbnail spaces ordered by Characters. Found is the order clients were found.");
    if (shows_grouping) {
        try window.bind.toggle(context, list_view, "group_by_system", "Group by System");
        try window.widgets.hintText(context, .src(@src()), "Lists clients under a heading for each system.");
    }
    try window.bind.number(context, list_view, "columns", "Columns", .{ .unit = "columns", .singular_unit = "column" });
    try window.widgets.hintText(context, .src(@src()), "Splits the list into this many columns.");
    try window.bind.number(context, list_view, "column_width", "Column Width", .{ .unit = "px" });
    try window.widgets.hintText(context, .src(@src()), "Long names are cut short to fit.");
}

/// The panel in list_look's look, with sample clients in its order and grouping, at `look.scale`.
fn preview(window: *Window, context: *ui.Frame, profile: *const config.Config, look: *const Look) !void {
    const arena = context.arena();
    const list_settings = &profile.list_view;
    const column_count = look.column_count;
    // The totals footer pads the bottom itself.
    const panel_style = try panel_preview.frameStyle(arena, look.scale, list_settings.opacity, window.client_list.picker.isFrameOutlined(.panel), .{
        .width = .fixed(look.scaled(look.sizes.column_width * @as(i32, @intCast(column_count)))),
        .padding = .init(0, 0, if (look.shows_totals) 0 else look.scaled(list_look.BOTTOM_PADDING), 0),
    });
    const panel = Rect{ .key = .src(@src()), .style = panel_style };
    _ = try panel.open(context);
    const count_text = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), SAMPLES.len);
    try window.client_list.picker.header(window, context, .panel, .src(@src()), list_look.HEADER_TEXT, count_text, look.scale);

    var names: [SAMPLES.len]list_look.RowNames = undefined;
    var rows: [SAMPLES.len]usize = undefined;
    for (SAMPLES, &names, &rows, 0..) |sample, *row_names, *row, index| {
        row_names.* = .{ .display_name = sample.name, .character_name = sample.name, .system_name = sample.system };
        row.* = index;
    }
    try list_look.orderRows(arena, &rows, &names, .{ .order = list_settings.order, .configured = profile.characters.items, .groups_by_system = look.is_grouped });
    // Room for the rates even while they're off, so the preview keeps its size as a rate or its ghost comes and goes.
    const row_height = look.sizes.stats_row_height;
    var lines: std.ArrayList(list_look.Line) = .empty;
    _ = try list_look.layOutLines(arena, &lines, &rows, &names, .{ .columns = column_count, .groups_by_system = look.is_grouped, .top = 0, .row_height = row_height });

    // A short last line keeps its cells' width.
    const height = look.scaled(row_height);
    const empty_cell = try arena.create(ui.Style);
    empty_cell.* = .{ .width = .grow(), .height = .fixed(height) };
    for (lines.items, 0..) |line, line_index| {
        const line_rows = rows[line.first_row_index..][0..line.row_count];
        if (line.is_heading) {
            try groupHeading(window, context, HEADING_KEY.indexed(line_index), line_rows, look);
            continue;
        }
        const line_rect = Rect{ .key = LINE_KEY.indexed(line_index), .style = &SAMPLE_LINE };
        _ = try line_rect.open(context);
        for (line_rows) |index| try sampleRow(window, context, SAMPLES[index], index, height, look);
        for (line.row_count..column_count) |column| try context.e(Rect{ .key = EMPTY_CELL_KEY.indexed(line_index * column_count + column), .style = empty_cell });
        try line_rect.close(context);
    }
    if (look.shows_totals) try totalsFooter(window, context, look);
    try panel.close(context);
}

/// The system's name and security, a rule, and how many samples are there, as the panel heads a group; `rows` index SAMPLES.
fn groupHeading(window: *Window, context: *ui.Frame, key: ui.Key, rows: []const usize, look: *const Look) !void {
    const arena = context.arena();
    const first = SAMPLES[rows[0]];
    const heading_style = try arena.create(ui.Style);
    heading_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(list_look.GROUP_HEADING_HEIGHT)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.GROUP_HEADING_GAP),
        .padding = .xy(look.scaled(list_look.PADDING_X), 0),
    };
    const heading = Rect{ .key = key, .style = heading_style };
    _ = try heading.open(context);
    const text_size = look.scaled(palette.SMALL_FONT_SIZE);
    const title = if (first.system.len == 0) list_look.NO_SYSTEM_TEXT else std.ascii.upperString(try arena.alloc(u8, first.system.len), first.system);
    const title_color = if (first.system.len == 0) list_look.MUTED else look.system_colors[rows[0]];

    // The security toggle edits the headings too, so the system part's group heading opens System Names.
    const is_system_part = for (rows) |index| {
        if (SAMPLES[index].is_system_part) break true;
    } else false;
    const title_style = try groupStyle(arena, look.scaled(list_look.SECURITY_GAP));
    const title_group = Rect{ .key = key.indexed(1), .style = title_style };
    var part: ?panel_preview.Part = null;
    if (is_system_part) part = try openPart(window, context, look, title_style.*, list_look.PANEL, .systems, true) else _ = try title_group.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = title, .style = try widgets.textStyle(arena, title_color, text_size, .{}) });
    if (look.shows_security and first.system.len > 0) {
        const security_text = security.securityText(try arena.create([security.SECURITY_TEXT_MAX]u8), first.security_tenths);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = security_text, .style = try widgets.textStyle(arena, security.securityTextColor(&security.EVE_COLORS, first.security_tenths), text_size, .{}) });
    }
    if (part) |open| try open.close(context) else try title_group.close(context);

    const rule_style = try arena.create(ui.Style);
    rule_style.* = .{ .width = .grow(), .height = .fixed(1), .background = color_convert.solid(list_look.DIVIDER) };
    try context.e(Rect{ .key = key.indexed(4), .style = rule_style });
    const count_text = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), rows.len);
    try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = count_text, .style = try widgets.textStyle(arena, list_look.MUTED, text_size, .{}) });
    try heading.close(context);
}

/// A rule over the sample rates added up, as the part that edits the totals line.
fn totalsFooter(window: *Window, context: *ui.Frame, look: *const Look) !void {
    const arena = context.arena();
    const footer_style = try arena.create(ui.Style);
    footer_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(look.sizes.footer_height)),
        .direction = .row,
        .@"align" = .center,
        .padding = .init(0, look.scaled(list_look.PADDING_X - PART_PADDING), 0, look.scaled(list_look.PADDING_X - PART_PADDING)),
        .border_width = .edges(1, 0, 0, 0),
        .border_color = color_convert.solid(list_look.DIVIDER),
    };
    const footer = Rect{ .key = TOTALS_KEY, .style = footer_style };
    _ = try footer.open(context);
    const part = try openPart(window, context, look, .{
        .width = .grow(),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.STAT_GAP),
    }, list_look.PANEL, .totals, true);
    try context.e(Text{ .selectable = false, .key = TOTALS_KEY.indexed(1), .content = list_look.TOTALS_TEXT, .style = try widgets.textStyle(arena, list_look.MUTED, look.small_size, .{ .is_bold = true }) });
    for (std.enums.values(list_look.Stat), 2..) |stat, index| {
        const label = look.stat_labels.get(stat);
        if (!label.is_shown) continue;
        try context.e(Text{ .selectable = false, .key = TOTALS_KEY.indexed(index), .content = label.text, .style = try widgets.textStyle(arena, label.color, look.small_size, .{}) });
    }
    try part.close(context);
    try footer.close(context);
}

/// The active row is one part; so are one row's name and system, and each notification and rate.
fn sampleRow(window: *Window, context: *ui.Frame, sample: Sample, index: usize, height: f32, look: *const Look) !void {
    const arena = context.arena();
    const key = ROW_KEY.indexed(index);
    // A part pads its text for its outline, so the space before a name or rate part and after a right-hand part gives that back.
    const name_inset: f32 = if (sample.is_name_part or sample.stats.len > 0) look.scaled(PART_PADDING) else 0;
    const has_right_part = sample.state == .inactive and (sample.right == .notification or (sample.is_system_part and !look.is_grouped));
    const right_inset: f32 = if (has_right_part) look.scaled(PART_PADDING) else 0;
    const has_indicator = look.indicator != .none;
    const row_style = try arena.create(ui.Style);
    row_style.* = .{
        .width = .grow(),
        .height = .fixed(height),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.INDICATOR_GAP) - (if (has_indicator) name_inset else 0),
        .padding = .init(0, look.scaled(list_look.PADDING_X) - right_inset, 0, look.scaled(list_look.PADDING_X) - (if (has_indicator) 0 else name_inset)),
    };
    switch (sample.state) {
        .active => {
            const row = try openPart(window, context, look, row_style.*, list_look.activeTint(look.active_color), .active, true);
            try indicator(context, key.indexed(1), look.active_color, true, look);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_grown = true, .is_bold = true }) });
            try systemSlot(window, context, sample, look.system_colors[index], key.indexed(3), look);
            try row.close(context);
        },
        .inactive => {
            const row = Rect{ .key = key, .style = row_style };
            _ = try row.open(context);
            try indicator(context, key.indexed(1), list_look.BADGE_INACTIVE, false, look);
            const lines = Rect{ .key = key.indexed(4), .style = try linesStyle(arena, look) };
            _ = try lines.open(context);
            const name = Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_bold = true }) };
            if (sample.is_name_part) {
                const part = try openPart(window, context, look, .{}, list_look.PANEL, .names, true);
                try context.e(name);
                try part.close(context);
            } else if (name_inset > 0) {
                const padded_style = try arena.create(ui.Style);
                padded_style.* = .{ .padding = .xy(name_inset, 0) };
                const padded = Rect{ .key = key.indexed(6), .style = padded_style };
                _ = try padded.open(context);
                try context.e(name);
                try padded.close(context);
            } else {
                try context.e(name);
            }
            if (drawsAnyStat(window, sample.stats, look)) try statsLine(window, context, sample.stats, key.indexed(5), look);
            try lines.close(context);
            switch (sample.right) {
                .system => try systemSlot(window, context, sample, look.system_colors[index], key.indexed(3), look),
                .notification => try pillPart(window, context, key.indexed(3), look),
            }
            try row.close(context);
        },
        .excluded => {
            const row = Rect{ .key = key, .style = row_style };
            _ = try row.open(context);
            try indicator(context, key.indexed(1), list_look.BADGE_EXCLUDED, false, look);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, list_look.MUTED, look.name_size, .{ .is_grown = true, .is_bold = true }) });
            try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = "Excluded", .style = try widgets.textStyle(arena, list_look.MUTED, look.small_size, .{ .is_bold = true }) });
            try row.close(context);
        },
    }
}

/// A row's name over its stats line, taking the room the right-hand slot leaves; cut off there, as the panel drops what won't fit.
fn linesStyle(arena: std.mem.Allocator, look: *const Look) !*const ui.Style {
    const lines_style = try arena.create(ui.Style);
    lines_style.* = .{ .width = .grow(), .direction = .column, .gap = look.scaled(list_look.LINE_GAP), .overflow = .hidden };
    return lines_style;
}

/// Side by side, `gap` apart.
fn groupStyle(arena: std.mem.Allocator, gap: f32) !*const ui.Style {
    const group_style = try arena.create(ui.Style);
    group_style.* = .{ .direction = .row, .@"align" = .center, .gap = gap };
    return group_style;
}

/// The system then its security; the system is the part that edits it on the row marked `is_system_part`.
fn systemSlot(window: *Window, context: *ui.Frame, sample: Sample, system_color: u32, key: ui.Key, look: *const Look) !void {
    // Grouped rows sit under their system's heading.
    if (look.is_grouped) return;
    const arena = context.arena();
    const group = Rect{ .key = key, .style = try groupStyle(arena, look.scaled(list_look.SECURITY_GAP)) };
    _ = try group.open(context);
    const opacity = window.client_list.picker.contentOpacity(.systems, look.shows_systems);
    const system_style = try widgets.textStyle(arena, system_color, look.small_size, .{ .opacity = opacity, .is_bold = true });
    if (sample.is_system_part) {
        try textPart(window, context, .systems, key.indexed(1), sample.system, system_style, look.shows_systems, look);
    } else {
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = sample.system, .style = system_style });
    }
    const security_text = security.securityText(try arena.create([security.SECURITY_TEXT_MAX]u8), sample.security_tenths);
    if (look.shows_security) try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = security_text, .style = try widgets.textStyle(arena, security.securityTextColor(&security.EVE_COLORS, sample.security_tenths), look.small_size, .{ .opacity = opacity, .is_bold = true }) });
    try group.close(context);
}

/// The sample notification in its pill, as the part that edits it.
fn pillPart(window: *Window, context: *ui.Frame, key: ui.Key, look: *const Look) !void {
    const arena = context.arena();
    const part = try openPart(window, context, look, .{}, list_look.PANEL, .notifications, look.shows_notifications);
    const opacity = window.client_list.picker.contentOpacity(.notifications, look.shows_notifications);
    const pill_style = try arena.create(ui.Style);
    pill_style.* = .{
        .background = color_convert.solid(list_look.pillFill(list_look.BADGE_ALERT, look.chip_color)),
        .border_width = .all(1),
        .border_color = color_convert.solid(list_look.pillBorder(list_look.BADGE_ALERT)),
        .radius = .{ .fixed = look.scaled(@intCast(list_look.PILL_RADIUS)) },
        .padding = .xy(look.scaled(list_look.PILL_PADDING_X - 1), 0),
        .opacity = opacity,
    };
    const pill = Rect{ .key = key, .style = pill_style };
    _ = try pill.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = SAMPLE_NOTIFICATION, .style = try widgets.textStyle(arena, look.notification_color, look.small_size, .{ .opacity = opacity, .is_bold = true }) });
    try pill.close(context);
    try part.close(context);
}

/// Whether any of `stats` is drawn, if only as a ghost; without one, the name is centred in its row as on the panel.
fn drawsAnyStat(window: *const Window, stats: []const list_look.Stat, look: *const Look) bool {
    for (stats) |stat| {
        if (!window.client_list.picker.stateOf(.ofStat(stat), look.stat_labels.get(stat).is_shown).isHidden()) return true;
    }
    return false;
}

/// A row's rates under its name, each the part that edits it.
fn statsLine(window: *Window, context: *ui.Frame, stats: []const list_look.Stat, key: ui.Key, look: *const Look) !void {
    const arena = context.arena();
    const group = Rect{ .key = key, .style = try groupStyle(arena, look.scaled(list_look.STAT_GAP - 2 * PART_PADDING)) };
    _ = try group.open(context);
    for (stats, 1..) |stat, index| {
        const label = look.stat_labels.get(stat);
        const opacity = window.client_list.picker.contentOpacity(.ofStat(stat), label.is_shown);
        const text_style = try widgets.textStyle(arena, label.color, look.small_size, .{ .opacity = opacity });
        if (!label.has_trend) {
            try textPart(window, context, .ofStat(stat), key.indexed(index), label.text, text_style, label.is_shown, look);
            continue;
        }
        const part = try openPart(window, context, look, .{ .direction = .row, .@"align" = .center, .gap = look.scaled(trend_mark.TEXT_GAP) }, list_look.PANEL, .ofStat(stat), label.is_shown);
        try context.e(Text{ .selectable = false, .key = key.indexed(index), .content = label.text, .style = text_style });
        try panel_preview.trendMark(context, key.indexed(index).indexed(1), look.small_size, opacity);
        try part.close(context);
    }
    try group.close(context);
}

/// `content` as the part that edits it.
fn textPart(window: *Window, context: *ui.Frame, part: Part, key: ui.Key, content: []const u8, text_style: *const ui.Style, is_shown: bool, look: *const Look) !void {
    const open = try openPart(window, context, look, .{}, list_look.PANEL, part, is_shown);
    try context.e(Text{ .selectable = false, .key = key, .content = content, .style = text_style });
    try open.close(context);
}

fn lookOf(arena: std.mem.Allocator, profile: *const config.Config, bench: *const panel_preview.Bench) !Look {
    const list_settings = &profile.list_view;
    const sizes = list_look.metrics(list_settings);
    const column_count: usize = @intCast(list_look.effectiveColumns(list_settings.columns, SAMPLES.len));
    const scale = bench.scaleFor(@floatFromInt(sizes.column_width * @as(i32, @intCast(column_count))));
    const shown = profile.shownColors();
    // A unique border colour varies per character, so a sample stands in for it.
    const active_color = if (shown.uses_unique_border_colors) style.UNIQUE_SAMPLE else shown.active_color;
    const uses_unique_names = list_settings.use_unique_character_name_colors;
    const stat_settings: list_look.StatSettings = .{ .list_settings = list_settings, .mining = &profile.mining, .bounty = &profile.bounty };

    // A fresh store per frame picks the samples' colours as the panel would for these names.
    var character_colors: color_mod.AutoColors = .{};
    var system_store: color_mod.AutoColors = .{};
    var name_colors: [SAMPLES.len]u32 = undefined;
    var system_colors: [SAMPLES.len]u32 = undefined;
    for (SAMPLES, &name_colors, &system_colors) |sample, *name_color, *system_color| {
        const plain_name = if (sample.state == .active) list_look.ACTIVE_NAME else list_look.NAME;
        name_color.* = if (uses_unique_names) character_colors.colorFor(arena, sample.name, &.{}) else plain_name;
        system_color.* = if (shown.uses_unique_system_colors and sample.system.len > 0) system_store.colorFor(arena, sample.system, &.{}) else shown.system_name_color;
    }

    var stat_labels: std.EnumArray(list_look.Stat, StatLabel) = .initUndefined();
    for (std.enums.values(list_look.Stat)) |stat| {
        const kind = list_look.statKind(list_settings, stat);
        const sample = SAMPLE_VALUES.get(kind);
        const unit = list_look.rateUnit(stat_settings, stat);
        const value = switch (kind) {
            .incoming_dps, .outgoing_dps, .bounty_isk => sample,
            .mining_volume => sample * profile.mining.m3_rate_unit.seconds() / std.time.s_per_min,
            .mining_isk => sample * profile.mining.isk_rate_unit.seconds() / std.time.s_per_min,
        };
        var writer: std.Io.Writer = .fixed(try arena.alloc(u8, list_look.STAT_TEXT_MAX));
        list_look.writeStat(&writer, .{ .stat = stat, .kind = kind, .value = value, .has_prefix = list_look.hasPrefix(list_settings, stat), .unit = unit });
        stat_labels.set(stat, .{
            .text = writer.buffered(),
            .has_trend = stat == .mining_rate and list_settings.show_mining_trend,
            .color = list_look.statColor(list_settings, stat),
            .is_shown = list_look.showsStat(stat_settings, stat),
        });
    }

    return .{
        .active_color = active_color,
        .name_colors = name_colors,
        .system_colors = system_colors,
        .notification_color = profile.notifications.alertFor(.fleet_invite).text_color orelse list_settings.notification_color,
        .chip_color = profile.notifications.alertFor(.fleet_invite).chip_color orelse list_settings.notification_chip_color,
        .name_size = @as(f32, @floatFromInt(list_settings.font_size)) * scale,
        .small_size = @as(f32, @floatFromInt(list_look.smallFontSize(list_settings.font_size))) * scale,
        .shows_systems = list_settings.show_system_name,
        .shows_security = list_settings.show_system_security,
        .shows_notifications = list_settings.show_notifications,
        .shows_totals = list_look.showsTotals(stat_settings),
        .is_grouped = list_settings.group_by_system,
        .indicator = list_settings.indicator_style,
        .stat_labels = stat_labels,
        .sizes = sizes,
        .column_count = column_count,
        .scale = scale,
    };
}

/// `is_shown` is whether the list shows the part's text; the active row's always is.
fn openPart(window: *Window, context: *ui.Frame, look: *const Look, base: ui.Style, background: u32, part: Part, is_shown: bool) !panel_preview.Part {
    var part_style = base.with(.{ .background = color_convert.solid(background) });
    var inset = [2]f32{ 0, 0 };
    // The row's own padding already places the active row's content.
    if (part != .active) {
        // The pill's fill would cover the outline's top and bottom edges.
        const inset_y: f32 = if (part == .notifications) panel_preview.PART_BORDER else 0;
        inset = .{ look.scaled(PART_PADDING), inset_y };
        part_style.padding = .xy(inset[0], inset[1]);
    }
    return window.client_list.picker.openPart(window, context, part_style, inset, part, is_shown);
}

/// A row's dot, bigger for the active client; every dot sits in a slot that wide, so names line up.
fn indicator(context: *ui.Frame, key: ui.Key, color: u32, is_lit: bool, look: *const Look) !void {
    const diameter = look.scaled(2 * (if (is_lit) list_look.LIT_BADGE_RADIUS else list_look.BADGE_RADIUS));
    const shape: ui.Style = switch (look.indicator) {
        .dot => .{ .width = .fixed(diameter), .height = .fixed(diameter), .radius = .{ .fixed = diameter / 2 } },
        .square => .{ .width = .fixed(diameter), .height = .fixed(diameter) },
        .none => return,
    };
    const arena = context.arena();
    const slot_style = try arena.create(ui.Style);
    slot_style.* = .{ .width = .fixed(look.scaled(2 * list_look.LIT_BADGE_RADIUS)), .direction = .row, .justify = .center, .@"align" = .center };
    const slot = Rect{ .key = key, .style = slot_style };
    _ = try slot.open(context);
    const indicator_shape = try arena.create(ui.Style);
    indicator_shape.* = shape.with(.{ .background = color_convert.solid(color) });
    try context.e(Rect{ .key = key.indexed(1), .style = indicator_shape });
    try slot.close(context);
}

/// The selected part's settings.
fn settings(window: *Window, context: *ui.Frame, list_view: ListRef, part: Part) !void {
    try requirementNotices(window, context, part);

    const follows_thumbnails = window.session.showsThumbnails();
    switch (part) {
        .panel => try layout(window, context, list_view),
        .active => {
            if (follows_thumbnails) return window.widgets.notice(context, .src(@src()), "Follows the thumbnails' active border color.");
            try window.bind.toggle(context, list_view, "use_unique_active_colors", "Unique Colors");
            try window.widgets.hintText(context, .src(@src()), "Each character's mark gets its own color.");
            const group = try window.widgets.openGroup(context, .src(@src()), !list_view.get("use_unique_active_colors"));
            try window.bind.optionalColor(context, list_view, "active_color", "Active Color", window.session.profile().target.accent_color);
            try window.widgets.hintText(context, .src(@src()), "Marks the client you're in.");
            try group.close(context);
        },
        // The list's own setting in every view mode, unlike the active and system colors.
        .names => {
            try window.bind.toggle(context, list_view, "use_unique_character_name_colors", "Unique Colors");
            try window.widgets.hintText(context, .src(@src()), "Each character's name gets its own color.");
        },
        .systems => {
            try window.bind.toggle(context, list_view, "show_system_security", "Show Security Status");
            try window.widgets.hintText(context, .src(@src()), "Beside the system's name, in the game's colors.");
            if (follows_thumbnails) return window.widgets.notice(context, .src(@src()), "Colors follow the thumbnails' system name settings.");
            try window.bind.toggle(context, list_view, "use_unique_system_colors", "Unique Colors");
            try window.widgets.hintText(context, .src(@src()), "Each system gets its own color; System Colors overrides it.");
            const group = try window.widgets.openGroup(context, .src(@src()), !list_view.get("use_unique_system_colors"));
            try window.bind.rgb(context, list_view, "system_name_color", "Text Color");
            try window.widgets.hintText(context, .src(@src()), "Used while unique colors are off.");
            try group.close(context);
        },
        .notifications => {
            try window.bind.rgb(context, list_view, "notification_color", "Text Color");
            try window.widgets.hintText(context, .src(@src()), "Used when the alert type has no color of its own.");
            try window.bind.optionalColor(context, list_view, "notification_chip_color", "Chip Color", list_look.pillFill(list_look.BADGE_ALERT, null));
            try window.widgets.hintText(context, .src(@src()), "Used when the alert type has none of its own. Reset uses a shade of the border color.");
        },
        .incoming_dps => try statSettings(window, context, list_view, .{
            .show_field = "show_incoming_dps",
            .prefix_field = "show_incoming_prefix",
            .prefix_label = "Show IN: Prefix",
            .prefix_hint = "Puts IN: before the number so it's easy to tell apart.",
            .color_field = "incoming_dps_color",
            .tracker = "combat",
        }),
        .outgoing_dps => try statSettings(window, context, list_view, .{
            .show_field = "show_outgoing_dps",
            .prefix_field = "show_outgoing_prefix",
            .prefix_label = "Show OUT: Prefix",
            .prefix_hint = "Puts OUT: before the number so it's easy to tell apart.",
            .color_field = "outgoing_dps_color",
            .tracker = "combat",
        }),
        .mining_rate => switch (list_view.get("mining_measure")) {
            inline .volume, .isk => |measure| try statSettings(window, context, list_view, .{
                .show_field = "show_mining_rate",
                .prefix_field = "show_mining_prefix",
                .prefix_label = "Show M: Prefix",
                .prefix_hint = "Puts M: before the rate so it's easy to tell apart.",
                .color_field = "mining_rate_color",
                .tracker = "mining",
                .trend_field = "show_mining_trend",
                .measure_field = "mining_measure",
                .unit = switch (measure) {
                    .volume => .{ .field = "m3_rate_unit", .label = "m3 Per", .hint = "Shows m3 mined per minute or per hour." },
                    .isk => .{ .field = "isk_rate_unit", .label = "ISK Per", .hint = "Shows ISK earned per minute or per hour." },
                },
            }),
        },
        .bounty_rate => try statSettings(window, context, list_view, .{
            .show_field = "show_bounty_rate",
            .prefix_field = "show_bounty_prefix",
            .prefix_label = "Show ISK: Prefix",
            .prefix_hint = "Puts ISK: before the rate so it's easy to tell apart.",
            .color_field = "bounty_rate_color",
            .tracker = "bounty",
            .unit = .{ .field = "isk_rate_unit", .label = "ISK Per", .hint = "Shows ISK earned per minute or per hour." },
        }),
        .totals => try window.widgets.paragraph(context, .src(@src()), "Adds up the rates the rows show."),
    }
}

/// What else has to be on for the part's text to show, as the Text Overlays preview says.
fn requirementNotices(window: *Window, context: *ui.Frame, part: Part) !void {
    const profile = window.session.profile().target;
    const is_monitoring = window.session.global().target.chatlog.enabled;
    const needs_chatlog = switch (part) {
        .panel, .active, .names, .notifications => false,
        .systems, .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate, .totals => true,
    };
    if (needs_chatlog and !is_monitoring) try window.widgets.notice(context, .src(@src()), "Requires Log Monitoring to be enabled.");
    const stat_settings: list_look.StatSettings = .{ .list_settings = &profile.list_view, .mining = &profile.mining, .bounty = &profile.bounty };
    if (part == .totals and !list_look.showsAnyStat(stat_settings)) try window.widgets.notice(context, .src(@src()), "Needs at least one rate shown on the rows.");
    if (part == .notifications and !is_monitoring) try window.widgets.notice(context, .src(@src()), "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.");
    if (part == .notifications and !profile.notifications.enabled) try window.widgets.notice(context, .src(@src()), "Requires alerts switched on in the Alert Options tab.");
}

fn statSettings(window: *Window, context: *ui.Frame, list_view: ListRef, comptime rows: StatRows) !void {
    try window.bind.toggle(context, list_view, rows.prefix_field, rows.prefix_label);
    try window.widgets.hintText(context, .str("knots.client_list.prefix.hint:" ++ rows.show_field), rows.prefix_hint);
    if (rows.trend_field) |field| {
        try window.bind.toggle(context, list_view, field, "Show Trend");
        try window.widgets.hintText(context, .str("knots.client_list.trend.hint:" ++ rows.show_field), "A green up arrow while the rate climbs, a green = while it's steady, and a red down arrow while a laser is idle.");
    }
    try window.bind.rgb(context, list_view, rows.color_field, "Text Color");
    try sharedSettings(window, context, list_view, rows);
}

/// The fields the Text Overlays preview edits for the rate too, with the list's own m3 or ISK choice above the period it picks.
fn sharedSettings(window: *Window, context: *ui.Frame, list_view: ListRef, comptime rows: StatRows) !void {
    var tracker = window.session.profile().child(rows.tracker);
    // The Text Overlays preview binds these fields at the list's index.
    tracker.index = list_view.index + 1;
    const key = "knots.client_list.shared:" ++ rows.show_field;
    try window.bind.number(context, tracker, "window_seconds", "Averaging Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .str(key ++ ":window"), "The rate is averaged over this time.");
    try window.bind.number(context, tracker, "update_interval_ms", "Update Interval", .{ .unit = "s", .shows_seconds = true });
    try window.widgets.hintText(context, .str(key ++ ":interval"), "How often the number changes.");
    if (rows.measure_field) |field| {
        const options = &.{ "m3", "ISK" };
        if (list_view.get(field) == .isk) {
            if (try window.bind.segmentedWithLink(context, list_view, field, "Unit", options, "Ore Prices \u{203A}")) window.widgets.requestPlace(context, mining.PLACE);
        } else {
            try window.bind.segmented(context, list_view, field, "Unit", options);
        }
        try window.widgets.hintText(context, .str(key ++ ":measure"), "The volume mined, or what it's worth at the General tab's ore prices.");
    }
    if (rows.unit) |unit| {
        try window.bind.segmented(context, tracker, unit.field, unit.label, &.{ "Minute", "Hour" });
        try window.widgets.hintText(context, .str(key ++ ":unit"), unit.hint);
    }
}
