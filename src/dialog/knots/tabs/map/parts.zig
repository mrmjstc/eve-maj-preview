//! The parts of the Map tab's preview, and what each points out on it; main thread only.
const highlight = @import("../../../../panels/map/highlight.zig");
const look = @import("../../../../panels/map/look.zig");
const map_text = @import("../../../../panels/map/text.zig");
const widgets = @import("../../widgets.zig");
const preview_bench = @import("../preview_bench.zig");

const Focus = highlight.Focus;

const INITIAL_PICKER: Picker = .{ .part_key = .str("knots.map.part"), .selected = .window };
pub const GROUPS = [_]Picker.Group{
    .{ .heading = "MAP", .parts = &.{ .window, .layout, .navigation, .background_names, .live_data } },
    .{ .heading = "SYSTEMS", .parts = &.{ .your_characters, .selection, .gates, .security, .activity, .sovereignty } },
    .{ .heading = "LAYERS", .parts = &.{ .storms, .incursions, .sov_timers, .wormholes, .ansiblex, .kills, .intel, .region_dividers } },
    .{ .heading = "ROUTES", .parts = &.{ .eve_stars, .routes, .jump_range } },
};

pub const Picker = preview_bench.Picker(Part);

pub const Part = enum {
    window,
    layout,
    navigation,
    background_names,
    live_data,
    your_characters,
    selection,
    gates,
    security,
    activity,
    sovereignty,
    storms,
    incursions,
    sov_timers,
    wormholes,
    ansiblex,
    kills,
    intel,
    region_dividers,
    eve_stars,
    routes,
    jump_range,

    /// Null for what isn't one of the map's layers.
    pub fn layer(self: Part) ?look.Layer {
        return switch (self) {
            .window, .layout, .navigation, .background_names, .live_data, .your_characters, .selection, .gates, .security, .activity, .sovereignty, .eve_stars, .routes, .jump_range => null,
            inline else => |known| @field(look.Layer, @tagName(known)),
        };
    }

    /// What the part is on the map; null for one that's nowhere in particular.
    pub fn focus(self: Part) ?Focus {
        return switch (self) {
            .window, .layout, .navigation => null,
            .background_names => .system_names,
            .live_data => .live_data,
            .your_characters => .active_client_color,
            .selection => .selection,
            .gates => .gates,
            .security => .security,
            .activity => .activity,
            .sovereignty => .alliance_colors,
            .eve_stars, .routes => .{ .color = .route_color },
            .jump_range => .{ .color = .jump_range_color },
            .storms, .incursions, .sov_timers, .wormholes, .ansiblex, .kills, .intel, .region_dividers => .{ .layer = self.layer().? },
        };
    }

    /// English.
    pub fn label(self: Part) []const u8 {
        return switch (self) {
            .window => "Window",
            .layout => "Layout",
            .navigation => "Navigation",
            .background_names => "Background & Names",
            .live_data => "Live Data",
            .your_characters => "Your Characters",
            .selection => "Selection",
            .gates => "Gates",
            .security => "Security",
            .activity => "Activity",
            .sovereignty => "Sovereignty",
            .eve_stars => "Eve Stars",
            .routes => "Routes",
            .jump_range => "Jump Range",
            // As the map's own Layers menu has them.
            .storms, .incursions, .sov_timers, .wormholes, .ansiblex, .kills, .intel, .region_dividers => map_text.layerLabel(self.layer().?),
        };
    }

    /// English.
    pub fn description(self: Part) []const u8 {
        return switch (self) {
            .window => "The panel itself: its look, size and when it hides.",
            .layout => "How regions are placed, and their systems' names.",
            .navigation => "Which regions the map opens by itself, and how you leave them.",
            .background_names => "What the map is drawn on, and the names on it.",
            .live_data => "Kills, jumps, sovereignty and events, fetched while the map shows.",
            .your_characters => "The pins that show where they are.",
            .selection => "The system or region you clicked, and the one under the mouse.",
            .gates => "The lines between systems, and between regions.",
            .security => "System markers while the map shows Security.",
            .activity => "System markers while the map shows kills or jumps. Levels in between blend the two colors.",
            .sovereignty => "System markers while the map shows Sov, or ADM after a second click on Sov.",
            .storms => "Marks metaliminal storms and how far they spread.",
            .incursions => "Marks the systems each incursion infests and where it stages.",
            .sov_timers => "Squares each system with a sovereignty campaign, with a countdown to its start, then the defender's score once it runs.",
            .wormholes => "Marks each system with a wormhole to Thera or Turnur. Hover the mark for its signatures.",
            .ansiblex => "Draws the gates your Eve Stars characters can jump, as arcs.",
            .kills => "Follows zKillboard's live feed while the map shows. Each kill ripples out and leaves a fading mark.",
            .intel => "Highlights systems named in your intel channels.",
            .region_dividers => "Draws a smooth line between regions shown together, as far from their systems as possible.",
            .eve_stars => "Plans routes and sets destinations in your game clients through evestars.net. The same in every profile.",
            .routes => "How Eve Stars plans the routes you send. The map's right-click menu can change these too.",
            .jump_range => "Where a ship can jump from a system.",
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: Picker = INITIAL_PICKER,
};

/// Where a link to the part's settings leads.
pub fn placeOf(part: Part) widgets.Place {
    return .{ .page = .map, .section = INITIAL_PICKER.sectionOf(part) };
}
