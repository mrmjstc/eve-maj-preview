//! A system's right-click menu: its rows and submenus, and what pressing each asks for; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const types = @import("../config/types.zig");
const map_colors = @import("../config/map_colors.zig");
const glyphs = @import("glyphs.zig");
const list_look = @import("list_look.zig");
const popup_look = @import("popup_look.zig");
const popup_menu = @import("popup_menu.zig");
const universe = @import("../map/universe.zig");
const jump_range = @import("../map/jump_range.zig");
const jump_tree = @import("../map/jump_tree.zig");
const evestars = @import("../map/evestars.zig");
const constellation_split = @import("../map/constellation_split.zig");
const linked_names_mod = @import("../map/linked_names.zig");
const pilots_mod = @import("../map/pilots.zig");
const system_links = @import("../map/system_links.zig");
const security = @import("../map/security.zig");
const fixed_text = @import("../util/fixed_text.zig");
const name_book_mod = @import("../clients/name_book.zig");

const MapColors = map_colors.MapColors;
const FixedText = fixed_text.FixedText;
const NameBook = name_book_mod.NameBook;
const PopupRow = popup_look.PopupRow;
const RoutePreference = types.RoutePreference;
const SystemIndex = universe.SystemIndex;
const Targets = evestars.Targets;

/// The destination submenu's rows: the route's heading and settings, then the sending heading, "All", each group, and "Individual" for the characters.
const ROUTE_HEADING_ROW = 0;
const PREFERENCE_ROW = 1;
const ANSIBLEX_ROW = 2;
const ZONES_ROW = 3;
const WAYPOINTS_ROW = 4;
const SEND_HEADING_ROW = 5;
const ALL_ROW = 6;
pub const MAX_ROWS = ALL_ROW + 1 + evestars.MAX_TARGETS;
/// The spread submenu's rows: the constellation, "All", then each group.
const SPREAD_HEADING_ROW = 0;
const SPREAD_ALL_ROW = 1;
/// Each Ansiblex zone's distance from the alliance's capital, zone 1 first.
const ZONE_DISTANCES = [evestars.ANSIBLEX_ZONE_COUNT][]const u8{ "<5 ly", "5–10 ly", "10–15 ly", "15–20 ly", "20+ ly" };

/// The main list's rows, in the order they show.
const Row = enum { heading, pilots, set_destination, spread_constellation, show_route, show_on_map, open_site, jump_range, range_view, jump_tree, pin_system, avoid_system, copy_name };

/// The main rows a context shows.
const ShownRows = struct {
    /// Only the first `count` are set.
    items: [std.enums.values(Row).len]Row = undefined,
    count: usize = 0,

    fn init(context: Context) ShownRows {
        var rows: ShownRows = .{};
        for (std.enums.values(Row)) |row| {
            if (!isRowShown(context, row)) continue;
            rows.items[rows.count] = row;
            rows.count += 1;
        }
        return rows;
    }

    fn slice(self: *const ShownRows) []const Row {
        return self.items[0..self.count];
    }

    /// Null while `row` isn't shown.
    fn indexOf(self: *const ShownRows, row: Row) ?usize {
        return std.mem.findScalar(Row, self.slice(), row);
    }
};

/// A menu row's submenu.
pub const Branch = enum { pilots, destination, spread, sites, jump_range, range_view, jump_tree };

/// The list beside a destination submenu row: the characters beside "Individual", or the zones beside "Avoid Zones".
pub const Nested = enum { characters, zones };

/// One of the menu's lists: its own rows, a row's submenu, or the list beside one of the submenu's rows.
pub const Level = union(enum) { main, branch: Branch, nested: Nested };

/// Every set of lists the menu can have open, for a window that has to hold them all.
pub const OPENINGS = [_]struct { branch: ?Branch, nested: ?Nested = null }{
    .{ .branch = null },
    .{ .branch = .pilots },
    .{ .branch = .destination, .nested = .characters },
    .{ .branch = .destination, .nested = .zones },
    .{ .branch = .spread },
    .{ .branch = .sites },
    .{ .branch = .jump_range },
    .{ .branch = .range_view },
    .{ .branch = .jump_tree },
};

/// Whose menu it is, as the Map Panel's does more.
pub const Panel = enum { map, intel };

/// Room for every list the menu can have open.
pub const RowBuffers = struct {
    main: [MAX_ROWS]PopupRow = undefined,
    submenu: [MAX_ROWS]PopupRow = undefined,
    nested: [MAX_ROWS]PopupRow = undefined,
};

/// What the rows show and do, besides the menu itself.
pub const Context = struct {
    panel: Panel = .map,
    /// The Map Panel is on, so the Intel Panel's menu can show the system there.
    is_map_on: bool = false,
    /// Colours the heading's security; borrowed for one call.
    colors: *const MapColors = &security.EVE_COLORS,
    has_eve_stars: bool,
    /// Borrowed for one call.
    targets: *const Targets,
    /// The menu's system shows a sov timer, which adds Spread Over Constellation.
    has_timer: bool = false,
    /// The characters are still being fetched.
    is_loading: bool = false,
    /// A jump range is showing, which adds "Off" to its submenu.
    has_reach: bool = false,
    /// Range View is open, which adds "Off" to its submenu.
    is_range_view: bool = false,
    /// Jump Tree is open, which adds "Off" to its submenu.
    is_jump_tree: bool = false,
    /// The pilots its report names, as far as ESI has answered; null for a menu without a row for them.
    pilots: ?pilots_mod.Found = null,
    /// ESI couldn't be asked about the names still unanswered.
    has_pilot_lookup_failed: bool = false,
    /// The menu's system is on the Pinned card.
    is_pinned: bool = false,
    /// How the menu's system stands on the account's avoid list.
    avoidance: evestars.Avoidance = .none,
    /// The constellation or region on the list that covers the menu's system; empty unless `avoidance` is .in_area.
    avoided_area: []const u8 = "",
    preference: RoutePreference = .shorter,
    uses_ansiblex: bool = false,
    /// Nearest the capital first.
    avoids_zone: [evestars.ANSIBLEX_ZONE_COUNT]bool = @splat(false),
    sets_every_waypoint: bool = false,
    /// While names are hidden, the account's characters show as their stand-ins.
    name_book: ?*const NameBook = null,

    /// One pilot is a row of its own, and none leaves that row saying why.
    fn hasPilotList(self: *const Context) bool {
        const found = if (self.pilots) |*pilots| pilots else return false;
        return found.count > 1;
    }
};

/// What only the panel showing the menu can do.
pub const PanelAction = union(enum) {
    show_route,
    show_on_map,
    toggle_pin,
    /// Null turns the range off.
    show_range: ?jump_range.Ship,
    /// Null closes Range View.
    open_range_view: ?jump_range.Ship,
    /// How many jumps out it goes; null closes Jump Tree.
    open_jump_tree: ?u8,
};

/// What pressing a row asks for.
pub const Action = union(enum) {
    none,
    panel: PanelAction,
    avoid_system,
    copy_name,
    /// By character ID, on zKillboard.
    open_pilot: u64,
    open_site: system_links.Site,
    cycle_preference,
    toggle_ansiblex,
    /// Into ZONE_DISTANCES.
    toggle_zone: usize,
    toggle_waypoints,
    send_to_all,
    /// Into Targets.slice().
    send: usize,
    spread_to_all,
    /// A group, into Targets.slice().
    spread: usize,

    /// The route's settings change in place, leaving the menu open for the send.
    pub fn closesMenu(self: Action) bool {
        return switch (self) {
            .none, .cycle_preference, .toggle_ansiblex, .toggle_zone, .toggle_waypoints => false,
            .panel, .avoid_system, .copy_name, .open_pilot, .open_site, .send_to_all, .send, .spread_to_all, .spread => true,
        };
    }
};

/// Opened by right-clicking a system.
pub const Menu = struct {
    system: SystemIndex,
    anchor: geometry.Point,
    /// Its report's, where any may be a pilot's; set once at opening, so the pilots' row never comes or goes under the pointer.
    linked_names: linked_names_mod.LinkedNames = .{},
    /// Null while no submenu is open.
    branch: ?Branch = null,
    /// Null while no list is open beside the destination submenu.
    nested: ?Nested = null,

    /// Opens the submenu of the row at `row_index`; the heading leaves what's open alone.
    pub fn followRow(self: *Menu, context: Context, row_index: usize) void {
        const rows: ShownRows = .init(context);
        if (row_index >= rows.count) return;
        switch (rows.items[row_index]) {
            .heading => {},
            .pilots => {
                self.branch = if (context.hasPilotList()) .pilots else null;
                self.nested = null;
            },
            .set_destination => self.branch = .destination,
            .spread_constellation => {
                self.branch = .spread;
                self.nested = null;
            },
            .open_site => {
                self.branch = .sites;
                self.nested = null;
            },
            .jump_range => {
                self.branch = .jump_range;
                self.nested = null;
            },
            .range_view => {
                self.branch = .range_view;
                self.nested = null;
            },
            .jump_tree => {
                self.branch = .jump_tree;
                self.nested = null;
            },
            .show_route, .show_on_map, .pin_system, .avoid_system, .copy_name => {
                self.branch = null;
                self.nested = null;
            },
        }
    }

    /// Opens the characters for "Individual" and the zones for "Avoid Zones", while Ansiblex gates are on; any other row closes them.
    pub fn followSubmenuRow(self: *Menu, context: Context, row_index: usize) void {
        const branch = self.branch orelse return;
        if (branch != .destination) return;
        self.nested = if (row_index == individualRow(context.targets))
            .characters
        else if (row_index == ZONES_ROW and context.uses_ansiblex)
            .zones
        else
            null;
    }

    pub fn pressRow(self: *Menu, context: Context, row_index: usize) Action {
        self.followRow(context, row_index);
        const rows: ShownRows = .init(context);
        if (row_index >= rows.count) return .none;
        return switch (rows.items[row_index]) {
            .heading, .set_destination, .spread_constellation, .open_site, .jump_range, .range_view, .jump_tree => .none,
            // Several are picked from their submenu.
            .pilots => if (context.hasPilotList()) .none else pilotAction(context, 0),
            .show_route => .{ .panel = .show_route },
            .show_on_map => .{ .panel = .show_on_map },
            .pin_system => .{ .panel = .toggle_pin },
            .avoid_system => .avoid_system,
            .copy_name => .copy_name,
        };
    }

    /// A row past a list that has since shrunk asks for nothing.
    pub fn pressSubmenuRow(self: *Menu, context: Context, row_index: usize) Action {
        self.followSubmenuRow(context, row_index);
        const branch = self.branch orelse return .none;
        return switch (branch) {
            .pilots => pilotAction(context, row_index),
            .destination => destinationAction(context.targets, row_index),
            .spread => spreadAction(context.targets, row_index),
            .sites => if (row_index < system_links.SITES.len) .{ .open_site = system_links.SITES[row_index] } else .none,
            .jump_range => {
                if (row_index >= rangeRowCount(context.has_reach)) return .none;
                return .{ .panel = .{ .show_range = shipAt(row_index) } };
            },
            .range_view => {
                if (row_index >= rangeRowCount(context.is_range_view)) return .none;
                return .{ .panel = .{ .open_range_view = shipAt(row_index) } };
            },
            .jump_tree => {
                if (row_index >= treeRowCount(context.is_jump_tree)) return .none;
                return .{ .panel = .{ .open_jump_tree = jumpsAt(row_index) } };
            },
        };
    }

    /// A row past a list that has since shrunk asks for nothing.
    pub fn pressNestedRow(self: *const Menu, targets: *const Targets, row_index: usize) Action {
        const nested = self.nested orelse return .none;
        return switch (nested) {
            .characters => pressCharacterRow(targets, row_index),
            .zones => if (row_index < ZONE_DISTANCES.len) .{ .toggle_zone = row_index } else .none,
        };
    }

    /// The submenu row the open nested list hangs off; null once the list it needs has gone.
    pub fn nestedParentRow(self: *const Menu, targets: *const Targets) ?usize {
        const nested = self.nested orelse return null;
        return switch (nested) {
            .characters => individualRow(targets),
            .zones => ZONES_ROW,
        };
    }

    /// The open lists, for PopupMenu to draw; `buffers` holds their rows.
    pub fn drawOptions(self: *const Menu, context: Context, hovered: ?popup_menu.Hit, check_color: u32, buffers: *RowBuffers) popup_menu.DrawOptions {
        var options: popup_menu.DrawOptions = .{
            .rows = self.fill(context, .main, &buffers.main),
            .check_color = check_color,
            .lit_row = self.litRow(context, hoveredIn(hovered, .main)),
        };
        if (self.shownBranch(context)) |branch| options.submenu = .{
            .rows = self.fill(context, .{ .branch = branch }, &buffers.submenu),
            .parent_index = branchRowIndex(context, branch),
            .lit_row = self.litSubmenuRow(context.targets, branch, hoveredIn(hovered, .submenu)),
        };
        if (self.nested) |nested| {
            // The submenu can lose its last character while the nested menu is open.
            if (self.nestedParentRow(context.targets)) |parent_index| options.nested = .{
                .rows = self.fill(context, .{ .nested = nested }, &buffers.nested),
                .parent_index = parent_index,
                .lit_row = hoveredIn(hovered, .nested),
            };
        }
        return options;
    }

    /// `buffer` holds what's returned.
    pub fn fill(self: *const Menu, context: Context, level: Level, buffer: *[MAX_ROWS]PopupRow) []const PopupRow {
        const row_count = rowCount(context, level);
        for (buffer[0..row_count], 0..) |*row, index| row.* = self.rowAt(context, level, index);
        return buffer[0..row_count];
    }

    /// The main row that's lit, if any: the hovered one past the heading, else the one an open submenu hangs off.
    pub fn litRow(self: *const Menu, context: Context, hovered_index: ?usize) ?usize {
        if (hovered_index) |index| {
            if (index > 0) return index;
        }
        const branch = self.shownBranch(context) orelse return null;
        return branchRowIndex(context, branch);
    }

    /// The row an open nested list hangs off stays lit while the cursor is in that list; "All" isn't lit with no one to send to.
    pub fn litSubmenuRow(self: *const Menu, targets: *const Targets, branch: Branch, hovered_index: ?usize) ?usize {
        const index = hovered_index orelse return self.nestedParentRow(targets);
        const all_row: ?usize = switch (branch) {
            .destination => ALL_ROW,
            .spread => SPREAD_ALL_ROW,
            .pilots, .sites, .jump_range, .range_view, .jump_tree => null,
        };
        if (index == all_row and targets.count == 0) return null;
        return index;
    }

    /// The open submenu, unless what it hung off has gone since, as its row does with the Eve Stars token.
    pub fn shownBranch(self: *const Menu, context: Context) ?Branch {
        const branch = self.branch orelse return null;
        if (branch == .pilots and !context.hasPilotList()) return null;
        return if (isRowShown(context, parentRow(branch))) branch else null;
    }

    pub fn hash(self: *const Menu, hasher: *std.hash.Wyhash) void {
        hasher.update(std.mem.asBytes(&self.system));
        hasher.update(std.mem.asBytes(&self.anchor.x));
        hasher.update(std.mem.asBytes(&self.anchor.y));
        if (self.branch) |branch| hasher.update(std.mem.asBytes(&branch));
        if (self.nested) |nested| hasher.update(std.mem.asBytes(&nested));
    }

    fn rowAt(self: *const Menu, context: Context, level: Level, index: usize) PopupRow {
        return switch (level) {
            .main => self.mainRow(context, index),
            .branch => |branch| branchRow(context, self.system, branch, index),
            .nested => |nested| switch (nested) {
                .characters => targetRow(&context.targets.slice()[context.targets.groupCount() + index], context.name_book),
                .zones => .{ .text = .print("Zone {d}", .{index + 1}), .value = .print("{s}", .{ZONE_DISTANCES[index]}), .is_checked = context.avoids_zone[index] },
            },
        };
    }

    fn mainRow(self: *const Menu, context: Context, index: usize) PopupRow {
        const rows: ShownRows = .init(context);
        return switch (rows.items[index]) {
            .heading => headingRow(context.colors, self.system),
            .pilots => pilotsRow(context),
            .set_destination => .{ .text = .print("Set Destination", .{}), .glyph = .set_destination, .has_submenu = true },
            .spread_constellation => .{ .text = .print("Spread Over Constellation", .{}), .glyph = .tiles, .has_submenu = true },
            .show_route => .{ .text = .print("Show Route", .{}), .glyph = .route },
            .show_on_map => .{ .text = .print("Show on Map", .{}), .glyph = .map },
            .open_site => .{ .text = .print("Open", .{}), .glyph = .open_window, .has_submenu = true },
            .jump_range => .{ .text = .print("Jump Range", .{}), .glyph = .jump_range, .has_submenu = true },
            .range_view => .{ .text = .print("Range View", .{}), .glyph = .range_view, .has_submenu = true },
            .jump_tree => .{ .text = .print("Jump Tree", .{}), .glyph = .jump_tree, .has_submenu = true },
            .pin_system => .{ .text = .print("{s}", .{if (context.is_pinned) "Unpin System" else "Pin System"}), .glyph = .pin },
            .avoid_system => .{ .text = avoidLabel(context.avoidance, context.avoided_area), .glyph = .avoid },
            .copy_name => .{ .text = .print("Copy System", .{}), .glyph = .copy },
        };
    }
};

/// What a click moves `preference` on to, round in the game's order.
pub fn nextPreference(preference: RoutePreference) RoutePreference {
    return switch (preference) {
        .shorter => .safer,
        .safer => .less_secure,
        .less_secure => .shorter,
    };
}

pub fn siteGlyph(site: system_links.Site) glyphs.Glyph {
    return switch (site) {
        .dotlan => .map,
        .zkillboard => .crosshair,
        .eve_stars => .star,
    };
}

/// The row under the pointer, if it's in `list`.
fn hoveredIn(hovered: ?popup_menu.Hit, comptime list: std.meta.Tag(popup_menu.Hit)) ?usize {
    const hit = hovered orelse return null;
    return if (hit == list) @field(hit, @tagName(list)) else null;
}

/// The main row `branch` hangs off.
fn parentRow(branch: Branch) Row {
    return switch (branch) {
        .pilots => .pilots,
        .destination => .set_destination,
        .spread => .spread_constellation,
        .sites => .open_site,
        .jump_range => .jump_range,
        .range_view => .range_view,
        .jump_tree => .jump_tree,
    };
}

/// The heading's for a branch whose row isn't shown.
fn branchRowIndex(context: Context, branch: Branch) usize {
    const rows: ShownRows = .init(context);
    return rows.indexOf(parentRow(branch)) orelse 0;
}

/// A row past the pilots found asks for nothing.
fn pilotAction(context: Context, index: usize) Action {
    const found = if (context.pilots) |*pilots| pilots.slice() else return .none;
    return if (index < found.len) .{ .open_pilot = found[index].id } else .none;
}

/// A character listed beside "Individual"; one past the list asks for nothing.
fn pressCharacterRow(targets: *const Targets, row_index: usize) Action {
    const group_count = targets.groupCount();
    if (row_index >= targets.count - group_count) return .none;
    return .{ .send = group_count + row_index };
}

/// Null with no characters to list.
fn individualRow(targets: *const Targets) ?usize {
    const group_count = targets.groupCount();
    return if (targets.count > group_count) ALL_ROW + 1 + group_count else null;
}

fn rowCount(context: Context, level: Level) usize {
    return switch (level) {
        .main => ShownRows.init(context).count,
        .branch => |branch| switch (branch) {
            .pilots => if (context.pilots) |pilots| pilots.count else 0,
            .destination => destinationRowCount(context.targets),
            .spread => SPREAD_ALL_ROW + 1 + context.targets.groupCount(),
            .sites => system_links.SITES.len,
            .jump_range => rangeRowCount(context.has_reach),
            .range_view => rangeRowCount(context.is_range_view),
            .jump_tree => treeRowCount(context.is_jump_tree),
        },
        .nested => |nested| switch (nested) {
            .characters => context.targets.count - context.targets.groupCount(),
            .zones => ZONE_DISTANCES.len,
        },
    };
}

/// With Eve Stars off or no token, nothing can be sent.
fn isRowShown(context: Context, row: Row) bool {
    const is_map = context.panel == .map;
    return switch (row) {
        .heading, .open_site, .copy_name => true,
        .pilots => context.pilots != null,
        .set_destination => context.has_eve_stars,
        .show_on_map => !is_map and context.is_map_on,
        .jump_range, .range_view, .jump_tree, .pin_system => is_map,
        .show_route, .avoid_system => is_map and context.has_eve_stars,
        .spread_constellation => is_map and context.has_eve_stars and context.has_timer,
    };
}

fn destinationAction(targets: *const Targets, row_index: usize) Action {
    switch (row_index) {
        ROUTE_HEADING_ROW, ZONES_ROW, SEND_HEADING_ROW => return .none,
        PREFERENCE_ROW => return .cycle_preference,
        ANSIBLEX_ROW => return .toggle_ansiblex,
        WAYPOINTS_ROW => return .toggle_waypoints,
        else => {},
    }
    const send_index = row_index - ALL_ROW;
    if (targets.count == 0 or send_index > targets.groupCount()) return .none;
    return if (send_index == 0) .send_to_all else .{ .send = send_index - 1 };
}

/// "All", then a group; the heading and a row past the groups ask for nothing.
fn spreadAction(targets: *const Targets, row_index: usize) Action {
    if (row_index < SPREAD_ALL_ROW or targets.count == 0) return .none;
    const spread_index = row_index - SPREAD_ALL_ROW;
    if (spread_index > targets.groupCount()) return .none;
    return if (spread_index == 0) .spread_to_all else .{ .spread = spread_index - 1 };
}

fn destinationRowCount(targets: *const Targets) usize {
    if (individualRow(targets)) |row_index| return row_index + 1;
    return ALL_ROW + 1 + targets.count;
}

/// One row per ship, then "Off" while there's a range to turn off.
fn rangeRowCount(is_on: bool) usize {
    return jump_range.SHIPS.len + @intFromBool(is_on);
}

/// Null for the "Off" row.
fn shipAt(row_index: usize) ?jump_range.Ship {
    return if (row_index < jump_range.SHIPS.len) jump_range.SHIPS[row_index] else null;
}

/// One row per jump out, then "Off" while there's a tree to close.
fn treeRowCount(is_on: bool) usize {
    return @as(usize, jump_tree.MAX_JUMPS) + @intFromBool(is_on);
}

/// Null for the "Off" row.
fn jumpsAt(row_index: usize) ?u8 {
    return if (row_index < jump_tree.MAX_JUMPS) @intCast(row_index + 1) else null;
}

/// The destination submenu's ALL_ROW is a status line while there are no targets.
fn branchRow(context: Context, system: SystemIndex, branch: Branch, index: usize) PopupRow {
    switch (branch) {
        .pilots => return .{ .text = .print("{s}", .{pilotLabel(context, index)}), .glyph = .person },
        .sites => return siteRow(system_links.SITES[index]),
        .jump_range, .range_view => return rangeRow(index),
        .jump_tree => return treeRow(system, index),
        .spread => return spreadRow(context, system, index),
        .destination => {},
    }
    switch (index) {
        ROUTE_HEADING_ROW => return sectionRow("ROUTE"),
        PREFERENCE_ROW => return preferenceRow(context.preference),
        ANSIBLEX_ROW => return .{ .text = .print("Use Ansiblex Gates", .{}), .is_checked = context.uses_ansiblex },
        ZONES_ROW => return zonesRow(context.avoids_zone, context.uses_ansiblex),
        WAYPOINTS_ROW => return .{
            .text = .print("Every System as Waypoint", .{}),
            .is_checked = context.sets_every_waypoint,
            .has_rule_below = true,
        },
        SEND_HEADING_ROW => return sectionRow("SEND TO"),
        else => {},
    }
    const targets = context.targets.slice();
    if (targets.len == 0) return statusRow(context.is_loading);
    if (index == ALL_ROW) return allRow(context.targets);
    if (index == individualRow(context.targets)) return .{ .text = .print("Individual", .{}), .glyph = .person, .has_submenu = true };
    return targetRow(&targets[index - ALL_ROW - 1], context.name_book);
}

/// The constellation and its size over "All" and the groups; "All" is a status line while there are no targets.
fn spreadRow(context: Context, system: SystemIndex, index: usize) PopupRow {
    if (index == SPREAD_HEADING_ROW) {
        const system_count = constellation_split.systemCount(system);
        return .{
            .text = .print("{s}", .{universe.constellationName(universe.systemInfo(system).constellation)}),
            .value = .print("{d} {s}", .{ system_count, if (system_count == 1) "system" else "systems" }),
            .color = list_look.MUTED,
            .role = .heading,
        };
    }
    const targets = context.targets.slice();
    if (targets.len == 0) return statusRow(context.is_loading);
    if (index == SPREAD_ALL_ROW) return allRow(context.targets);
    return targetRow(&targets[index - SPREAD_ALL_ROW - 1], context.name_book);
}

/// Stands in for the targets while there are none.
fn statusRow(is_loading: bool) PopupRow {
    return .{ .text = .print("{s}", .{if (is_loading) "Loading..." else "No characters"}), .color = list_look.MUTED };
}

/// Every character that can take a route, counted as the value.
fn allRow(targets: *const Targets) PopupRow {
    const character_count = targets.sendableCharacterCount();
    return .{
        .text = .print("All", .{}),
        .value = .print("{d}", .{character_count}),
        .color = if (character_count > 0) list_look.NAME else list_look.MUTED,
        .glyph = .group,
    };
}

/// Past the ships is the "Off" row.
fn rangeRow(index: usize) PopupRow {
    return shipRow(shipAt(index) orelse return offRow());
}

/// How many systems a tree that deep shows, as they pile up fast in high security; past the jumps is the "Off" row.
fn treeRow(system: SystemIndex, index: usize) PopupRow {
    const jumps = jumpsAt(index) orelse return offRow();
    const system_count = jump_tree.countWithin(system, jumps);
    return .{
        .text = .print("{d} {s}", .{ jumps, if (jumps == 1) "jump" else "jumps" }),
        .value = .print("{d} {s}", .{ system_count, if (system_count == 1) "system" else "systems" }),
    };
}

fn offRow() PopupRow {
    return .{ .text = .print("Off", .{}), .glyph = .off };
}

/// A ship's row, with its range as the value.
fn shipRow(ship: jump_range.Ship) PopupRow {
    return .{
        .text = .print("{s}", .{jump_range.shipName(ship)}),
        .value = .print("{d:.1} ly", .{jump_range.rangeLightYears(ship)}),
        .glyph = shipGlyph(ship),
    };
}

/// The overview bracket the game gives its hull; the game has none of their own for command carriers, lancers or black ops.
fn shipGlyph(ship: jump_range.Ship) glyphs.Glyph {
    return switch (ship) {
        .titan => .titan,
        .jump_freighter => .freighter,
        .carrier, .command_carrier => .carrier,
        .dreadnought, .lancer_dreadnought => .dreadnought,
        .black_ops => .battleship,
    };
}

/// The system, its security and region, over the rows, as its tooltip's title shows them.
fn headingRow(colors: *const MapColors, system: SystemIndex) PopupRow {
    const info = universe.systemInfo(system);
    const name = universe.systemName(system);
    var security_buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
    const security_text = security.securityText(&security_buffer, info.security_tenths);
    return .{
        .text = .print("{s}{s}", .{ name, security_text }),
        .accent = .{ .start = name.len, .end = name.len + security_text.len, .color = security.securityTextColor(colors, info.security_tenths) },
        .value = .print("{s}", .{universe.regionName(info.region)}),
        .role = .title,
        .has_rule_below = true,
    };
}

/// The one pilot, a submenu of several, or a status line while there are none.
fn pilotsRow(context: Context) PopupRow {
    if (context.hasPilotList()) return .{ .text = .print("Pilots on zKillboard", .{}), .glyph = .crosshair, .has_submenu = true };
    const found: pilots_mod.Found = context.pilots orelse .{};
    if (found.count == 1) return .{ .text = .print("{s} on zKillboard", .{pilotLabel(context, 0)}), .glyph = .crosshair };
    const status = if (!found.is_incomplete) "No pilots found" else if (context.has_pilot_lookup_failed) "Couldn't look up pilots" else "Looking up pilots...";
    return .{ .text = .print("{s}", .{status}), .color = list_look.MUTED };
}

/// A character of the user's shows as its stand-in while names are hidden, as one can log in after the report; `index` is below the pilots' count.
fn pilotLabel(context: Context, index: usize) []const u8 {
    const found = if (context.pilots) |*pilots| pilots.slice() else unreachable;
    const name = found[index].name;
    const book = context.name_book orelse return name;
    return book.labelFor(name) orelse name;
}

fn sectionRow(comptime label: []const u8) PopupRow {
    return .{ .text = .print(label, .{}), .color = list_look.MUTED, .role = .heading };
}

/// A group's size, or why a character may not get the route, as the value.
fn targetRow(target: *const evestars.Target, hidden: ?*const NameBook) PopupRow {
    const name = shownTargetName(target, hidden);
    const color = if (target.can_send) list_look.NAME else list_look.MUTED;
    return switch (target.kind) {
        .group => |group| .{ .text = .print("{s}", .{name}), .value = .print("{d}", .{group.reachable_count}), .color = color, .glyph = .group },
        .character => .{
            .text = .print("{s}", .{name}),
            .value = if (target.can_send) .{} else .print("can't send", .{}),
            .color = color,
            .glyph = .person,
        },
    };
}

/// A character App hasn't numbered yet while names are hidden, as just after the targets arrive, shows as plain "Pilot".
fn shownTargetName(target: *const evestars.Target, hidden: ?*const NameBook) []const u8 {
    const book = hidden orelse return target.name.slice();
    return switch (target.kind) {
        .group => target.name.slice(),
        .character => book.labelFor(target.name.slice()) orelse "Pilot",
    };
}

/// The preference, with the others as the value in the order clicks reach them.
fn preferenceRow(preference: RoutePreference) PopupRow {
    const next = nextPreference(preference);
    return .{
        .text = .print("{s}", .{preferenceName(preference)}),
        .value = .print("{s}, {s}", .{ preferenceName(next), preferenceName(nextPreference(next)) }),
        .glyph = .route,
    };
}

/// The zones avoided as the value; muted, with no list to open, while Ansiblex gates are off.
fn zonesRow(avoids_zone: [ZONE_DISTANCES.len]bool, uses_ansiblex: bool) PopupRow {
    var row: PopupRow = .{ .text = .print("Avoid Zones", .{}), .has_submenu = uses_ansiblex };
    if (!uses_ansiblex) row.color = list_look.MUTED;
    var buffer: [fixed_text.MAX_LENGTH]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    var separator: []const u8 = "";
    for (avoids_zone, 1..) |is_avoided, zone| {
        if (!is_avoided) continue;
        // Every zone together is far shorter than the buffer.
        writer.print("{s}{d}", .{ separator, zone }) catch unreachable;
        separator = ", ";
    }
    row.value = .print("{s}", .{if (writer.end == 0) "None" else writer.buffered()});
    return row;
}

fn siteRow(site: system_links.Site) PopupRow {
    return .{ .text = .print("{s}", .{system_links.siteName(site)}), .glyph = siteGlyph(site) };
}

fn preferenceName(preference: RoutePreference) []const u8 {
    return switch (preference) {
        .shorter => "Shorter",
        .safer => "Safer",
        .less_secure => "Less Secure",
    };
}

fn avoidLabel(avoidance: evestars.Avoidance, area: []const u8) FixedText {
    return switch (avoidance) {
        .none => .print("Avoid System", .{}),
        .listed => .print("Stop Avoiding", .{}),
        .in_area => .print("Avoided in {s}", .{area}),
    };
}

const testing = std.testing;
const WITH_EVE_STARS: Context = .{ .has_eve_stars = true, .targets = &.{} };
const WITHOUT_EVE_STARS: Context = .{ .has_eve_stars = false, .targets = &.{} };

fn testMenu() Menu {
    return .{ .system = universe.findSystem("Jita").?, .anchor = .{ .x = 0, .y = 0 } };
}

/// The groups first, as Eve Stars lists them.
fn testTargets(group_count: usize, character_count: usize) Targets {
    var targets: Targets = .{};
    for (0..group_count + character_count) |index| {
        targets.items[index] = .{ .id = index, .name = .print("Target {d}", .{index}), .kind = if (index < group_count) .{ .group = .{ .reachable_count = 1 } } else .{ .character = .{} } };
    }
    targets.count = group_count + character_count;
    return targets;
}

/// An Intel Panel menu on a report naming `count` pilots, whose IDs run from 100.
fn testPilots(count: usize) Context {
    const names = [_][]const u8{ "Pilot0", "Pilot1", "Pilot2" };
    var found: pilots_mod.Found = .{ .count = count };
    for (names[0..count], found.items[0..count], 100..) |name, *pilot, id| pilot.* = .{ .name = name, .id = id };
    return .{ .panel = .intel, .has_eve_stars = false, .targets = &.{}, .pilots = found };
}

test "without Eve Stars the menu drops its destination and avoid rows, and the submenus follow their rows" {
    try testing.expectEqual(7, rowCount(WITHOUT_EVE_STARS, .main));
    try testing.expectEqual(1, branchRowIndex(WITHOUT_EVE_STARS, .sites));
    try testing.expectEqual(2, branchRowIndex(WITHOUT_EVE_STARS, .jump_range));
    try testing.expectEqual(0, branchRowIndex(WITHOUT_EVE_STARS, .destination));
    try testing.expectEqual(1, branchRowIndex(WITH_EVE_STARS, .destination));
    try testing.expectEqual(4, branchRowIndex(WITH_EVE_STARS, .jump_range));
}

test "the Intel Panel's menu keeps to what works away from the map, and offers the map only while it's on" {
    const with_map: Context = .{ .panel = .intel, .is_map_on = true, .has_eve_stars = true, .targets = &.{}, .has_timer = true };
    const rows: ShownRows = .init(with_map);
    try testing.expectEqualSlices(Row, &.{ .heading, .set_destination, .show_on_map, .open_site, .copy_name }, rows.slice());
    var menu = testMenu();
    try testing.expectEqual(Action{ .panel = .show_on_map }, menu.pressRow(with_map, 2));
    const alone: Context = .{ .panel = .intel, .has_eve_stars = false, .targets = &.{} };
    const rows_alone: ShownRows = .init(alone);
    try testing.expectEqualSlices(Row, &.{ .heading, .open_site, .copy_name }, rows_alone.slice());
    menu.branch = .destination;
    try testing.expectEqual(.destination, menu.shownBranch(with_map));
    try testing.expectEqual(null, menu.shownBranch(alone));
}

test "one pilot is a row that opens it, and several are picked from a submenu" {
    var menu = testMenu();
    var context = testPilots(1);
    try testing.expectEqualStrings("Pilot0 on zKillboard", pilotsRow(context).text.slice());
    try testing.expectEqual(Action{ .open_pilot = 100 }, menu.pressRow(context, 1));
    try testing.expectEqual(null, menu.branch);

    context = testPilots(3);
    try testing.expect(pilotsRow(context).has_submenu);
    try testing.expectEqual(Action.none, menu.pressRow(context, 1));
    try testing.expectEqual(.pilots, menu.shownBranch(context));
    var buffer: [MAX_ROWS]PopupRow = undefined;
    const rows = menu.fill(context, .{ .branch = .pilots }, &buffer);
    try testing.expectEqual(3, rows.len);
    try testing.expectEqualStrings("Pilot2", rows[2].text.slice());
    try testing.expectEqual(Action{ .open_pilot = 102 }, menu.pressSubmenuRow(context, 2));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, 3));
}

test "with no pilot found yet, the row says why and does nothing" {
    var menu = testMenu();
    var context = testPilots(0);
    try testing.expectEqualStrings("No pilots found", pilotsRow(context).text.slice());
    try testing.expectEqual(Action.none, menu.pressRow(context, 1));
    context.pilots.?.is_incomplete = true;
    try testing.expectEqualStrings("Looking up pilots...", pilotsRow(context).text.slice());
    context.has_pilot_lookup_failed = true;
    try testing.expectEqualStrings("Couldn't look up pilots", pilotsRow(context).text.slice());
}

test "every submenu is among the openings a window is sized for" {
    for (std.enums.values(Branch)) |branch| {
        for (OPENINGS) |opening| {
            if (opening.branch == branch) break;
        } else return error.MissingOpening;
    }
}

test "hovering a row opens its submenu, and the heading leaves what's open alone" {
    var menu = testMenu();
    menu.followRow(WITH_EVE_STARS, 1);
    try testing.expectEqual(.destination, menu.branch);
    menu.followRow(WITH_EVE_STARS, 0);
    try testing.expectEqual(.destination, menu.branch);
    menu.followRow(WITH_EVE_STARS, 7);
    try testing.expectEqual(null, menu.branch);
}

test "pressing Show Route, Pin, Avoid or Copy System asks for it, while a row with a submenu only opens it" {
    var menu = testMenu();
    try testing.expectEqual(Action.none, menu.pressRow(WITH_EVE_STARS, 1));
    try testing.expectEqual(.destination, menu.branch);
    try testing.expectEqual(Action{ .panel = .show_route }, menu.pressRow(WITH_EVE_STARS, 2));
    try testing.expectEqual(null, menu.branch);
    try testing.expectEqual(Action{ .panel = .toggle_pin }, menu.pressRow(WITH_EVE_STARS, 7));
    try testing.expectEqual(Action.avoid_system, menu.pressRow(WITH_EVE_STARS, 8));
    try testing.expectEqual(Action{ .panel = .toggle_pin }, menu.pressRow(WITHOUT_EVE_STARS, 5));
    try testing.expectEqual(Action.copy_name, menu.pressRow(WITHOUT_EVE_STARS, 6));
    try testing.expectEqual(Action.none, menu.pressRow(WITH_EVE_STARS, 99));
}

test "the destination submenu sends to all, then each group, and Individual opens the characters" {
    const targets = testTargets(2, 2);
    const context: Context = .{ .has_eve_stars = true, .targets = &targets };
    var menu = testMenu();
    menu.branch = .destination;
    try testing.expectEqual(Action.send_to_all, menu.pressSubmenuRow(context, ALL_ROW));
    try testing.expectEqual(Action{ .send = 0 }, menu.pressSubmenuRow(context, ALL_ROW + 1));
    try testing.expectEqual(Action{ .send = 1 }, menu.pressSubmenuRow(context, ALL_ROW + 2));
    try testing.expectEqual(null, menu.nested);
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, ALL_ROW + 3));
    try testing.expectEqual(.characters, menu.nested);
    try testing.expectEqual(ALL_ROW + 4, rowCount(context, .{ .branch = .destination }));
    try testing.expectEqual(Action{ .send = 3 }, menu.pressNestedRow(&targets, 1));
    try testing.expectEqual(Action.none, menu.pressNestedRow(&targets, 2));
}

test "Range View lists every ship, and Off only while it's open" {
    var menu = testMenu();
    try testing.expectEqual(Action.none, menu.pressRow(WITHOUT_EVE_STARS, branchRowIndex(WITHOUT_EVE_STARS, .range_view)));
    try testing.expectEqual(.range_view, menu.branch);
    for (jump_range.SHIPS, 0..) |ship, index| {
        try testing.expectEqual(Action{ .panel = .{ .open_range_view = ship } }, menu.pressSubmenuRow(WITHOUT_EVE_STARS, index));
    }
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(WITHOUT_EVE_STARS, jump_range.SHIPS.len));
    var open = WITHOUT_EVE_STARS;
    open.is_range_view = true;
    try testing.expectEqual(Action{ .panel = .{ .open_range_view = null } }, menu.pressSubmenuRow(open, jump_range.SHIPS.len));
}

test "Jump Tree lists each number of jumps with its systems, and Off only while it's open" {
    var menu = testMenu();
    try testing.expectEqual(Action.none, menu.pressRow(WITHOUT_EVE_STARS, branchRowIndex(WITHOUT_EVE_STARS, .jump_tree)));
    try testing.expectEqual(.jump_tree, menu.branch);
    try testing.expectEqual(Action{ .panel = .{ .open_jump_tree = 1 } }, menu.pressSubmenuRow(WITHOUT_EVE_STARS, 0));
    try testing.expectEqual(Action{ .panel = .{ .open_jump_tree = jump_tree.MAX_JUMPS } }, menu.pressSubmenuRow(WITHOUT_EVE_STARS, jump_tree.MAX_JUMPS - 1));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(WITHOUT_EVE_STARS, jump_tree.MAX_JUMPS));
    var open = WITHOUT_EVE_STARS;
    open.is_jump_tree = true;
    try testing.expectEqual(Action{ .panel = .{ .open_jump_tree = null } }, menu.pressSubmenuRow(open, jump_tree.MAX_JUMPS));
    var buffer: [MAX_ROWS]PopupRow = undefined;
    const rows = menu.fill(open, .{ .branch = .jump_tree }, &buffer);
    try testing.expectEqualStrings("1 jump", rows[0].text.slice());
    try testing.expectEqualStrings("7 systems", rows[0].value.slice());
    try testing.expectEqualStrings("2 jumps", rows[1].text.slice());
    try testing.expectEqualStrings("Off", rows[jump_tree.MAX_JUMPS].text.slice());
}

test "without groups every character is listed straight under All" {
    const targets = testTargets(0, 2);
    const context: Context = .{ .has_eve_stars = true, .targets = &targets };
    try testing.expectEqual(ALL_ROW + 1, individualRow(&targets));
    try testing.expectEqual(ALL_ROW + 2, rowCount(context, .{ .branch = .destination }));
}

test "the route's settings change in place, leaving the menu open for the send" {
    const targets = testTargets(1, 1);
    const context: Context = .{ .has_eve_stars = true, .targets = &targets };
    var menu = testMenu();
    menu.branch = .destination;
    const settings = [_]struct { usize, Action }{
        .{ PREFERENCE_ROW, .cycle_preference },
        .{ ANSIBLEX_ROW, .toggle_ansiblex },
        .{ ZONES_ROW, .none },
        .{ WAYPOINTS_ROW, .toggle_waypoints },
    };
    for (settings) |setting| {
        const row_index, const expected = setting;
        const action = menu.pressSubmenuRow(context, row_index);
        try testing.expectEqual(expected, action);
        try testing.expect(!action.closesMenu());
    }
    try testing.expect(!(Action{ .toggle_zone = 0 }).closesMenu());
    try testing.expect(menu.pressSubmenuRow(context, ALL_ROW).closesMenu());
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, ROUTE_HEADING_ROW));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, SEND_HEADING_ROW));
}

test "with no one to send to, All is a status line that sends nothing and isn't lit" {
    const targets: Targets = .{};
    var menu = testMenu();
    menu.branch = .destination;
    const context: Context = .{ .has_eve_stars = true, .targets = &targets };
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, ALL_ROW));
    try testing.expectEqual(ALL_ROW + 1, rowCount(context, .{ .branch = .destination }));
    var buffer: [MAX_ROWS]PopupRow = undefined;
    try testing.expectEqualStrings("No characters", menu.fill(context, .{ .branch = .destination }, &buffer)[ALL_ROW].text.slice());
    const loading: Context = .{ .has_eve_stars = true, .targets = &targets, .is_loading = true };
    try testing.expectEqualStrings("Loading...", menu.fill(loading, .{ .branch = .destination }, &buffer)[ALL_ROW].text.slice());
    try testing.expectEqual(null, menu.litSubmenuRow(&targets, .destination, ALL_ROW));
}

test "the jump range submenu offers Off only while a range shows" {
    var menu = testMenu();
    menu.branch = .jump_range;
    const shown: Context = .{ .has_eve_stars = true, .targets = &.{}, .has_reach = true };
    try testing.expectEqual(jump_range.SHIPS.len, rowCount(WITH_EVE_STARS, .{ .branch = .jump_range }));
    try testing.expectEqual(jump_range.SHIPS.len + 1, rowCount(shown, .{ .branch = .jump_range }));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(WITH_EVE_STARS, jump_range.SHIPS.len));
    try testing.expectEqual(Action{ .panel = .{ .show_range = null } }, menu.pressSubmenuRow(shown, jump_range.SHIPS.len));
    try testing.expectEqual(Action{ .panel = .{ .show_range = jump_range.SHIPS[0] } }, menu.pressSubmenuRow(WITH_EVE_STARS, 0));
}

test "a site past the list asks for nothing" {
    var menu = testMenu();
    menu.branch = .sites;
    try testing.expectEqual(Action{ .open_site = system_links.SITES[0] }, menu.pressSubmenuRow(WITH_EVE_STARS, 0));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(WITH_EVE_STARS, system_links.SITES.len));
}

test "an open submenu's row stays lit, and an open Individual stays lit among its characters" {
    const targets = testTargets(1, 2);
    var menu = testMenu();
    try testing.expectEqual(null, menu.litRow(WITH_EVE_STARS, 0));
    menu.followRow(WITH_EVE_STARS, 3);
    try testing.expectEqual(3, menu.litRow(WITH_EVE_STARS, null));
    try testing.expectEqual(4, menu.litRow(WITH_EVE_STARS, 4));
    menu.followRow(WITH_EVE_STARS, 1);
    menu.followSubmenuRow(.{ .has_eve_stars = true, .targets = &targets }, ALL_ROW + 2);
    try testing.expectEqual(.characters, menu.nested);
    try testing.expectEqual(individualRow(&targets), menu.litSubmenuRow(&targets, .destination, null));
}

test "Avoid Zones opens its zones only while Ansiblex gates are on, and each toggles its own" {
    const targets: Targets = .{};
    var menu = testMenu();
    menu.branch = .destination;
    menu.followSubmenuRow(.{ .has_eve_stars = true, .targets = &targets }, ZONES_ROW);
    try testing.expectEqual(null, menu.nested);
    const context: Context = .{ .has_eve_stars = true, .targets = &targets, .uses_ansiblex = true, .avoids_zone = .{ true, false, false, false, true } };
    menu.followSubmenuRow(context, ZONES_ROW);
    try testing.expectEqual(.zones, menu.nested);
    try testing.expectEqual(ZONES_ROW, menu.litSubmenuRow(&targets, .destination, null));
    try testing.expectEqual(Action{ .toggle_zone = 4 }, menu.pressNestedRow(&targets, 4));
    try testing.expectEqual(Action.none, menu.pressNestedRow(&targets, ZONE_DISTANCES.len));
    var buffer: [MAX_ROWS]PopupRow = undefined;
    const zones = menu.fill(context, .{ .nested = .zones }, &buffer);
    try testing.expectEqual(ZONE_DISTANCES.len, zones.len);
    try testing.expectEqualStrings("Zone 1", zones[0].text.slice());
    try testing.expectEqualStrings("<5 ly", zones[0].value.slice());
    try testing.expect(zones[0].is_checked and !zones[1].is_checked);
    menu.followSubmenuRow(context, WAYPOINTS_ROW);
    try testing.expectEqual(null, menu.nested);
}

test "the Avoid Zones row lists the zones avoided, and is muted with Ansiblex gates off" {
    try testing.expectEqualStrings("1, 5", zonesRow(.{ true, false, false, false, true }, true).value.slice());
    try testing.expectEqualStrings("None", zonesRow(@splat(false), true).value.slice());
    const off = zonesRow(@splat(false), false);
    try testing.expectEqual(list_look.MUTED, off.color);
    try testing.expect(!off.has_submenu);
}

test "a target's row says why it may not get the route, and a group's gives its size" {
    var target: evestars.Target = .{ .id = 1, .name = .print("Alpha", .{}), .kind = .{ .character = .{} } };
    try testing.expectEqualStrings("Alpha", targetRow(&target, null).text.slice());
    try testing.expectEqualStrings("", targetRow(&target, null).value.slice());
    target.can_send = false;
    try testing.expectEqualStrings("can't send", targetRow(&target, null).value.slice());
    target.kind = .{ .group = .{ .reachable_count = 4 } };
    try testing.expectEqualStrings("4", targetRow(&target, null).value.slice());
}

test "the route preference comes back round to where it started, its row naming the others in order" {
    const row = preferenceRow(.safer);
    try testing.expectEqualStrings("Safer", row.text.slice());
    try testing.expectEqualStrings("Less Secure, Shorter", row.value.slice());
    try testing.expectEqual(RoutePreference.shorter, nextPreference(nextPreference(nextPreference(.shorter))));
}

test "a ship's menu row gives its range as the value" {
    const row = shipRow(.black_ops);
    try testing.expectEqualStrings("Black Ops", row.text.slice());
    try testing.expectEqualStrings("8.0 ly", row.value.slice());
}

test "the pin row offers to unpin a system already on the Pinned card" {
    const menu = testMenu();
    var buffer: [MAX_ROWS]PopupRow = undefined;
    try testing.expectEqualStrings("Pin System", menu.fill(WITHOUT_EVE_STARS, .main, &buffer)[5].text.slice());
    const pinned: Context = .{ .has_eve_stars = false, .targets = &.{}, .is_pinned = true };
    try testing.expectEqualStrings("Unpin System", menu.fill(pinned, .main, &buffer)[5].text.slice());
}

test "the avoid row tells a system named on the list from one inside an avoided area" {
    try testing.expectEqualStrings("Avoid System", avoidLabel(.none, "").slice());
    try testing.expectEqualStrings("Stop Avoiding", avoidLabel(.listed, "").slice());
    try testing.expectEqualStrings("Avoided in The Forge", avoidLabel(.in_area, "The Forge").slice());
}

test "the menu's heading gives the system's security and region" {
    const row = headingRow(&security.EVE_COLORS, universe.findSystem("Jita").?);
    const accent = row.accent.?;
    try testing.expectEqualStrings("Jita", row.text.slice()[0..accent.start]);
    try testing.expectEqualStrings("0.9", row.text.slice()[accent.start..accent.end]);
    try testing.expectEqualStrings("The Forge", row.value.slice());
}

test "Spread Over Constellation shows only on a system with a sov timer, opening its submenu" {
    const timed: Context = .{ .has_eve_stars = true, .targets = &.{}, .has_timer = true };
    try testing.expectEqual(rowCount(WITH_EVE_STARS, .main) + 1, rowCount(timed, .main));
    try testing.expectEqual(2, branchRowIndex(timed, .spread));
    try testing.expectEqual(4, branchRowIndex(timed, .sites));
    var menu = testMenu();
    try testing.expectEqual(Action.none, menu.pressRow(timed, 2));
    try testing.expectEqual(.spread, menu.branch);
    try testing.expectEqual(Action{ .panel = .show_route }, menu.pressRow(timed, 3));
}

test "the spread submenu spreads all, or a group, and lists no characters of its own" {
    const targets = testTargets(2, 3);
    const context: Context = .{ .has_eve_stars = true, .targets = &targets, .has_timer = true };
    var menu = testMenu();
    menu.branch = .spread;
    try testing.expectEqual(SPREAD_ALL_ROW + 3, rowCount(context, .{ .branch = .spread }));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, SPREAD_HEADING_ROW));
    try testing.expectEqual(Action.spread_to_all, menu.pressSubmenuRow(context, SPREAD_ALL_ROW));
    try testing.expectEqual(Action{ .spread = 1 }, menu.pressSubmenuRow(context, SPREAD_ALL_ROW + 2));
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, SPREAD_ALL_ROW + 3));
    try testing.expectEqual(null, menu.nested);
    try testing.expect((Action{ .spread = 0 }).closesMenu());
}

test "the spread submenu's heading names the constellation and its size" {
    const targets: Targets = .{};
    const context: Context = .{ .has_eve_stars = true, .targets = &targets, .has_timer = true };
    var menu = testMenu();
    menu.branch = .spread;
    var buffer: [MAX_ROWS]PopupRow = undefined;
    const rows = menu.fill(context, .{ .branch = .spread }, &buffer);
    try testing.expectEqualStrings("Kimotoro", rows[SPREAD_HEADING_ROW].text.slice());
    const expected: FixedText = .print("{d} systems", .{constellation_split.systemCount(menu.system)});
    try testing.expectEqualStrings(expected.slice(), rows[SPREAD_HEADING_ROW].value.slice());
    try testing.expectEqualStrings("No characters", rows[SPREAD_ALL_ROW].text.slice());
    try testing.expectEqual(Action.none, menu.pressSubmenuRow(context, SPREAD_ALL_ROW));
    try testing.expectEqual(null, menu.litSubmenuRow(&targets, .spread, SPREAD_ALL_ROW));
}

test "while names are hidden, a character target shows its stand-in, or Pilot until it's numbered, and a group keeps its name" {
    var book: NameBook = .{};
    defer book.deinit(testing.allocator);
    try book.add(testing.allocator, "Alpha");
    var target: evestars.Target = .{ .id = 1, .name = .print("Alpha", .{}), .kind = .{ .character = .{} } };
    try testing.expectEqualStrings("Pilot 1", targetRow(&target, &book).text.slice());
    target.name = .print("Bravo", .{});
    try testing.expectEqualStrings("Pilot", targetRow(&target, &book).text.slice());
    target.kind = .{ .group = .{ .reachable_count = 1 } };
    try testing.expectEqualStrings("Bravo", targetRow(&target, &book).text.slice());
}
