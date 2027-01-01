//! The configuration window's Map Colors tab: a palette to start from, and a colour for everything the map draws; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const map_palettes = @import("../../../config/map_palettes.zig");
const highlight = @import("../../../panels/map/highlight.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const map_preview = @import("map_preview.zig");
const panel_settings = @import("panel_settings.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const SelectInput = ui.component.SelectInput;
const ColorsRef = session.Ref(config.MapColors);
const MapRef = session.Ref(config.MapPanel);
const Palette = map_palettes.Palette;
const Window = window_mod.Window;

const ALLIANCE_FIELDS = [_][]const u8{ "alliance1_color", "alliance2_color", "alliance3_color", "alliance4_color", "alliance5_color", "alliance6_color", "alliance7_color", "alliance8_color", "alliance9_color", "alliance10_color" };

comptime {
    if (ALLIANCE_FIELDS.len != config.MapColors.alliance_color_count) @compileError("every alliance colour needs a swatch");
}

/// A section dimmed while the map is off.
const ColorSection = struct {
    section: widgets.Section,
    group: widgets.Group,

    fn open(window: *Window, context: *ui.Frame, comptime title: []const u8, comptime hint: []const u8) !ColorSection {
        const section = try window.widgets.openSection(context, title, hint, &style.section);
        const is_map_shown = window.session.profile().target.map_panel.show;
        return .{ .section = section, .group = try window.widgets.openGroup(context, .str("knots.map_colors:" ++ title), is_map_shown) };
    }

    fn close(self: ColorSection, context: *ui.Frame) !void {
        try self.group.close(context);
        try self.section.close(context);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const map_ref = window.session.profile().child("map_panel");
    if (!map_ref.get("show")) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Map Colors requires the map switched on in the Map Options tab.", "Go to Map Options", .{ .page = .map_panel });
    }
    const ref = map_ref.child("colors");
    try palettePicker(window, context, map_ref);
    try base(window, context, map_ref);
    try selection(window, context, ref);
    try gates(window, context, ref);
    try security(window, context, ref);
    try activity(window, context, ref);
    try sovereignty(window, context, ref);
    try layers(window, context, ref);
    map_preview.settle(window, context);
}

fn palettePicker(window: *Window, context: *ui.Frame, map_ref: MapRef) !void {
    const section: ColorSection = try .open(window, context, "Palette", "The color of everything drawn on the map. Its buttons, cards and tooltips follow the Panel Theme instead.");
    const palettes = comptime std.enums.values(Palette);
    const current: ?Palette = .matching(map_ref.get("colors"));
    // Custom is only listed while it's what shows, as picking it would change nothing.
    const option_count = palettes.len + @intFromBool(current == null);
    const option_labels = try context.arena().alloc([]const u8, option_count);
    const values = try context.arena().alloc(?Palette, option_count);
    for (palettes, option_labels[0..palettes.len], values[0..palettes.len]) |palette, *label, *value| {
        label.* = paletteLabel(palette);
        value.* = palette;
    }
    if (current == null) {
        option_labels[palettes.len] = lang.text("Custom");
        values[palettes.len] = null;
    }
    const selected_index: u32 = @intCast(std.mem.findScalar(?Palette, values, current).?);

    const row = try window.widgets.openBinding(context, .str("knots.map_palette"), "Palette");
    const box_key: ui.Key = .str("knots.map_palette.box");
    window.bind.claimRowClickForSelect(context, box_key);
    widgets.syncSelect(context, box_key, selected_index);
    const response = try context.interact(SelectInput(?Palette){
        .key = box_key,
        .labels = option_labels,
        .values = values,
        .initial_selected = selected_index,
        .style = try widgets.rowSelect(context, option_labels),
        .parts = .{ .popup = &style.select_popup },
    });
    try window.widgets.nameSelect(context, box_key, option_labels[selected_index]);
    if (response.selected) |selected| if (selected.value) |palette| map_ref.set("colors", palette.colors());
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Fills in every color below. Red-Green suits deuteranopia and protanopia, and Blue-Yellow tritanopia.");
    try window.widgets.hintText(context, .src(@src()), "Alliance logos, NPC factions and your characters keep their own colors.");
    if (panel_settings.themeOf(window).replaces_defaults) try window.widgets.hintText(context, .src(@src()), "With the EVE Theme, the map's gray and white parts take EVE's shades until you change them here.");
    try section.close(context);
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

fn base(window: *Window, context: *ui.Frame, map_ref: MapRef) !void {
    const ref = map_ref.child("colors");
    const section: ColorSection = try .open(window, context, "Background & Names", "What the map is drawn on, and the names on it.");
    try color(window, context, ref, "background_color", "Background", "Also the dark edge around names, markers and lines.");
    try color(window, context, ref, "grid_dot_color", "Grid Dots", "The faint dots behind the map.");
    try color(window, context, ref, "system_name_color", "System Names", "Systems with nothing happening in them, and region names on the New Eden map.");
    try color(window, context, ref, "highlighted_name_color", "Highlighted System Names", "Systems under the mouse, with a client or intel in them, or in jump range.");
    try color(window, context, ref, "selected_name_color", "Selected System Name", "The system you clicked.");
    try color(window, context, ref, "region_name_color", "Region Names", "The large names behind a region's systems.");
    try window.bind.optionalColor(context, map_ref, "active_client_color", "Active Client", window.session.profile().target.accent_color);
    map_preview.lightColorRow(window, context, map_ref, "active_client_color", .active_client_color);
    try window.widgets.hintText(context, .src(@src()), "Marks the client you're in.");
    try color(window, context, ref, "client_color", "Clients Without a Color", "Clients whose character has no color of its own.");
    try section.close(context);
}

fn selection(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    const section: ColorSection = try .open(window, context, "Selection", "The system or region you clicked, and the one under the mouse.");
    try color(window, context, ref, "selection_ring_color", "Selection Ring", "The ring around the selected system or region, and the one under the mouse.");
    try color(window, context, ref, "selected_system_color", "Selection Disc", "The disc behind the system you clicked.");
    try color(window, context, ref, "highlighted_gate_color", "Highlighted Gates", "Gates of the selected system and the one under the mouse.");
    try color(window, context, ref, "ping_color", "Locate Ripple", "Points out a system you pick from the search or a list.");
    try section.close(context);
}

fn gates(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    const section: ColorSection = try .open(window, context, "Gates", "The lines between systems, and between regions.");
    try color(window, context, ref, "local_gate_color", "Within a Constellation", "Also the lines between regions on the New Eden map.");
    try color(window, context, ref, "constellation_gate_color", "Between Constellations", "Gates to another constellation in the same region.");
    try color(window, context, ref, "region_gate_color", "Between Regions", "Gates leading out of a region, and the names beside them.");
    try color(window, context, ref, "region_divider_color", "Region Dividers", "The lines Region Dividers draws between regions shown together.");
    try color(window, context, ref, "ansiblex_color", "Ansiblex Gates", "The arcs between your Eve Stars account's gates.");
    try color(window, context, ref, "wormhole_color", "Thera & Turnur", "The dashed lines marking a wormhole to either, and the ring around Turnur.");
    try section.close(context);
}

fn security(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    const section: ColorSection = try .open(window, context, "Security", "System markers while the map shows Security, and security levels in its tooltips and cards.");
    try colorRow(window, context, ref, "security10_color", "Security 1.0");
    try colorRow(window, context, ref, "security09_color", "Security 0.9");
    try colorRow(window, context, ref, "security08_color", "Security 0.8");
    try colorRow(window, context, ref, "security07_color", "Security 0.7");
    try colorRow(window, context, ref, "security06_color", "Security 0.6");
    try colorRow(window, context, ref, "security05_color", "Security 0.5");
    try colorRow(window, context, ref, "security04_color", "Security 0.4");
    try colorRow(window, context, ref, "security03_color", "Security 0.3");
    try colorRow(window, context, ref, "security02_color", "Security 0.2");
    try colorRow(window, context, ref, "security01_color", "Security 0.1");
    try colorRow(window, context, ref, "security00_color", "Security 0.0");
    try color(window, context, ref, "deepest_null_color", "Security -1.0", "Levels between 0.0 and -1.0 blend from one color to the other.");
    try section.close(context);
}

fn activity(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    const section: ColorSection = try .open(window, context, "Activity", "System markers while the map shows kills or jumps. Levels in between blend the two colors.");
    try color(window, context, ref, "quiet_color", "No Activity", "Also systems nobody holds, and those with no figures yet.");
    try color(window, context, ref, "low_activity_color", "Low Activity", "The fewest kills or jumps on the map.");
    try color(window, context, ref, "high_activity_color", "High Activity", "The most kills or jumps on the map.");
    try color(window, context, ref, "small_drop_color", "Small Drop in NPC Kills", "Slightly fewer NPC kills than the hour before.");
    try color(window, context, ref, "large_drop_color", "Large Drop in NPC Kills", "The biggest fall in NPC kills since the hour before.");
    try section.close(context);
}

fn sovereignty(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    const section: ColorSection = try .open(window, context, "Sovereignty", "System markers while the map shows Sov, or ADM after a second click on Sov.");
    const row = try window.widgets.openWrappingBinding(context, .src(@src()), "Alliances Without a Logo Color");
    inline for (ALLIANCE_FIELDS, 1..) |field, position| {
        window.widgets.useRowPart(try context.arena().print("{d}", .{position}));
        try window.bind.rgbBox(context, ref, field);
    }
    try row.close(context);
    inline for (ALLIANCE_FIELDS) |field| map_preview.lightColorRow(window, context, ref, field, .alliance_colors);
    try window.widgets.hintText(context, .src(@src()), "Alliances normally take a color from their logo, or one picked for them if they have none. Those with a gray logo take these in order, the largest on the map first.");
    try color(window, context, ref, "other_holder_color", "Other Holders", "Alliances left over once those ten colors are used.");
    try color(window, context, ref, "low_adm_color", "Low ADM", "The weakest sov hubs, at ADM 1.0. Levels in between blend the two colors.");
    try color(window, context, ref, "high_adm_color", "High ADM", "The strongest sov hubs, at ADM 6.0.");
    try section.close(context);
}

fn layers(window: *Window, context: *ui.Frame, ref: ColorsRef) !void {
    const section: ColorSection = try .open(window, context, "Layers", "Storms, events, intel, routes and jump range, drawn over the systems.");
    try color(window, context, ref, "electric_storm_color", "Electric Storms", "The area an electric storm covers.");
    try color(window, context, ref, "exotic_storm_color", "Exotic Storms", "The area an exotic storm covers.");
    try color(window, context, ref, "gamma_storm_color", "Gamma Storms", "The area a gamma storm covers.");
    try color(window, context, ref, "plasma_storm_color", "Plasma Storms", "The area a plasma storm covers.");
    try color(window, context, ref, "incursion_color", "Incursions", "The systems an incursion infests.");
    try color(window, context, ref, "sov_timer_color", "Sov Timers", "The square on a contested system, its countdown and its constellation's zone.");
    try color(window, context, ref, "kill_color", "Kills", "The ripple and fading mark of a kill from zKillboard.");
    try color(window, context, ref, "intel_color", "Intel", "The circle on a system named in an intel channel.");
    try color(window, context, ref, "clear_intel_color", "Cleared Systems", "The same circle once someone calls the system clear.");
    try color(window, context, ref, "route_color", "Planned Routes", "The line under the gates of a route planned with Eve Stars.");
    try color(window, context, ref, "avoided_color", "Avoided Systems", "The cross on systems your routes avoid.");
    try color(window, context, ref, "jump_range_color", "Jump Range", "Systems a ship can jump to, and the ring around the one it jumps from.");
    try color(window, context, ref, "out_of_range_color", "Out of Jump Range", "Systems the ship can't reach.");
    try section.close(context);
}

fn color(window: *Window, context: *ui.Frame, ref: ColorsRef, comptime field: []const u8, label: []const u8, hint: []const u8) !void {
    try colorRow(window, context, ref, field, label);
    try window.widgets.hintText(context, .str("knots.map_color.hint:" ++ field), hint);
}

fn colorRow(window: *Window, context: *ui.Frame, ref: ColorsRef, comptime field: []const u8, label: []const u8) !void {
    try window.bind.rgb(context, ref, field, label);
    map_preview.lightColorRow(window, context, ref, field, .{ .color = @field(highlight.Color, field) });
}
