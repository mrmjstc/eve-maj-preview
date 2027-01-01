//! Client List, History Panel, Map Panel and Intel Panel settings, each its own profile section.
const std = @import("std");
const types = @import("types.zig");
const activity = @import("activity.zig");
const map_colors = @import("map_colors.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

const MapColors = map_colors.MapColors;

const SCREEN_POSITION = ranges_mod.SCREEN_POSITION;
const MERGE_WINDOW_SEC = .{ 1, 300 };

pub const ListView = struct {
    x: i32 = 10,
    y: i32 = 10,
    order: types.ListViewOrder = .configured_characters,
    /// Folded to its header by the header's chevron.
    collapsed: bool = false,
    /// Rows under a heading per system, from the panel's menu.
    group_by_system: bool = false,
    /// Its header no longer drags it.
    lock_position: bool = false,
    remember_position: bool = true,
    always_on_top: bool = true,
    opacity: u8 = 255,
    columns: u32 = 1,
    column_width: i32 = 230,
    font_name: []const u8 = types.DEFAULT_FONT,
    font_size: i32 = types.DEFAULT_FONT_SIZE,
    font_weight: types.FontWeight = .regular,
    indicator_style: types.ListIndicatorStyle = .dot,
    show_system_name: bool = true,
    /// Beside each system's name, in EVE's security colours.
    show_system_security: bool = false,
    system_name_color: u32 = 0xFF8B8F96,
    use_unique_system_colors: bool = false,
    use_unique_character_name_colors: bool = false,
    /// The active client's dot, row tint and name; null follows accent_color, see Config.listActiveColor.
    active_color: ?u32 = null,
    use_unique_active_colors: bool = true,
    show_notifications: bool = true,
    /// A notification type without a text colour of its own uses this.
    notification_color: u32 = 0xFFFFFFFF,
    /// Behind a notification for a type without a chip colour of its own; null for a shade of its border colour.
    notification_chip_color: ?u32 = null,
    show_incoming_dps: bool = false,
    show_incoming_prefix: bool = true,
    incoming_dps_color: u32 = activity.INCOMING_COLOR,
    show_outgoing_dps: bool = false,
    show_outgoing_prefix: bool = true,
    outgoing_dps_color: u32 = activity.OUTGOING_COLOR,
    dps_window_seconds: u32 = 60,
    dps_update_interval_ms: u32 = 1000,
    show_mining_rate: bool = false,
    show_mining_prefix: bool = true,
    /// Its period is mining_m3_rate_unit or mining_isk_rate_unit.
    mining_measure: activity.MiningMeasure = .volume,
    mining_m3_rate_unit: activity.RateUnit = .hour,
    mining_isk_rate_unit: activity.RateUnit = .hour,
    /// A ▲, = or ▼ after the mining rate, for where it's heading.
    show_mining_trend: bool = true,
    mining_rate_color: u32 = activity.MINING_COLOR,
    mining_window_seconds: u32 = 60,
    mining_update_interval_ms: u32 = 1000,
    show_bounty_rate: bool = false,
    show_bounty_prefix: bool = true,
    bounty_rate_color: u32 = activity.BOUNTY_COLOR,
    bounty_isk_rate_unit: activity.RateUnit = .hour,
    bounty_window_seconds: u32 = 1200,
    bounty_update_interval_ms: u32 = 1000,
    /// A line under the rows adding up their shown rates.
    show_totals: bool = false,
    hide_when_one_client: bool = false,
    hide_when_no_eve_focus: bool = false,
    hide_debounce_ms: u32 = 500,

    pub const ranges = .{
        .x = SCREEN_POSITION,
        .y = SCREEN_POSITION,
        .columns = .{ 1, 6 },
        .column_width = .{ 120, 500 },
        .font_size = ranges_mod.FONT_SIZE,
        .opacity = ranges_mod.OPACITY,
        .dps_window_seconds = activity.Combat.ranges.window_seconds,
        .dps_update_interval_ms = activity.Combat.ranges.update_interval_ms,
        .mining_window_seconds = activity.Mining.ranges.window_seconds,
        .mining_update_interval_ms = activity.Mining.ranges.update_interval_ms,
        .bounty_window_seconds = activity.Bounty.ranges.window_seconds,
        .bounty_update_interval_ms = activity.Bounty.ranges.update_interval_ms,
        .hide_debounce_ms = ranges_mod.HIDE_DEBOUNCE_MS,
    };
    pub const zero_means_default = .{ "dps_window_seconds", "mining_window_seconds", "bounty_window_seconds" };

    pub fn validate(self: *ListView) void {
        ranges_mod.clamp(ListView, self);
    }

    pub const Wire = wire.Wire(ListView);
};

/// The panel listing recent notifications.
pub const HistoryPanel = struct {
    show: bool = false,
    /// Hidden by the tray, a hotkey or its menu, with show left on, until the user next asks for it.
    hidden: bool = false,
    x: i32 = 10,
    y: i32 = 250,
    width: i32 = 300,
    height: i32 = 400,
    /// Folded to its header by the header's chevron.
    collapsed: bool = false,
    /// Its header no longer drags it.
    lock_position: bool = false,
    remember_position: bool = true,
    always_on_top: bool = true,
    hide_when_no_characters: bool = true,
    hide_when_one_client: bool = false,
    hide_when_no_eve_focus: bool = false,
    hide_debounce_ms: u32 = 500,
    opacity: u8 = 255,
    /// The mouse goes to whatever is beneath it, unless the panels' click-through is paused.
    click_through: bool = false,
    font_name: []const u8 = types.DEFAULT_FONT,
    font_size: i32 = types.DEFAULT_FONT_SIZE,
    font_weight: types.FontWeight = .regular,
    max_rows: i32 = 15,
    show_timestamp: bool = false,
    merge_enabled: bool = false,
    merge_window_sec: i32 = 10,
    show_category_filters: bool = true,
    show_fleet: bool = true,
    show_mining: bool = true,
    show_combat: bool = true,
    show_navigation: bool = true,
    show_chat: bool = true,
    show_general: bool = true,

    pub const max_rows_range = .{ 1, 30 };

    pub const ranges = .{
        .x = SCREEN_POSITION,
        .y = SCREEN_POSITION,
        .width = .{ 100, ranges_mod.MAX_WINDOW_WIDTH },
        .height = .{ 60, ranges_mod.MAX_WINDOW_HEIGHT },
        .max_rows = max_rows_range,
        .merge_window_sec = MERGE_WINDOW_SEC,
        .font_size = ranges_mod.FONT_SIZE,
        .opacity = ranges_mod.OPACITY,
        .hide_debounce_ms = ranges_mod.HIDE_DEBOUNCE_MS,
    };

    pub fn validate(self: *HistoryPanel) void {
        ranges_mod.clamp(HistoryPanel, self);
    }

    pub const Wire = wire.Wire(HistoryPanel);
};

pub const MapPanel = struct {
    show: bool = false,
    /// Hidden by its window's X, the tray or a hotkey, with show left on, until the user next asks for the map.
    hidden: bool = false,
    x: i32 = 330,
    y: i32 = 60,
    width: i32 = 760,
    height: i32 = 600,
    /// Keeps the map's window above others, game clients included.
    always_on_top: bool = true,
    /// With always_on_top, keeps the map over the thumbnails and the other panels too; Windows only.
    above_overlays: bool = true,
    /// Its title bar no longer drags it.
    lock_position: bool = false,
    remember_position: bool = true,
    hide_when_no_characters: bool = false,
    hide_when_one_client: bool = false,
    hide_when_no_eve_focus: bool = false,
    hide_debounce_ms: u32 = 500,
    opacity: u8 = 255,
    /// The mouse goes to whatever is beneath it, unless the panels' click-through is paused.
    click_through: bool = false,
    /// While click-through: draws only what's on the map, with no background, buttons or cards.
    map_only: bool = false,
    /// For the names on the map; its cards, buttons and tooltips take their font from Config.panel_theme.
    font_name: []const u8 = types.DEFAULT_FONT,
    font_size: i32 = types.DEFAULT_FONT_SIZE,
    font_weight: types.FontWeight = .bold,
    /// The first region shown, by CCP's ID, which outlasts a map update; The Forge by default.
    region_id: u32 = default_region_id,
    /// A second region shown beside region_id, by CCP's ID; 0 for none.
    extra_region_id1: u32 = 0,
    /// A third region shown, by CCP's ID; 0 for none.
    extra_region_id2: u32 = 0,
    /// A fourth region shown, by CCP's ID; 0 for none.
    extra_region_id3: u32 = 0,
    /// Fits regions shown together into each other's empty space; off keeps them well apart.
    compact_maps: bool = true,
    /// Spreads the systems of regions shown together over the whole map, in place of compact_maps.
    spread_systems: bool = false,
    /// Draws a line between the regions shown together, clear of their systems.
    show_region_dividers: bool = true,
    /// Also shows the systems up to this many jumps past the regions shown, beside the gates leading to them; 0 for none.
    border_jumps: i32 = 0,
    /// Opens the active client's region whenever it leaves those shown.
    follow_active: bool = true,
    /// Scrolling out past the fit opens New Eden; the map's title and zoom-out button open it even with this off.
    wheel_opens_new_eden: bool = true,
    metric: types.MapMetric = .security,
    /// Eve Stars sums the longer spans; without a token the map shows ESI's last hour whatever this holds.
    traffic_span: types.TrafficSpan = .hour,
    /// Asks ESI and EVE-Scout, and with a token Eve Stars, for the map's figures while the panel shows.
    live_stats: bool = true,
    /// Off only hides them; live_stats is what fetches them.
    show_storms: bool = true,
    /// Off only hides them; live_stats is what fetches them.
    show_incursions: bool = true,
    /// Off only hides them; live_stats is what fetches them.
    show_sov_timers: bool = true,
    /// Thera's and Turnur's connections; off only hides them, and live_stats is what fetches them.
    show_wormholes: bool = true,
    /// The Eve Stars account's Ansiblex gates; fetched only while shown, with a token.
    show_ansiblex: bool = true,
    /// zKillboard's live kills, followed only while shown.
    show_kills: bool = true,
    /// How long a kill stays on the map and in the Kills list.
    kill_lifetime_min: i32 = 30,
    /// Off only hides the pins, so turning it back on shows those still live.
    show_intel: bool = true,
    /// The card with the Intel and Kills tabs; folded to its header at first, so the map starts clear.
    intel_collapsed: bool = true,
    /// Thera's and Turnur's card; folded at first, as its list is long.
    wormholes_collapsed: bool = true,
    /// Folded at first, so the map starts clear.
    sov_timers_collapsed: bool = true,
    /// Open at first, as its systems are the user's own picks.
    pinned_collapsed: bool = false,
    /// Open at first, as the map's colours mean little without it.
    legend_collapsed: bool = false,
    route_preference: types.RoutePreference = .shorter,
    /// Plans routes through the Eve Stars account's Ansiblex gates.
    route_ansiblex: bool = false,
    /// Sets every system on a route as a waypoint, so the game's autopilot settings can't change the way it flies.
    route_every_waypoint: bool = false,
    /// With route_ansiblex: refuses gates landing within 5 ly of their alliance's capital.
    route_avoid_zone1: bool = false,
    /// With route_ansiblex: refuses gates landing 5 to 10 ly from their alliance's capital.
    route_avoid_zone2: bool = false,
    /// With route_ansiblex: refuses gates landing 10 to 15 ly from their alliance's capital.
    route_avoid_zone3: bool = false,
    /// With route_ansiblex: refuses gates landing 15 to 20 ly from their alliance's capital.
    route_avoid_zone4: bool = false,
    /// With route_ansiblex: refuses gates landing over 20 ly from their alliance's capital.
    route_avoid_zone5: bool = false,
    /// The Pinned card's systems, by CCP's ID, in the order pinned.
    pinned_system_ids: std.ArrayList(u32) = .empty,
    /// Systems opened to show what lies past them, up to max_border_jumps from the region they border, while it shows; by CCP's ID, oldest first.
    peered_system_ids: std.ArrayList(u32) = .empty,
    /// Null follows accent_color, see Config.mapActiveColor; outside `colors`, whose palettes would replace it.
    active_client_color: ?u32 = null,
    /// What the map is drawn in; its cards and buttons take their colours from Config.panel_theme.
    colors: MapColors = .{},

    /// The Forge.
    pub const default_region_id = 10000002;
    /// The most the Pinned card lists.
    pub const max_pinned_systems = 32;
    /// Equals map/layout.zig's MAX_BORDER_JUMPS, which a comptime check in the map's window enforces.
    pub const max_border_jumps = 5;
    /// Equals map/layout.zig's MAX_PEERED, which a comptime check in the map's window enforces.
    pub const max_peered_systems = 32;
    /// Also the narrowest the map's window can be dragged; wide enough for the bars along its bottom to clear the zoom controls.
    pub const min_width = 520;
    /// Also the shortest the map's window can be dragged; tall enough for the Intel card's minimum rows to clear the map controls.
    pub const min_height = 374;

    pub const ranges = .{
        .x = SCREEN_POSITION,
        .y = SCREEN_POSITION,
        .width = .{ min_width, ranges_mod.MAX_WINDOW_WIDTH },
        .height = .{ min_height, ranges_mod.MAX_WINDOW_HEIGHT },
        .font_size = ranges_mod.FONT_SIZE,
        .opacity = ranges_mod.OPACITY,
        .kill_lifetime_min = .{ 1, 120 },
        .border_jumps = .{ 0, max_border_jumps },
        .hide_debounce_ms = ranges_mod.HIDE_DEBOUNCE_MS,
    };

    pub fn validate(self: *MapPanel) void {
        ranges_mod.clamp(MapPanel, self);
    }

    pub fn killLifetimeSeconds(self: *const MapPanel) i64 {
        return @as(i64, @max(1, self.kill_lifetime_min)) * std.time.s_per_min;
    }

    /// route_avoid_zone1 to 5, nearest the capital first.
    pub fn avoidedZones(self: *const MapPanel) [5]bool {
        return .{ self.route_avoid_zone1, self.route_avoid_zone2, self.route_avoid_zone3, self.route_avoid_zone4, self.route_avoid_zone5 };
    }

    pub const Wire = wire.Wire(MapPanel);
};

pub const IntelPanel = struct {
    show: bool = false,
    /// Hidden by the tray, a hotkey or its menu, with show left on, until the user next asks for it.
    hidden: bool = false,
    /// Draws it as a card inside the Map Panel, which then decides its size, position and when it shows.
    attached: bool = true,
    x: i32 = 1100,
    y: i32 = 60,
    width: i32 = 340,
    /// While detached.
    height: i32 = 400,
    /// Folded to its header by the header's chevron, while detached.
    collapsed: bool = false,
    /// Its header no longer drags it, while detached.
    lock_position: bool = false,
    remember_position: bool = true,
    /// While detached; inside the map it follows map_panel.always_on_top.
    always_on_top: bool = true,
    hide_when_no_characters: bool = false,
    hide_when_one_client: bool = false,
    hide_when_no_eve_focus: bool = false,
    hide_debounce_ms: u32 = 500,
    opacity: u8 = 255,
    /// While detached: the mouse goes to whatever is beneath it, unless the panels' click-through is paused.
    click_through: bool = false,
    /// While detached; the map's Intel card takes its font from Config.panel_theme.
    font_name: []const u8 = types.DEFAULT_FONT,
    font_size: i32 = types.DEFAULT_FONT_SIZE,
    font_weight: types.FontWeight = .regular,
    show_timestamp: bool = false,
    merge_enabled: bool = false,
    merge_window_sec: i32 = 10,
    /// Rows under a heading per distance, nearest first, in the panel and the map's Intel card.
    group_by_jumps: bool = true,
    /// Draws each row's system in its name colour, whatever the chat rule's color_system_name says.
    color_system_names: bool = true,
    /// Asks ESI which names linked in its reports are pilots, for their rows' menus.
    look_up_pilots: bool = false,
    /// Shows a row's system on the map, as if hovered there, while the pointer rests on the row.
    peek_on_hover: bool = true,
    /// Set by the range filter over the rows.
    range: types.IntelRange = .all,
    /// Silences intel alerts' sounds and speech, from the header's speaker.
    mute_sounds: bool = false,

    pub const ranges = .{
        .x = SCREEN_POSITION,
        .y = SCREEN_POSITION,
        .width = .{ 160, ranges_mod.MAX_WINDOW_WIDTH },
        .height = .{ 120, ranges_mod.MAX_WINDOW_HEIGHT },
        .merge_window_sec = MERGE_WINDOW_SEC,
        .font_size = ranges_mod.FONT_SIZE,
        .hide_debounce_ms = ranges_mod.HIDE_DEBOUNCE_MS,
        .opacity = ranges_mod.OPACITY,
    };

    pub fn validate(self: *IntelPanel) void {
        ranges_mod.clamp(IntelPanel, self);
    }

    pub const Wire = wire.Wire(IntelPanel);
};

const testing = std.testing;

test "every panel section's defaults sit inside its ranges" {
    inline for (.{ ListView, HistoryPanel, MapPanel, IntelPanel }) |Section| {
        var section: Section = .{};
        section.validate();
        try testing.expectEqualDeep(Section{}, section);
    }
}

test "a panel several monitors from the primary keeps its place" {
    inline for (.{ ListView, HistoryPanel, MapPanel, IntelPanel }) |Section| {
        var section: Section = .{ .x = -11_000, .y = 9_000 };
        section.validate();
        try testing.expectEqual(-11_000, section.x);
        try testing.expectEqual(9_000, section.y);
    }
}
