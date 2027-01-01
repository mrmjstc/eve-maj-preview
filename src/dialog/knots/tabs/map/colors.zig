//! The Map tab's colour settings: the palette they start from, and a colour for everything the map draws; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const map_palettes = @import("../../../../config/map_palettes.zig");
const highlight = @import("../../../../panels/map/highlight.zig");
const session = @import("../../session.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const panel_settings = @import("../panel_settings.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const ColorsRef = session.Ref(config.MapColors);
const Focus = highlight.Focus;
const MapRef = session.Ref(config.MapPanel);
const Palette = map_palettes.Palette;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

const PALETTE_MAX_WIDTH: f32 = 168;
/// The palette's while the stage is narrow.
const PALETTE_NARROW_WIDTH: f32 = 96;

/// One of several colours on a row.
const Swatch = struct {
    field: []const u8,
    /// Under it; the same in every language.
    caption: []const u8,
};

const ALLIANCES = [_][]const Swatch{
    &.{ .{ .field = "alliance1_color", .caption = "1" }, .{ .field = "alliance2_color", .caption = "2" }, .{ .field = "alliance3_color", .caption = "3" }, .{ .field = "alliance4_color", .caption = "4" }, .{ .field = "alliance5_color", .caption = "5" } },
    &.{ .{ .field = "alliance6_color", .caption = "6" }, .{ .field = "alliance7_color", .caption = "7" }, .{ .field = "alliance8_color", .caption = "8" }, .{ .field = "alliance9_color", .caption = "9" }, .{ .field = "alliance10_color", .caption = "10" } },
};
const HIGH_SECURITY = [_]Swatch{ .{ .field = "security10_color", .caption = "1.0" }, .{ .field = "security09_color", .caption = "0.9" }, .{ .field = "security08_color", .caption = "0.8" }, .{ .field = "security07_color", .caption = "0.7" }, .{ .field = "security06_color", .caption = "0.6" }, .{ .field = "security05_color", .caption = "0.5" } };
const LOW_SECURITY = [_]Swatch{ .{ .field = "security04_color", .caption = "0.4" }, .{ .field = "security03_color", .caption = "0.3" }, .{ .field = "security02_color", .caption = "0.2" }, .{ .field = "security01_color", .caption = "0.1" } };
const NULL_SECURITY = [_]Swatch{ .{ .field = "security00_color", .caption = "0.0" }, .{ .field = "deepest_null_color", .caption = "-1.0" } };

comptime {
    var count: usize = 0;
    for (ALLIANCES) |line| count += line.len;
    if (count != config.MapColors.alliance_color_count) @compileError("every alliance colour needs a swatch");
}

/// The stage head's choice of palette, which fills in every colour of the map.
pub fn palettePicker(window: *Window, context: *ui.Frame, has_room: bool) !void {
    const map = window.session.profile().child("map_panel");
    const palettes = comptime std.enums.values(Palette);
    const current: ?Palette = .matching(map.get("colors"));
    var labels: std.ArrayList([]const u8) = .empty;
    for (palettes) |palette| try labels.append(context.arena(), paletteLabel(palette));
    // Custom is only listed while it's what shows, as picking it would change nothing.
    if (current == null) try labels.append(context.arena(), lang.text("Custom"));
    const selected_index = if (current) |palette| std.mem.findScalar(Palette, palettes, palette).? else palettes.len;

    const name = lang.text("Palette");
    window.search.captureText(name);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = name, .style = &style.preview_stage_label });
    const previous_name = window.widgets.useControlName(name);
    const select_style = try widgets.cappedSelect(context, labels.items, if (has_room) PALETTE_MAX_WIDTH else PALETTE_NARROW_WIDTH);
    if (try window.bind.optionBox(context, .str("knots.map.palette"), labels.items, selected_index, select_style)) |index| {
        // Custom, past the palettes, is only ever the one already picked.
        if (index < palettes.len) map.set("colors", palettes[index].colors());
    }
    _ = window.widgets.useControlName(previous_name);
}

pub fn backgroundAndNames(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    try window.map_preview.colorRow(window, context, ref, "background_color", "Background", "Also the dark edge around names, markers and lines.");
    try window.map_preview.colorRow(window, context, ref, "grid_dot_color", "Grid Dots", "The faint dots behind the map.");
    try window.map_preview.colorRow(window, context, ref, "system_name_color", "System Names", "Systems with nothing happening in them, and region names on the New Eden map.");
    try window.map_preview.colorRow(window, context, ref, "highlighted_name_color", "Highlighted System Names", "Systems under the mouse, with a client or intel in them, or in jump range.");
    try window.map_preview.colorRow(window, context, ref, "selected_name_color", "Selected System Name", "The system you clicked.");
    try window.map_preview.colorRow(window, context, ref, "region_name_color", "Region Names", "The large names behind a region's systems.");
    try window.widgets.cardNote(context, .str("knots.map.palette.note"), "The palette above the map fills in every color at once. Red-Green suits deuteranopia and protanopia, and Blue-Yellow tritanopia. Alliance logos, NPC factions and your characters keep their own colors.", null);
    if (panel_settings.themeOf(window).replaces_defaults) try window.widgets.cardNote(context, .str("knots.map.theme.note"), "With the EVE Theme, the map's gray and white parts take EVE's shades until you change them here.", null);
}

pub fn yourCharacters(window: *Window, context: *ui.Frame, map: MapRef, ref: ColorsRef) !void {
    window.widgets.describeRow("Marks the client you're in.");
    try window.bind.optionalColor(context, map, "active_client_color", "Active Client", window.session.profile().target.accent_color);
    window.map_preview.lightColorRow(window, context, map, "active_client_color", .active_client_color);
    try window.map_preview.colorRow(window, context, ref, "client_color", "Clients Without a Color", "Clients whose character has no color of its own.");
    try window.widgets.cardNote(context, .str("knots.map.characters.note"), "A character's own color is set with its other settings.", .toPage(.characters));
}

pub fn selection(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    try window.map_preview.colorRow(window, context, ref, "selection_ring_color", "Selection Ring", "The ring around the selected system or region, and the one under the mouse.");
    try window.map_preview.colorRow(window, context, ref, "selected_system_color", "Selection Disc", "The disc behind the system you clicked.");
    try window.map_preview.colorRow(window, context, ref, "highlighted_gate_color", "Highlighted Gates", "Gates of the selected system and the one under the mouse.");
    try window.map_preview.colorRow(window, context, ref, "ping_color", "Locate Ripple", "Points out a system you pick from the search or a list.");
}

pub fn gates(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    try window.map_preview.colorRow(window, context, ref, "local_gate_color", "Within a Constellation", "Also the lines between regions on the New Eden map.");
    try window.map_preview.colorRow(window, context, ref, "constellation_gate_color", "Between Constellations", "Gates to another constellation in the same region.");
    try window.map_preview.colorRow(window, context, ref, "region_gate_color", "Between Regions", "Gates leading out of a region, and the names beside them.");
    try window.widgets.cardNote(context, .str("knots.map.gates.note"), "Ansiblex Gates and Region Dividers have their color under Layers.", null);
}

pub fn security(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    try swatchRow(window, context, ref, .str("knots.map.high_security"), "High Security", &.{&HIGH_SECURITY}, .security);
    try swatchRow(window, context, ref, .str("knots.map.low_security"), "Low Security", &.{&LOW_SECURITY}, .security);
    window.widgets.describeRow("Levels between 0.0 and -1.0 blend from one color to the other.");
    try swatchRow(window, context, ref, .str("knots.map.null_security"), "Null Security", &.{&NULL_SECURITY}, .security);
    try window.widgets.cardNote(context, .str("knots.map.security.note"), "Also used for security levels in the map's tooltips and cards.", null);
}

pub fn activity(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    try window.map_preview.colorRow(window, context, ref, "quiet_color", "No Activity", "Also systems nobody holds, and those with no figures yet.");
    try window.map_preview.colorRow(window, context, ref, "low_activity_color", "Low Activity", "The fewest kills or jumps on the map.");
    try window.map_preview.colorRow(window, context, ref, "high_activity_color", "High Activity", "The most kills or jumps on the map.");
    try window.map_preview.colorRow(window, context, ref, "small_drop_color", "Small Drop in NPC Kills", "Slightly fewer NPC kills than the hour before.");
    try window.map_preview.colorRow(window, context, ref, "large_drop_color", "Large Drop in NPC Kills", "The biggest fall in NPC kills since the hour before.");
}

pub fn sovereignty(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    window.widgets.describeRow("Alliances normally take a color from their logo, or one picked for them if they have none. Those with a gray logo take these in order, the largest on the map first.");
    try swatchRow(window, context, ref, .str("knots.map.alliances"), "Alliances Without a Logo Color", &ALLIANCES, .alliance_colors);
    try window.map_preview.colorRow(window, context, ref, "other_holder_color", "Other Holders", "Alliances left over once those ten colors are used.");
    try window.map_preview.colorRow(window, context, ref, "low_adm_color", "Low ADM", "The weakest sov hubs, at ADM 1.0. Levels in between blend the two colors.");
    try window.map_preview.colorRow(window, context, ref, "high_adm_color", "High ADM", "The strongest sov hubs, at ADM 6.0.");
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

/// Several colours under one label; the row lights `focus`, and an open picker just its own colour's part of it.
fn swatchRow(window: *Window, context: *ui.Frame, ref: ColorsRef, key: ui.Key, label: []const u8, comptime lines: []const []const Swatch, focus: Focus) !void {
    const row = try window.widgets.openStackedBinding(context, key, label);
    const block = Rect{ .key = key.indexed(3), .style = &style.swatch_lines };
    _ = try block.open(context);
    inline for (lines, 0..) |swatches, line_index| {
        const line = Rect{ .key = block.key.indexed(line_index), .style = &style.swatch_line };
        _ = try line.open(context);
        inline for (swatches, 0..) |swatch, swatch_index| {
            const cell = Rect{ .key = line.key.indexed(swatch_index), .style = &style.swatch_cell };
            _ = try cell.open(context);
            window.widgets.useRowPart(swatch.caption);
            try window.bind.rgbBox(context, ref, swatch.field);
            try context.e(Text{ .selectable = false, .key = cell.key.indexed(1), .content = swatch.caption, .style = &style.hint_plain });
            try cell.close(context);
        }
        try line.close(context);
    }
    window.widgets.useRowPart(null);
    try block.close(context);
    try row.close(context);
    window.map_preview.lightRow(window, focus);
    inline for (lines) |swatches| {
        inline for (swatches) |swatch| window.map_preview.lightPicker(context, ref, swatch.field, .{ .color = @field(highlight.Color, swatch.field) });
    }
}
