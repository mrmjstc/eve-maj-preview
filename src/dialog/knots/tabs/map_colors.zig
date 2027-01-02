//! The configuration window's Map tab, its Colors page: the palette they start from, and a colour for everything the map draws; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const map_palettes = @import("../../../config/map_palettes.zig");
const highlight = @import("../../../panels/map/highlight.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const panel_settings = @import("panel_settings.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("map/scene.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const ColorsRef = session.Ref(config.MapColors);
const Focus = highlight.Focus;
const MapRef = session.Ref(config.MapPanel);
const Palette = map_palettes.Palette;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

const PALETTE_MAX_WIDTH: f32 = 168;

const ALLIANCES = [_]Swatch{
    .{ .field = "alliance1_color", .caption = "1" },
    .{ .field = "alliance2_color", .caption = "2" },
    .{ .field = "alliance3_color", .caption = "3" },
    .{ .field = "alliance4_color", .caption = "4" },
    .{ .field = "alliance5_color", .caption = "5" },
    .{ .field = "alliance6_color", .caption = "6" },
    .{ .field = "alliance7_color", .caption = "7" },
    .{ .field = "alliance8_color", .caption = "8" },
    .{ .field = "alliance9_color", .caption = "9" },
    .{ .field = "alliance10_color", .caption = "10" },
};
const SECURITY_LEVELS = [_]Swatch{
    .{ .field = "security10_color", .caption = "1.0" },
    .{ .field = "security09_color", .caption = "0.9" },
    .{ .field = "security08_color", .caption = "0.8" },
    .{ .field = "security07_color", .caption = "0.7" },
    .{ .field = "security06_color", .caption = "0.6" },
    .{ .field = "security05_color", .caption = "0.5" },
    .{ .field = "security04_color", .caption = "0.4" },
    .{ .field = "security03_color", .caption = "0.3" },
    .{ .field = "security02_color", .caption = "0.2" },
    .{ .field = "security01_color", .caption = "0.1" },
    .{ .field = "security00_color", .caption = "0.0" },
    .{ .field = "deepest_null_color", .caption = "-1.0" },
};

comptime {
    if (ALLIANCES.len != config.MapColors.alliance_color_count) @compileError("every alliance colour needs a swatch");
}

/// One of a row of colours without labels of their own.
const Swatch = struct {
    field: []const u8,
    /// Under it; the same in every language.
    caption: []const u8,
};

/// A colour after its label, two to a line.
const Cell = struct {
    field: []const u8,
    /// English.
    label: []const u8,
    /// What it's drawn on, in English; shows while the label is hovered.
    hint: []const u8,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const map = window.session.profile().child("map_panel");
    const colors = map.child("colors");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const heading = try window.widgets.openHeading(context, "Preview:map_colors", "Preview", "Hover a color to light it up here.");
    try palettePicker(window, context, map);
    const preview: preview_card.PreviewCard = try .openIn(context, try heading.openCard(context), "map_colors", .{ window.widgets.columnRowRoom() + 2 * style.ROW_INSET, scene.HEIGHT });
    try scene.show(window, context, &preview.scene, null);
    try preview.close(context, map.get("show"));
    try security(window, context, colors);
    try activity(window, context, colors);
    try columns.next(context);
    try backgroundAndNames(window, context, colors);
    try yourCharacters(window, context, map, colors);
    try selection(window, context, colors);
    try gates(window, context, colors);
    try sovereignty(window, context, colors);
    try columns.close(context);
    window.map_preview.settle(context);
}

/// Fills in every colour of the map at once.
fn palettePicker(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const palettes = comptime std.enums.values(Palette);
    const current: ?Palette = .matching(map.get("colors"));
    var labels: std.ArrayList([]const u8) = .empty;
    for (palettes) |palette| try labels.append(context.arena(), paletteLabel(palette));
    // Custom is only listed while it's what shows, as picking it would change nothing.
    if (current == null) try labels.append(context.arena(), lang.text("Custom"));
    const selected_index = if (current) |palette| std.mem.findScalar(Palette, palettes, palette).? else palettes.len;

    const name = lang.text("Palette");
    window.search.captureText(name);
    const group = Rect{ .key = .src(@src()), .style = &style.page_head_control };
    _ = try group.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = name, .style = &style.page_head_label });
    const previous_name = window.widgets.useControlName(name);
    defer _ = window.widgets.useControlName(previous_name);
    if (try window.bind.optionBox(context, .str("knots.map.palette"), labels.items, selected_index, try widgets.cappedSelect(context, labels.items, PALETTE_MAX_WIDTH))) |index| {
        // Custom, past the palettes, is only ever the one already picked.
        if (index < palettes.len) map.set("colors", palettes[index].colors());
    }
    try group.close(context);
}

fn security(window: *Window, context: *ui.Frame, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Security", .{ .hint = "System markers while the map shows Security." });
    try swatchRow(window, context, colors, .str("knots.map.security"), "Security", &SECURITY_LEVELS, .security);
    try card.close(context);
}

fn activity(window: *Window, context: *ui.Frame, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Activity", .{ .hint = "System markers while it shows kills or jumps." });
    try cells(window, context, colors, &.{
        .{ .field = "quiet_color", .label = "No Activity", .hint = "Also systems nobody holds, and those with no figures yet." },
        .{ .field = "low_activity_color", .label = "Low Activity", .hint = "The fewest kills or jumps on the map." },
        .{ .field = "high_activity_color", .label = "High Activity", .hint = "The most kills or jumps on the map." },
        .{ .field = "small_drop_color", .label = "Small Drop in NPC Kills", .hint = "Slightly fewer NPC kills than the hour before." },
        .{ .field = "large_drop_color", .label = "Large Drop in NPC Kills", .hint = "The biggest fall in NPC kills since the hour before." },
    });
    try card.close(context);
}

fn backgroundAndNames(window: *Window, context: *ui.Frame, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Background and Names", .{});
    try cells(window, context, colors, &.{
        .{ .field = "background_color", .label = "Background", .hint = "Also the dark edge around names, markers and lines." },
        .{ .field = "grid_dot_color", .label = "Grid Dots", .hint = "The faint dots behind the map." },
        .{ .field = "system_name_color", .label = "System Names", .hint = "Quiet systems, and region names on the New Eden map." },
        .{ .field = "highlighted_name_color", .label = "Highlighted System Names", .hint = "Systems you hover, in jump range, or with a client or intel." },
        .{ .field = "selected_name_color", .label = "Selected System Name", .hint = "The system you clicked." },
        .{ .field = "region_name_color", .label = "Region Names", .hint = "The large names behind a region's systems." },
    });
    if (panel_settings.themeOf(window).replaces_defaults) try window.widgets.cardNote(context, .str("knots.map.theme.note"), "The EVE Theme sets the grays and whites you haven't changed.", null);
    try card.close(context);
}

fn yourCharacters(window: *Window, context: *ui.Frame, map: MapRef, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Your Characters", .{});
    const line = Rect{ .key = .str("knots.map.characters"), .style = &style.color_line_first };
    _ = try line.open(context);
    const active = try window.widgets.openColorCell(context, .str("knots.map.active_client"), "Active Client", "Marks the client you're in.");
    try window.bind.optionalColorBox(context, map, "active_client_color", window.session.profile().target.accent_color);
    try active.close(context);
    window.map_preview.lightColorRow(window, context, map, "active_client_color", .active_client_color);
    try colorCell(window, context, colors, .{ .field = "client_color", .label = "Clients Without a Color", .hint = "Clients whose character has no color of its own." });
    try line.close(context);
    try card.close(context);
}

fn selection(window: *Window, context: *ui.Frame, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Selection", .{});
    try cells(window, context, colors, &.{
        .{ .field = "selection_ring_color", .label = "Selection Ring", .hint = "The ring around the system or region you click or hover." },
        .{ .field = "selected_system_color", .label = "Selection Disc", .hint = "The disc behind the system you clicked." },
        .{ .field = "highlighted_gate_color", .label = "Highlighted Gates", .hint = "Gates of the selected system and the one under the mouse." },
        .{ .field = "ping_color", .label = "Locate Ripple", .hint = "Points out a system you pick from the search or a list." },
    });
    try card.close(context);
}

fn gates(window: *Window, context: *ui.Frame, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Gates", .{});
    try cells(window, context, colors, &.{
        .{ .field = "local_gate_color", .label = "Within a Constellation", .hint = "Also the lines between regions on the New Eden map." },
        .{ .field = "constellation_gate_color", .label = "Between Constellations", .hint = "Gates to another constellation in the same region." },
        .{ .field = "region_gate_color", .label = "Between Regions", .hint = "Gates leading out of a region, and the names beside them." },
    });
    try card.close(context);
}

fn sovereignty(window: *Window, context: *ui.Frame, colors: ColorsRef) !void {
    const card = try window.widgets.openCard(context, "Sovereignty", .{ .hint = "For alliances without a logo color, largest first." });
    try swatchRow(window, context, colors, .str("knots.map.alliances"), "Alliances Without a Logo Color", &ALLIANCES, .alliance_colors);
    try cells(window, context, colors, &.{
        .{ .field = "other_holder_color", .label = "Other Holders", .hint = "Alliances left over once those ten colors are used." },
        .{ .field = "low_adm_color", .label = "Low ADM", .hint = "The weakest sov hubs, at ADM 1.0." },
        .{ .field = "high_adm_color", .label = "High ADM", .hint = "The strongest sov hubs, at ADM 6.0." },
    });
    try card.close(context);
}

fn paletteLabel(palette: Palette) []const u8 {
    return switch (palette) {
        .default => lang.text("Default"),
        .red_green => lang.text("Red-Green Colorblind"),
        .blue_yellow => lang.text("Blue-Yellow Colorblind"),
        .high_contrast => lang.text("High Contrast"),
        .muted => lang.text("Muted"),
        .grayscale => lang.text("Grayscale"),
    };
}

fn cells(window: *Window, context: *ui.Frame, colors: ColorsRef, comptime list: []const Cell) !void {
    // Only fails for a divisor of 0.
    const line_count = comptime std.math.divCeil(usize, list.len, 2) catch unreachable;
    inline for (0..line_count) |index| {
        const first = list[2 * index];
        const line = Rect{ .key = .str("knots.map.color_line:" ++ first.field), .style = if (window.widgets.nextRowHasDivider()) &style.color_line else &style.color_line_first };
        _ = try line.open(context);
        try colorCell(window, context, colors, first);
        if (2 * index + 1 < list.len) try colorCell(window, context, colors, list[2 * index + 1]) else try context.e(Rect{ .key = line.key.indexed(1), .style = &style.spacer });
        try line.close(context);
    }
}

/// Lights what it's drawn on while it's hovered or its picker is open.
fn colorCell(window: *Window, context: *ui.Frame, colors: ColorsRef, comptime cell: Cell) !void {
    const row = try window.widgets.openColorCell(context, .str("knots.map.color:" ++ cell.field), cell.label, cell.hint);
    try window.bind.rgbBox(context, colors, cell.field);
    try row.close(context);
    window.map_preview.lightColorRow(window, context, colors, cell.field, .{ .color = @field(highlight.Color, cell.field) });
}

/// On one line, or two where they don't fit; the row lights `focus`, and an open picker just its own colour's part of it.
/// `name`: what they're colours of, in English, for the search and screen readers.
fn swatchRow(window: *Window, context: *ui.Frame, colors: ColorsRef, key: ui.Key, name: []const u8, comptime swatches: []const Swatch, focus: Focus) !void {
    const shown = lang.text(name);
    window.search.captureText(shown);
    const needed = swatches.len * style.CONTROL_HEIGHT + (swatches.len - 1) * style.SWATCH_MIN_GAP;
    const per_line = if (window.widgets.columnRowRoom() >= needed) swatches.len else (swatches.len + 1) / 2;
    const row = try window.widgets.openRow(context, key);
    const previous_name = window.widgets.useControlName(shown);
    defer _ = window.widgets.useControlName(previous_name);
    const block = Rect{ .key = key.indexed(3), .style = &style.swatch_lines };
    _ = try block.open(context);
    var line: ?Rect = null;
    inline for (swatches, 0..) |swatch, index| {
        if (index % per_line == 0) {
            if (line) |full| try full.close(context);
            line = .{ .key = block.key.indexed(index), .style = &style.swatch_line };
            _ = try line.?.open(context);
        }
        const cell = Rect{ .key = key.indexed(4).indexed(index), .style = &style.swatch_cell };
        _ = try cell.open(context);
        window.widgets.useRowPart(swatch.caption);
        try window.bind.rgbBox(context, colors, swatch.field);
        try context.e(Text{ .selectable = false, .key = cell.key.indexed(1), .content = swatch.caption, .style = &style.hint_plain });
        try cell.close(context);
    }
    if (line) |last| try last.close(context);
    window.widgets.useRowPart(null);
    try block.close(context);
    try row.close(context);
    window.map_preview.lightRow(window, focus);
    inline for (swatches) |swatch| window.map_preview.lightPicker(context, colors, swatch.field, .{ .color = @field(highlight.Color, swatch.field) });
}
