//! Where the systems, gates, name labels and lines of a few regions, or of the map around one system, go inside a pixel area; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const dividers_mod = @import("dividers.zig");
const evestars = @import("evestars.zig");
const jump_range = @import("jump_range.zig");
const jump_tree = @import("jump_tree.zig");
const packing = @import("packing.zig");
const range_view = @import("range_view.zig");
const spreading = @import("spreading.zig");
const system_map_mod = @import("system_map.zig");
const universe = @import("universe.zig");
const wormholes = @import("wormholes.zig");

const Dividers = dividers_mod.Dividers;
const JumpTree = jump_tree.JumpTree;
const MapPoint = universe.MapPoint;
const Reach = jump_range.Reach;
const Spread = spreading.Spread;
const RegionIndex = universe.RegionIndex;
const SystemIndex = universe.SystemIndex;
const SystemMap = system_map_mod.SystemMap;
const Rect = geometry.Rect;

pub const MAX_REGIONS = packing.MAX_REGIONS;
pub const MAX_RINGS = range_view.MAX_RINGS;
pub const MAX_JUMP_ROWS = jump_tree.MAX_ROWS;

/// The most gates inside any region; a test holds every region to it.
const MAX_REGION_EDGES = 300;
/// The most gates out of any region; a test holds every region to it.
const MAX_REGION_EXITS = 48;
/// The furthest Border.jumps reaches, and how far a peered system shows past the regions.
pub const MAX_BORDER_JUMPS = 5;
/// The most systems Border.peered holds.
pub const MAX_PEERED = 32;
/// Past the 402 that Sinq Laison reaches at MAX_BORDER_JUMPS, the most of any one region; several regions together may lose their furthest.
const MAX_BORDER_SYSTEMS = 448;
/// Past the 43 pieces Metropolis' border systems make at MAX_BORDER_JUMPS, the most of any one region.
const MAX_BORDER_GROUPS = 64;
const MAX_BORDER_EDGES = 2 * MAX_BORDER_SYSTEMS;
/// The regions shown, then the pieces of their border systems.
pub const MAX_GROUPS = MAX_REGIONS + MAX_BORDER_GROUPS;
comptime {
    std.debug.assert(MAX_GROUPS <= std.math.maxInt(u8));
}
pub const MAX_NODES = universe.MAX_REGION_SYSTEMS * MAX_REGIONS + MAX_BORDER_SYSTEMS;
/// A gate between two regions shown is an edge rather than an exit.
pub const MAX_EDGES = (MAX_REGION_EDGES + MAX_REGION_EXITS) * MAX_REGIONS + MAX_BORDER_EDGES;
pub const MAX_EXITS = MAX_REGION_EXITS * MAX_REGIONS;
comptime {
    std.debug.assert(range_view.MAX_SYSTEMS < MAX_NODES);
    std.debug.assert(MAX_NODES <= spreading.MAX_SYSTEMS and MAX_EDGES <= spreading.MAX_GATES);
    std.debug.assert(jump_tree.MAX_SYSTEMS <= MAX_NODES);
}
/// Wormhole and Ansiblex stubs shown at once; past both hubs' forty-odd wormholes and the gates out of a coalition's busiest regions.
pub const MAX_PORTALS = 96;
/// Between regions kept apart, in CCP's map units, where a gate inside a region is about 65 long.
const REGION_GAP: f32 = 160;
/// How far a border system first sits from the system whose gate leads to it, in CCP's map units.
const BORDER_REACH: f32 = 100;
/// Between a region's border systems and the regions and border systems placed before them.
const BORDER_GAP: f32 = 60;
/// Pushing regions or border pieces apart stops sooner, once nothing overlaps.
const PUSH_ROUNDS = 64;
/// How many directions around its gates a border piece is tried in, starting straight out.
const BORDER_WAYS = 8;
/// Kept between a gate or Ansiblex arc and any system it doesn't join, in pixels at full fit; zooming in only widens it.
const BEND_CLEARANCE: f32 = 8;
/// Between one bend tried and the next, as in Edge.bends.
const BEND_STEP: f32 = 0.02;
/// How many steps a line may bend from its resting shape, as further would loop far out of its way.
const MAX_BEND_STEPS = 30;
/// An Ansiblex arc's bends with nothing in its way, in steps, so it stands off the gates' straight lines.
const BRIDGE_BEND_STEPS = 10;
/// A bent gate is drawn as this many straight pieces.
pub const CURVE_SEGMENTS = 16;
/// Between a region's systems and its name.
const REGION_LABEL_GAP = 4;
/// Dividers keep clear of points along each gate, at most this far apart in CCP's map units; well under the gap between regions.
const DIVIDER_SITE_SPACING: f32 = 50;
/// A spread map's dividers are traced with its systems about this far apart, as they are on CCP's map, which the tracer's lengths suit.
const DIVIDER_SYSTEM_SPACING: f32 = 80;
/// About how long each straight piece of a divider is drawn, in pixels; short enough to look curved.
const DIVIDER_PIECE_LENGTH: f32 = 8;
/// Names keep clear of a divider by boxes about this long, in pixels; short enough to follow a slope.
const DIVIDER_BOX_LENGTH: f32 = 24;
/// Between a divider's middle and the names beside it.
const DIVIDER_LABEL_GAP = 3;
/// More than the dividers across the widest screens need; names can lie over any stretch past these.
const MAX_DIVIDER_BOXES = 512;
/// How many places around each side of a ring its distance is tried at, starting from the top.
const RING_LABEL_SPOTS = 24;
/// Between a ring's line and its distance.
const RING_LABEL_GAP = 3;
/// Added between Jump Tree's systems and their names, as a jump range's mark would touch a name beside it.
const TREE_LABEL_ROOM = 3;
/// From the area's sides to the numbers of Jump Tree's rows.
const ROW_LABEL_INSET = 12;
/// How far a row's number moves in at a time to clear what covers its end, in pixels.
const ROW_LABEL_STEP = 8;
/// How many lines out from a region's side its name is tried, to clear the names of the systems along it.
const REGION_LABEL_STEPS = 3;
/// Four sides at every step out and two places inside, each at every alignment.
const REGION_LABEL_SPOT_COUNT = (4 * REGION_LABEL_STEPS + 2) * std.enums.values(RegionLabelSpot.Alignment).len;
/// Best first: over the region, then under it, then beside it, then inside its top and bottom.
const REGION_LABEL_SPOTS = regionLabelSpots();
/// Around the systems, for their labels and exits.
const MARGIN = 30;
const EXIT_LENGTH: f32 = 16;
const EXIT_LABEL_GAP = 3;
/// How far from a system its label sits at full fit, and the box its marker keeps clear of labels.
pub const NODE_CLEARANCE = 5;
/// The most gates freestStep weighs; no system has more than a dozen.
const MAX_LINKS = 16;
/// Kept free on each side of a label, so two names on a line don't read as one.
const LABEL_SIDE_GAP = 2;
/// The room that exits' and portals' names, rings' distances and rows' numbers keep around themselves.
const CHIP_PADDING_X = 5;
const CHIP_PADDING_Y = 2;
/// How close the cursor must come to a system or an exit, in pixels.
const HIT_RADIUS = 9;
/// The most boxes floating over the map that names keep clear of: its cards, bars and controls.
pub const MAX_COVERED = 14;
const TAKEN_CAPACITY = MAX_COVERED + MAX_DIVIDER_BOXES + MAX_RINGS + MAX_JUMP_ROWS * 2 + MAX_NODES * 2 + (MAX_EXITS + MAX_PORTALS) * 2;
/// The cost of a region's name covering a system, name or card, or leaving its side of the dividers; crossing a gate costs 1, so it crosses gates first.
const COVERING_COST = 1000;
pub const MAX_ZOOM: f32 = 8;
/// In Layout.node_index, for a system with no node.
const NO_NODE = std.math.maxInt(u16);

/// A place in Layout.nodes.
pub const NodeIndex = enum(u16) {
    _,

    /// `index` must be below MAX_NODES.
    pub fn fromInt(index: usize) NodeIndex {
        return @fromBackingInt(@intCast(index));
    }

    pub fn toInt(self: NodeIndex) usize {
        return @backingInt(self);
    }
};

/// A place in Layout.exits.
pub const ExitIndex = enum(u16) {
    _,

    /// `index` must be below MAX_EXITS.
    pub fn fromInt(index: usize) ExitIndex {
        return @fromBackingInt(@intCast(index));
    }

    pub fn toInt(self: ExitIndex) usize {
        return @backingInt(self);
    }
};

/// A place in Layout.portals.
pub const PortalIndex = enum(u16) {
    _,

    /// `index` must be below MAX_PORTALS.
    pub fn fromInt(index: usize) PortalIndex {
        return @fromBackingInt(@intCast(index));
    }

    pub fn toInt(self: PortalIndex) usize {
        return @backingInt(self);
    }
};

/// Zoom and pan over the fitted map; the default shows all of it.
pub const View = struct {
    zoom: f32 = 1,
    pan_x: f32 = 0,
    pan_y: f32 = 0,

    pub fn isFitted(self: View) bool {
        return self.zoom == 1;
    }

    /// Scaled by `factor`, keeping the map's point under `x`,`y` where it is.
    pub fn zoomedAt(self: View, area: Rect, x: i32, y: i32, factor: f32) View {
        const zoom = std.math.clamp(self.zoom * factor, 1, MAX_ZOOM);
        const from_center_x = @as(f32, @floatFromInt(x)) - centerOf(area.left, area.right);
        const from_center_y = @as(f32, @floatFromInt(y)) - centerOf(area.top, area.bottom);
        const change = zoom / self.zoom;
        const zoomed: View = .{
            .zoom = zoom,
            .pan_x = from_center_x - (from_center_x - self.pan_x) * change,
            .pan_y = from_center_y - (from_center_y - self.pan_y) * change,
        };
        return zoomed.clamped(area);
    }

    pub fn panned(self: View, area: Rect, delta_x: f32, delta_y: f32) View {
        const moved: View = .{ .zoom = self.zoom, .pan_x = self.pan_x + delta_x, .pan_y = self.pan_y + delta_y };
        return moved.clamped(area);
    }

    /// So the map's edge can't pass the middle of the area, which leaves half the area to pan at full fit.
    fn clamped(self: View, area: Rect) View {
        const reach_x = @as(f32, @floatFromInt(area.width())) * self.zoom / 2;
        const reach_y = @as(f32, @floatFromInt(area.height())) * self.zoom / 2;
        return .{ .zoom = self.zoom, .pan_x = std.math.clamp(self.pan_x, -reach_x, reach_x), .pan_y = std.math.clamp(self.pan_y, -reach_y, reach_y) };
    }
};

/// What toggling a region did.
pub const Toggle = union(enum) { added, removed, last, replaced: RegionIndex };

/// The regions a Layout shows, in the order they were picked.
pub const Regions = struct {
    items: [MAX_REGIONS]RegionIndex = undefined,
    count: usize = 0,

    pub fn one(region: RegionIndex) Regions {
        var regions: Regions = .{};
        regions.items[0] = region;
        regions.count = 1;
        return regions;
    }

    pub fn slice(self: *const Regions) []const RegionIndex {
        return self.items[0..self.count];
    }

    pub fn indexOf(self: *const Regions, region: RegionIndex) ?usize {
        return std.mem.findScalar(RegionIndex, self.slice(), region);
    }

    pub fn contains(self: *const Regions, region: RegionIndex) bool {
        return self.indexOf(region) != null;
    }

    /// CCP's IDs, lowest first, whatever order they were picked in; borrows `buffer`.
    pub fn sortedIds(self: *const Regions, buffer: *[MAX_REGIONS]u32) []const u32 {
        const ids = buffer[0..self.count];
        for (ids, self.slice()) |*id, region| id.* = universe.regionId(region);
        std.mem.sort(u32, ids, {}, std.sort.asc(u32));
        return ids;
    }

    /// Whether `system` lies outside them with a gate into them, so it can be peered through.
    pub fn isJustPast(self: *const Regions, system: SystemIndex) bool {
        if (self.contains(universe.systemInfo(system).region)) return false;
        var links = universe.neighbours(system);
        while (links.next()) |neighbour| {
            if (self.contains(universe.systemInfo(neighbour).region)) return true;
        }
        return false;
    }

    /// Whether it went in; a full set, or one already holding it, takes nothing.
    pub fn add(self: *Regions, region: RegionIndex) bool {
        if (self.count == MAX_REGIONS or self.contains(region)) return false;
        self.items[self.count] = region;
        self.count += 1;
        return true;
    }

    /// Never takes out the last one; a full set drops its earliest pick to make room.
    pub fn toggle(self: *Regions, region: RegionIndex) Toggle {
        if (self.indexOf(region)) |index| {
            if (self.count == 1) return .last;
            self.removeAt(index);
            return .removed;
        }
        if (self.add(region)) return .added;
        const dropped = self.items[0];
        self.removeAt(0);
        _ = self.add(region);
        return .{ .replaced = dropped };
    }

    fn removeAt(self: *Regions, index: usize) void {
        @memmove(self.items[index .. self.count - 1], self.items[index + 1 .. self.count]);
        self.count -= 1;
    }
};

/// What a gate's two systems share.
pub const GateKind = enum { within_constellation, within_region, between_regions };

pub const Node = struct {
    system: SystemIndex,
    x: i32,
    y: i32,
    /// Null when no spot was free, which leaves the name to the hover tooltip.
    label: ?Rect = null,
};

/// How a system's name sits, where it differs from the rest: on more lines, or further off for a mark around the system.
pub const LabelShape = struct {
    line_count: u8 = 1,
    /// The least room from the system; the placers' own clearance when larger.
    clearance: i32 = 0,
};

/// The names placeLabels places: their pixel widths, and how system names sit.
pub const LabelSizes = struct {
    /// In `nodes` order.
    nodes: []const i32,
    /// In `nodes` order, or empty for one line each.
    node_shapes: []const LabelShape = &.{},
    /// In `exits` order.
    exits: []const i32 = &.{},
    /// In `portals` order.
    portals: []const i32 = &.{},
    /// In `rings` order.
    rings: []const i32 = &.{},
    /// In `jump_rows` order.
    jump_rows: []const i32 = &.{},
    /// Their line's height, as they're larger than the names.
    jump_row_height: i32 = 0,
};

/// The boxes names must keep clear of, inside the area they must keep to.
pub const Claims = struct {
    area: Rect,
    /// Borrows the caller's buffer; the first `count` are taken.
    boxes: []Rect,
    count: usize = 0,

    pub fn add(self: *Claims, box: Rect) void {
        self.boxes[self.count] = box;
        self.count += 1;
    }

    pub fn taken(self: *const Claims) []const Rect {
        return self.boxes[0..self.count];
    }

    /// Takes the first free spot around `x`,`y` at `clearance` from it; null when none is free or inside `area`.
    pub fn claim(self: *Claims, x: i32, y: i32, width: i32, line_height: i32, clearance: i32) ?Rect {
        const spots: LabelSpots = .around(x, y, width, line_height, clearance);
        return self.claimFirst(&.{ spots.below, spots.above, spots.right, spots.left });
    }

    /// Takes the first of `spots` that's free and inside `area`; null when none is.
    fn claimFirst(self: *Claims, spots: []const Rect) ?Rect {
        for (spots) |spot| {
            const padded: Rect = .{ .left = spot.left - LABEL_SIDE_GAP, .top = spot.top, .right = spot.right + LABEL_SIDE_GAP, .bottom = spot.bottom };
            if (!self.area.contains(spot) or padded.overlapsAny(self.taken())) continue;
            self.add(padded);
            return spot;
        }
        return null;
    }
};

/// The four places a name can go beside a point.
const LabelSpots = struct {
    below: Rect,
    above: Rect,
    right: Rect,
    left: Rect,

    fn around(x: i32, y: i32, width: i32, line_height: i32, clearance: i32) LabelSpots {
        const centered_left = x - @divTrunc(width, 2);
        const centered_top = y - @divTrunc(line_height, 2);
        return .{
            .below = .fromSized(.{ .left = centered_left, .top = y + clearance, .width = width, .height = line_height }),
            .above = .fromSized(.{ .left = centered_left, .top = y - clearance - line_height, .width = width, .height = line_height }),
            .right = .fromSized(.{ .left = x + clearance + EXIT_LABEL_GAP, .top = centered_top, .width = width, .height = line_height }),
            .left = .fromSized(.{ .left = x - clearance - EXIT_LABEL_GAP - width, .top = centered_top, .width = width, .height = line_height }),
        };
    }
};

/// A place to try a region's name, against the box around its systems.
const RegionLabelSpot = struct {
    side: Side,
    alignment: Alignment,
    /// Lines further out than the side itself, or down from the top inside it.
    step: i32 = 0,

    const Side = enum { above, below, left, right, inside_top, inside_bottom };
    const Alignment = enum { center, start, end };

    fn place(self: RegionLabelSpot, around: Rect, width: i32, line_height: i32) Rect {
        const left = switch (self.side) {
            .left => around.left - REGION_LABEL_GAP - self.step * line_height - width,
            .right => around.right + REGION_LABEL_GAP + self.step * line_height,
            .above, .below, .inside_top, .inside_bottom => self.aligned(around.left, around.right, width),
        };
        const top = switch (self.side) {
            .above => around.top - REGION_LABEL_GAP - (self.step + 1) * line_height,
            .below => around.bottom + REGION_LABEL_GAP + self.step * line_height,
            .left, .right => self.aligned(around.top, around.bottom, line_height),
            .inside_top => around.top + REGION_LABEL_GAP + self.step * line_height,
            .inside_bottom => around.bottom - REGION_LABEL_GAP - line_height,
        };
        return .fromSized(.{ .left = left, .top = top, .width = width, .height = line_height });
    }

    /// Where a name `length` long starts along the side from `start` to `end`.
    fn aligned(self: RegionLabelSpot, start: i32, end: i32, length: i32) i32 {
        return switch (self.alignment) {
            .center => @divTrunc(start + end - length, 2),
            .start => start,
            .end => end - length,
        };
    }
};

/// Which systems past the regions shown also show.
pub const Border = struct {
    /// Every system up to this many jumps past the regions shows; at most MAX_BORDER_JUMPS.
    jumps: u8 = 0,
    /// Systems just past the regions, each showing up to MAX_BORDER_JUMPS past them through it alone; any other is ignored.
    peered: [MAX_PEERED]SystemIndex = undefined,
    peered_count: usize = 0,

    pub fn peeredSlice(self: *const Border) []const SystemIndex {
        return self.peered[0..self.peered_count];
    }

    /// Past MAX_PEERED, leaves the rest out.
    pub fn addPeered(self: *Border, system: SystemIndex) void {
        if (self.peered_count == MAX_PEERED) return;
        self.peered[self.peered_count] = system;
        self.peered_count += 1;
    }

    fn eql(self: *const Border, other: *const Border) bool {
        return self.jumps == other.jumps and std.mem.eql(SystemIndex, self.peeredSlice(), other.peeredSlice());
    }
};

/// A gate between two systems shown.
pub const Edge = struct {
    first_index: NodeIndex,
    second_index: NodeIndex,
    kind: GateKind,
    /// How far its first and second ends pull its curve to the left going first to second, as shares of its length; alike for an even bow, 0 for straight.
    bends: [2]f32 = @splat(0),
};

/// An Ansiblex gate between two systems shown, drawn as an arc.
pub const Bridge = struct {
    first_index: NodeIndex,
    second_index: NodeIndex,
    /// As Edge.bends.
    bends: [2]f32,
};

/// A gate to a region not shown, drawn as a short stub pointing at the system it leads to.
pub const Exit = struct {
    from_index: NodeIndex,
    destination: SystemIndex,
    region: RegionIndex,
    x: i32,
    y: i32,
    /// Null when no spot was free.
    label: ?Rect = null,
};

/// Where a portal leads: a wormhole hub, which isn't on the map, or the far end of an Ansiblex gate, which isn't shown.
pub const PortalTarget = union(enum) {
    hub: wormholes.Hub,
    system: SystemIndex,

    pub fn eql(self: PortalTarget, other: PortalTarget) bool {
        return switch (self) {
            .hub => |hub| other == .hub and other.hub == hub,
            .system => |system| other == .system and other.system == system,
        };
    }

    /// One number per target, for hashing without the union's padding.
    pub fn key(self: PortalTarget) u32 {
        return switch (self) {
            .hub => |hub| @backingInt(hub),
            .system => |system| @as(u32, @backingInt(system)) + @as(u32, std.enums.values(wormholes.Hub).len),
        };
    }
};

/// A way off the map that isn't a gate, from a system shown, drawn as a short stub with where it leads, like an exit.
pub const Portal = struct {
    from_index: NodeIndex,
    target: PortalTarget,
    x: i32 = 0,
    y: i32 = 0,
    /// Null when no spot was free.
    label: ?Rect = null,
};

/// A circle around Range View's middle.
pub const Ring = struct {
    /// How far from the middle it is.
    light_years: f32,
    /// Whether it's the ship's range, rather than a step on the way out.
    is_range: bool,
    x: i32,
    y: i32,
    /// In pixels.
    radius: f32,
    /// Beside its line; null when no spot was free.
    label: ?Rect = null,
};

/// A band across Jump Tree, holding the systems `jumps` out from its origin.
pub const JumpRow = struct {
    jumps: usize,
    /// In pixels.
    top: i32,
    /// In pixels, where the next row starts.
    bottom: i32,
    /// Its number near its left and right ends; null where no spot was free.
    labels: [2]?Rect = @splat(null),
};

/// Orders places for a system's name by how many of its own gates run through them.
const OwnGates = struct {
    /// Borrowed for the sort.
    layout: *const Layout,
    index: NodeIndex,

    fn crossLess(self: OwnGates, first: Rect, second: Rect) bool {
        return self.crossings(first) < self.crossings(second);
    }

    fn crossings(self: OwnGates, box: Rect) usize {
        const node = &self.layout.nodes[self.index.toInt()];
        var count: usize = 0;
        var links = universe.neighbours(node.system);
        while (links.next()) |neighbour| {
            const other = &self.layout.nodes[(self.layout.nodeOf(neighbour) orelse continue).toInt()];
            count += @intFromBool(segmentCrosses(box, .{ .x = node.x, .y = node.y }, .{ .x = other.x, .y = other.y }));
        }
        return count;
    }
};

/// A system with a way to `target`, for setPortals.
pub const PortalEnd = struct {
    system: SystemIndex,
    target: PortalTarget,
};

/// Turns the units dividers are traced in into the map's.
const DividerFrame = struct {
    origin: Vector = @splat(0),
    unit: Vector = @splat(1),

    fn placeOf(self: DividerFrame, traced: Vector) Vector {
        return self.origin + traced * self.unit;
    }
};

/// The straight pieces the dividers are drawn as, one after another, in sub-pixels.
pub const DividerPieces = struct {
    /// Borrowed; outlives the pieces.
    layout: *const Layout,
    frame: DividerFrame,
    pieces_per_span: usize,
    line_index: usize = 0,
    /// Within the line.
    piece_index: usize = 0,

    pub const Piece = struct {
        from: [2]f32,
        to: [2]f32,
        /// Straight on from its line's end, far past the panel's edge.
        is_run_off: bool = false,
        /// 1 between the regions, falling to 0 past them, for lines that fade out there.
        presence: f32,
    };

    pub fn next(self: *DividerPieces) ?Piece {
        const dividers = &self.layout.dividers;
        while (self.line_index < dividers.line_count) {
            const line = dividers.lines[self.line_index];
            const curve_count = line.spanCount() * self.pieces_per_span;
            const index = self.piece_index;
            self.piece_index += 1;
            if (index < curve_count) {
                const start = self.progressAt(index);
                const end = self.progressAt(index + 1);
                return .{ .from = self.pixelsOf(dividers.placeAt(line, start)), .to = self.pixelsOf(dividers.placeAt(line, end)), .presence = line.presenceAt((start + end) / 2) };
            }
            // After its curve, each end that runs off the map.
            if (index < curve_count + 2) {
                const run = dividers.runOff(line, index - curve_count) orelse continue;
                return .{ .from = self.pixelsOf(run[0]), .to = self.pixelsOf(run[1]), .is_run_off = true, .presence = 0 };
            }
            self.line_index += 1;
            self.piece_index = 0;
        }
        return null;
    }

    fn pixelsOf(self: *const DividerPieces, traced: Vector) Vector {
        return self.layout.fit.placeOf(self.frame.placeOf(traced));
    }

    fn progressAt(self: *const DividerPieces, piece_index: usize) f32 {
        return @as(f32, @floatFromInt(piece_index)) / @as(f32, @floatFromInt(self.pieces_per_span));
    }
};

/// A few regions together, or a system map; gathered again when what it holds changes, placed again when the area, view or `has_dividers` does.
pub const Layout = struct {
    regions: Regions = .{},
    /// Its systems show in place of `regions`, as one group with no borders, exits or dividers.
    system_map: ?SystemMap = null,
    /// The systems past `regions` it names show too, beside the gates leading in.
    border: Border = .{},
    /// Whether the regions fit into each other's empty space, rather than each keeping its box REGION_GAP from the others'.
    is_compact: bool = true,
    /// Borrowed, and read only by build: where the systems sit in place of CCP's map, for the same spreadKey.
    spread: ?*const Spread = null,
    /// Whether lines divide the regions; `dividers` is out of date while they don't.
    has_dividers: bool = false,
    /// The region of each of `regions`, then of each piece of border systems joined by their own gates, nearest first; a region can have several pieces.
    groups: [MAX_GROUPS]RegionIndex = undefined,
    group_count: usize = 0,
    /// How far each group's diagram moved from CCP's place for it, by its place in `groups`.
    offsets: [MAX_GROUPS]MapPoint = @splat(.{ .x = 0, .y = 0 }),
    /// Around each group's systems, by its place in `groups`.
    region_areas: [MAX_GROUPS]Rect = undefined,
    /// Each group's name, by its place in `groups`; null until placeRegionLabels, while one group shows, or with no room.
    region_labels: [MAX_GROUPS]?Rect = @splat(null),
    area: Rect = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
    /// A system zoomed off the area stays in `nodes`, with no label.
    view: View = .{},
    nodes: [MAX_NODES]Node = undefined,
    node_count: usize = 0,
    /// Where the border systems start in `nodes`, after those in `regions`.
    border_start: usize = 0,
    edges: [MAX_EDGES]Edge = undefined,
    edge_count: usize = 0,
    exits: [MAX_EXITS]Exit = undefined,
    exit_count: usize = 0,
    /// Range View's, from the middle out.
    rings: [MAX_RINGS]Ring = undefined,
    ring_count: usize = 0,
    /// Jump Tree's, from the origin's down.
    jump_rows: [MAX_JUMP_ROWS]JumpRow = undefined,
    jump_row_count: usize = 0,
    /// Whether `nodes`, `edges` and `exits` hold those of `regions` or `system_map`, which a pan or zoom keeps; false before the first build.
    has_gathered: bool = false,
    /// The system map they were gathered for.
    gathered_map: ?SystemMap = null,
    /// The border they were gathered for.
    gathered_border: Border = .{},
    /// The `is_compact` they were gathered for.
    was_compact: bool = true,
    /// The key of the `spread` they were gathered with; null for none.
    gathered_spread: ?u64 = null,
    /// The pixels to one of CCP's map units at full fit, which the gates and bridges were last bent for; 0 before that.
    fitted_scale: f32 = 0,
    /// Each node's point on CCP's map, shifted by its group's offset, or its place on `system_map`, in `nodes` order.
    points: [MAX_NODES]MapPoint = undefined,
    /// Each node's place in `groups`, in `nodes` order.
    node_groups: [MAX_NODES]u8 = undefined,
    /// What fills the area at full fit: every node's point, and the rest of `system_map`'s circle or rows.
    bounds: Bounds = .{},
    /// Around each group's points, by its place in `groups`.
    region_bounds: [MAX_GROUPS]Bounds = @splat(.{}),
    /// From CCP's map, with each group's offset, to pixels; set by build.
    fit: Fit = undefined,
    /// Between `regions`, in dividerFrame's units.
    dividers: Dividers = .{},
    /// Whether `dividers` are those of the systems gathered.
    has_traced_dividers: bool = false,
    /// Which of `regions` each group shares a side of the dividers, or a part of a spread map, with, by its place in `groups`; set by placeGroupsInSlots.
    group_slots: [MAX_GROUPS]u8 = undefined,
    /// Which way each exit points on CCP's map, as a unit step, by its place in `exits`.
    exit_steps: [MAX_EXITS]Vector = undefined,
    /// Set by setPortals, and dropped when the systems are gathered again.
    portals: [MAX_PORTALS]Portal = undefined,
    portal_count: usize = 0,
    /// Which way each portal points, as a unit step, by its place in `portals`.
    portal_steps: [MAX_PORTALS]Vector = undefined,
    /// Set by setBridges, and dropped when the systems are gathered again.
    bridges: [evestars.MAX_BRIDGES]Bridge = undefined,
    bridge_count: usize = 0,
    /// Those in `regions` before the border systems, each most connected first, for placeLabels; `system_map`'s origin goes before all.
    label_order: [MAX_NODES]NodeIndex = undefined,
    /// Each system's place in `nodes`, or NO_NODE; a lookup, as the panel asks for it per client and mark each frame.
    node_index: [universe.SYSTEM_INDEX_COUNT]u16 = @splat(NO_NODE),

    /// `regions` holds at least one; labels stay unplaced until placeLabels.
    pub fn build(self: *Layout, regions: Regions, area: Rect) void {
        const is_gathered = self.isGatheredFor(regions, area);
        self.area = area;
        if (!is_gathered) self.gather(regions);
        self.region_labels = @splat(null);

        self.fit = self.bounds.fitTo(area);
        self.fit.view = self.view;
        self.placeNodes();
        for (self.region_bounds[0..self.group_count], self.region_areas[0..self.group_count]) |shown, *region_area| region_area.* = self.fit.boxOf(shown);
        if (self.fit.scale != self.fitted_scale) self.bendLines(self.fit.scale);
        if (self.has_dividers and !self.has_traced_dividers) self.traceDividers();
        self.placeExits();
        self.placePortals();
        self.placeRings();
        self.placeJumpRows();
    }

    /// Replaces the portals with `ends`, leaving out those not shown; drops their labels until placeLabels.
    pub fn setPortals(self: *Layout, ends: []const PortalEnd) void {
        self.portal_count = 0;
        for (ends) |end| {
            if (self.portal_count == MAX_PORTALS) break;
            const from = self.nodeOf(end.system) orelse continue;
            if (self.hasPortal(from, end.target)) continue;
            self.portal_steps[self.portal_count] = switch (end.target) {
                .hub => self.freestStep(from),
                // CCP's directions mean nothing among a tree's rows, or once spread.
                .system => |system| if (self.shownTree() != null or self.gathered_spread != null) self.freestStep(from) else stepToward(universe.systemInfo(end.system), universe.systemInfo(system)),
            };
            self.portals[self.portal_count] = .{ .from_index = from, .target = end.target };
            self.portal_count += 1;
        }
        self.placePortals();
    }

    /// Replaces the bridges with `bridges`, at most evestars.MAX_BRIDGES, leaving out those with an end not shown.
    pub fn setBridges(self: *Layout, bridges: []const evestars.Bridge) void {
        var count: usize = 0;
        for (bridges) |bridge| {
            const from = self.nodeOf(bridge.from) orelse continue;
            const to = self.nodeOf(bridge.to) orelse continue;
            // Always in the same order, so one gate each way makes a single arc.
            const first: NodeIndex = .fromInt(@min(from.toInt(), to.toInt()));
            const second: NodeIndex = .fromInt(@max(from.toInt(), to.toInt()));
            const slot = &self.bridges[count];
            // Kept, as the panel sets the same ones every frame.
            const is_held = count < self.bridge_count and slot.first_index == first and slot.second_index == second;
            if (!is_held) slot.* = .{ .first_index = first, .second_index = second, .bends = self.bridgeBends(first, second) };
            count += 1;
        }
        self.bridge_count = count;
    }

    /// The nearest portal within reach of the cursor.
    pub fn portalAt(self: *const Layout, x: i32, y: i32) ?PortalIndex {
        const index = nearestInReach(Portal, self.portals[0..self.portal_count], x, y) orelse return null;
        return .fromInt(index);
    }

    /// The portal whose name, with its padding, is under the cursor; placed labels never overlap, so the first is the only one.
    pub fn portalLabelAt(self: *const Layout, x: i32, y: i32) ?PortalIndex {
        for (self.portals[0..self.portal_count], 0..) |portal, index| {
            const label = portal.label orelse continue;
            if (chipBox(label).containsPoint(.{ .x = x, .y = y })) return .fromInt(index);
        }
        return null;
    }

    /// Greedily, the most connected systems first, then exits and portals, `clearance` from their systems, inside `label_area`.
    /// `covered`: what floats over the map; only the first MAX_COVERED count.
    pub fn placeLabels(self: *Layout, label_area: Rect, covered: []const Rect, sizes: LabelSizes, line_height: i32, clearance: i32) void {
        var taken: [TAKEN_CAPACITY]Rect = undefined;
        var claims: Claims = .{ .area = label_area, .boxes = &taken };
        takeCovered(&claims, covered);
        self.takeDividers(&claims);
        self.takeMarkers(&claims);
        // A system map's origin, then its rings or rows, as the rest say little without them.
        const leading_count: usize = @intFromBool(self.system_map != null);
        self.labelNodes(&claims, self.label_order[0..leading_count], sizes, line_height, clearance);
        self.labelRings(&claims, sizes.rings, line_height);
        self.labelJumpRows(&claims, sizes.jump_rows, sizes.jump_row_height);
        self.labelNodes(&claims, self.label_order[leading_count..self.node_count], sizes, line_height, clearance);
        self.labelExits(&claims, sizes.exits, line_height);
        for (self.portals[0..self.portal_count], sizes.portals[0..self.portal_count]) |*portal, width| {
            portal.label = claims.claim(portal.x, portal.y, width, line_height, NODE_CLEARANCE);
        }
    }

    /// After placeLabels, while several groups show: by each group, the first clear spot inside `label_area`, else the least crowded.
    /// `covered`: kept clear of, like the systems, names, exits and gates.
    /// `widths`: by place in `groups`.
    pub fn placeRegionLabels(self: *Layout, label_area: Rect, covered: []const Rect, widths: []const i32, line_height: i32) void {
        if (self.group_count < 2) return;
        var taken: [TAKEN_CAPACITY + MAX_GROUPS]Rect = undefined;
        var claims: Claims = .{ .area = label_area, .boxes = &taken };
        takeCovered(&claims, covered);
        self.takeMarkers(&claims);
        for (self.nodes[0..self.node_count]) |node| {
            claims.add(node.label orelse continue);
        }
        for (self.exits[0..self.exit_count]) |exit| {
            claims.add(chipBox(exit.label orelse continue));
        }
        for (self.portals[0..self.portal_count]) |portal| {
            claims.add(chipBox(portal.label orelse continue));
        }
        for (widths[0..self.group_count], self.region_labels[0..self.group_count], 0..) |width, *region_label, group| {
            region_label.* = self.leastCrowdedSpot(label_area, group, width, line_height, claims.taken());
            claims.add(region_label.* orelse continue);
        }
    }

    /// The nearest system within reach of the cursor.
    pub fn nodeAt(self: *const Layout, x: i32, y: i32) ?NodeIndex {
        const index = nearestInReach(Node, self.nodes[0..self.node_count], x, y) orelse return null;
        return .fromInt(index);
    }

    /// The system whose name is under the cursor; placed labels never overlap, so the first is the only one.
    pub fn labelAt(self: *const Layout, x: i32, y: i32) ?NodeIndex {
        for (self.nodes[0..self.node_count], 0..) |node, index| {
            const label = node.label orelse continue;
            if (label.containsPoint(.{ .x = x, .y = y })) return .fromInt(index);
        }
        return null;
    }

    /// The exit whose name, with its padding, is under the cursor; placed labels never overlap, so the first is the only one.
    pub fn exitLabelAt(self: *const Layout, x: i32, y: i32) ?ExitIndex {
        for (self.exits[0..self.exit_count], 0..) |exit, index| {
            const label = exit.label orelse continue;
            if (chipBox(label).containsPoint(.{ .x = x, .y = y })) return .fromInt(index);
        }
        return null;
    }

    /// `regions`, then the regions the border systems lie in.
    pub fn groupRegions(self: *const Layout) []const RegionIndex {
        return self.groups[0..self.group_count];
    }

    /// Whether the node at `index` is a border system, outside `regions`.
    pub fn isBorder(self: *const Layout, index: NodeIndex) bool {
        return index.toInt() >= self.border_start;
    }

    /// The region whose name is under the cursor, else the one with the system nearest it; null with no systems.
    pub fn regionNear(self: *const Layout, x: i32, y: i32) ?RegionIndex {
        for (self.region_labels[0..self.group_count], self.groupRegions()) |region_label, region| {
            const label = region_label orelse continue;
            if (label.containsPoint(.{ .x = x, .y = y })) return region;
        }
        const nearest = self.nearestNode(.{ .x = x, .y = y }) orelse return null;
        return universe.systemInfo(self.nodes[nearest.toInt()].system).region;
    }

    /// The nearest exit within reach of the cursor.
    pub fn exitAt(self: *const Layout, x: i32, y: i32) ?ExitIndex {
        const index = nearestInReach(Exit, self.exits[0..self.exit_count], x, y) orelse return null;
        return .fromInt(index);
    }

    pub fn nodeOf(self: *const Layout, system: SystemIndex) ?NodeIndex {
        const index = self.node_index[system.toInt()];
        if (index == NO_NODE) return null;
        return .fromInt(index);
    }

    /// One number for the systems that `regions` show with `border`, whatever order either's were picked in; from CCP's IDs, so it can be saved.
    pub fn spreadKey(regions: *const Regions, border: *const Border) u64 {
        var region_ids: [MAX_REGIONS]u32 = undefined;
        // Only those that show something here, so peering past another region's border changes nothing.
        var peered_ids: [MAX_PEERED]u32 = undefined;
        var peered_count: usize = 0;
        for (border.peeredSlice()) |system| {
            if (!regions.isJustPast(system)) continue;
            peered_ids[peered_count] = universe.systemInfo(system).id;
            peered_count += 1;
        }
        std.mem.sort(u32, peered_ids[0..peered_count], {}, std.sort.asc(u32));
        var hasher: std.hash.Wyhash = .init(0);
        hasher.update(std.mem.sliceAsBytes(regions.sortedIds(&region_ids)));
        hasher.update(std.mem.asBytes(&border.jumps));
        hasher.update(std.mem.sliceAsBytes(peered_ids[0..peered_count]));
        return hasher.final();
    }

    /// CCP's IDs of the systems shown, in the order describe gives them; borrows `buffer`.
    pub fn systemIds(self: *const Layout, buffer: *[MAX_NODES]u32) []const u32 {
        const ids = buffer[0..self.node_count];
        for (ids, self.nodes[0..self.node_count]) |*id, node| id.* = universe.systemInfo(node.system).id;
        return ids;
    }

    /// Fills `network` with the systems and gates shown, for spreading; only while they sit on CCP's map.
    pub fn describe(self: *Layout, network: *spreading.Network) void {
        self.placeGroupsInSlots();
        network.system_count = self.node_count;
        network.region_count = self.regions.count;
        network.gate_count = self.edge_count;
        const low = vectorOfPoint(.{ .x = self.bounds.min_x, .y = self.bounds.min_y });
        const size = @max(Vector{ 1, 1 }, self.bounds.size());
        for (self.points[0..self.node_count], self.node_groups[0..self.node_count], network.starts[0..self.node_count], network.homes[0..self.node_count]) |point, group, *start, *home| {
            start.* = (vectorOfPoint(point) - low) / size;
            home.* = self.group_slots[group];
        }
        for (self.edges[0..self.edge_count], network.gates[0..self.edge_count]) |edge, *gate| gate.* = .{ @intCast(edge.first_index.toInt()), @intCast(edge.second_index.toInt()) };
    }

    /// Empty without dividers.
    pub fn dividerPieces(self: *const Layout) DividerPieces {
        return self.dividerPiecesOf(DIVIDER_PIECE_LENGTH);
    }

    /// Along `edge` as straight pieces joining the points, curved by its bends; `buffer` holds what's returned.
    pub fn edgePoints(self: *const Layout, edge: Edge, buffer: *[CURVE_SEGMENTS + 1]geometry.Point) []const geometry.Point {
        return self.curvePoints(edge.first_index, edge.second_index, edge.bends, buffer);
    }

    /// As edgePoints, along a route's jump between two nodes: by the gate joining them, else the bridge, else straight.
    pub fn jumpPoints(self: *const Layout, from: NodeIndex, to: NodeIndex, buffer: *[CURVE_SEGMENTS + 1]geometry.Point) []const geometry.Point {
        if (self.edgeBetween(from, to)) |edge| return self.edgePoints(edge, buffer);
        const bridge = self.bridgeBetween(from, to) orelse return self.curvePoints(from, to, @splat(0), buffer);
        return self.curvePoints(bridge.first_index, bridge.second_index, bridge.bends, buffer);
    }

    /// Where `bridge` is `progress` of the way along, from 0 to 1, in sub-pixels.
    pub fn bridgePlace(self: *const Layout, bridge: Bridge, progress: f32) [2]f32 {
        return self.curvePlace(bridge.first_index, bridge.second_index, bridge.bends, progress);
    }

    fn hasPortal(self: *const Layout, from: NodeIndex, target: PortalTarget) bool {
        for (self.portals[0..self.portal_count]) |portal| {
            if (portal.from_index == from and portal.target.eql(target)) return true;
        }
        return false;
    }

    /// The middle of the widest gap between the ways the node at `from`'s gates, exits and portals leave it on the map; up with none.
    fn freestStep(self: *const Layout, from: NodeIndex) Vector {
        var angles: [MAX_LINKS + MAX_PORTALS]f32 = undefined;
        var count: usize = 0;
        const system = self.nodes[from.toInt()].system;
        const info = universe.systemInfo(system);
        var links = universe.neighbours(system);
        while (links.next()) |neighbour| {
            if (count == MAX_LINKS) break;
            const other = universe.systemInfo(neighbour);
            var delta: Vector = .{ @floatFromInt(@as(i32, other.x) - info.x), @floatFromInt(@as(i32, other.y) - info.y) };
            if (self.system_map != null or self.gathered_spread != null) {
                // Gates further out than a system map shows aren't drawn, and a spread map's exits are counted below.
                const shown = self.nodeOf(neighbour) orelse continue;
                delta = vectorOfPoint(self.points[shown.toInt()]) - vectorOfPoint(self.points[from.toInt()]);
            }
            if (lengthOf(delta) == 0) continue;
            angles[count] = std.math.atan2(delta[1], delta[0]);
            count += 1;
        }
        for (self.portals[0..self.portal_count], self.portal_steps[0..self.portal_count]) |portal, step| {
            if (portal.from_index != from) continue;
            angles[count] = std.math.atan2(step[1], step[0]);
            count += 1;
        }
        if (self.gathered_spread != null) {
            for (self.exits[0..self.exit_count], self.exit_steps[0..self.exit_count]) |exit, step| {
                if (exit.from_index != from) continue;
                angles[count] = std.math.atan2(step[1], step[0]);
                count += 1;
            }
        }
        if (count == 0) return .{ 0, -1 };
        std.mem.sort(f32, angles[0..count], {}, std.sort.asc(f32));
        // The gap past the last wraps round to the first.
        var best_start = angles[count - 1];
        var best_size = angles[0] + 2 * std.math.pi - angles[count - 1];
        for (angles[0 .. count - 1], angles[1..count]) |start, end| {
            if (end - start <= best_size) continue;
            best_start = start;
            best_size = end - start;
        }
        const middle = best_start + best_size / 2;
        return .{ @cos(middle), @sin(middle) };
    }

    /// Each a short step from its system, like an exit.
    fn placePortals(self: *Layout) void {
        for (self.portals[0..self.portal_count], self.portal_steps[0..self.portal_count]) |*portal, step| {
            const node = self.nodes[portal.from_index.toInt()];
            portal.x = node.x + @as(i32, @intFromFloat(@round(step[0] * EXIT_LENGTH)));
            portal.y = node.y + @as(i32, @intFromFloat(@round(step[1] * EXIT_LENGTH)));
            portal.label = null;
        }
    }

    /// Null when no spot lies inside `label_area`, or none is clear beside a spread map's border piece.
    fn leastCrowdedSpot(self: *const Layout, label_area: Rect, group: usize, width: i32, line_height: i32, taken: []const Rect) ?Rect {
        const alignments = std.enums.values(RegionLabelSpot.Alignment);
        const region_area = self.region_areas[group];
        const is_spread = self.gathered_spread != null;
        // Past a spread region's sides lie the next ones, so its name can need a line among its own systems.
        const inner_line_count: usize = if (is_spread) @intCast(@divTrunc(region_area.height(), line_height)) else 0;
        var best: ?Rect = null;
        var best_crowding: usize = std.math.maxInt(usize);
        for (0..REGION_LABEL_SPOTS.len + inner_line_count * alignments.len) |index| {
            if (index == REGION_LABEL_SPOTS.len and best_crowding < COVERING_COST) break;
            const spot: RegionLabelSpot = if (index < REGION_LABEL_SPOTS.len) REGION_LABEL_SPOTS[index] else blk: {
                const inner_index = index - REGION_LABEL_SPOTS.len;
                break :blk .{ .side = .inside_top, .alignment = alignments[inner_index % alignments.len], .step = @intCast(inner_index / alignments.len + 1) };
            };
            const box = spot.place(region_area, width, line_height);
            if (!label_area.contains(box)) continue;
            var crowding = self.crowdingAt(box, taken, best_crowding);
            if (crowding < best_crowding and (self.has_dividers or is_spread) and !self.isOnOwnSide(box, group)) crowding += COVERING_COST;
            if (crowding >= best_crowding) continue;
            best = box;
            best_crowding = crowding;
            if (crowding == 0) break;
        }
        // A piece past the border has little room once spread, and no name is better than one over a system's.
        if (is_spread and group >= self.regions.count and best_crowding >= COVERING_COST) return null;
        return best;
    }

    /// Whether `box` lies among `group`'s systems, and wholly on its side of the dividers.
    fn isOnOwnSide(self: *const Layout, box: Rect, group: usize) bool {
        const nearest = self.nearestNode(box.center()) orelse return true;
        if (self.group_slots[self.node_groups[nearest.toInt()]] != self.group_slots[group]) return false;
        var pieces = self.dividerPieces();
        while (pieces.next()) |piece| {
            if (segmentCrosses(box, pixelAt(piece.from), pixelAt(piece.to))) return false;
        }
        return true;
    }

    /// What `box` touches, each of `taken` at COVERING_COST and each gate at one, counted up to `limit`, past which it can't win.
    fn crowdingAt(self: *const Layout, box: Rect, taken: []const Rect, limit: usize) usize {
        var count: usize = 0;
        for (taken) |other| {
            if (box.overlaps(other)) count += COVERING_COST;
        }
        for (self.exits[0..self.exit_count]) |exit| {
            if (count >= limit) return count;
            const node = self.nodes[exit.from_index.toInt()];
            if (segmentCrosses(box, .{ .x = node.x, .y = node.y }, .{ .x = exit.x, .y = exit.y })) count += 1;
        }
        for (self.edges[0..self.edge_count]) |edge| {
            if (count >= limit) return count;
            const first = self.nodes[edge.first_index.toInt()];
            const second = self.nodes[edge.second_index.toInt()];
            const along = vectorOf(second) - vectorOf(first);
            // A curve strays at most half its larger bend off the line, and a pixel more in rounding.
            const stray: i32 = @as(i32, @intFromFloat(@ceil(@max(@abs(edge.bends[0]), @abs(edge.bends[1])) * lengthOf(along) / 2))) + 1;
            const reach: Rect = .{
                .left = @min(first.x, second.x) - stray,
                .top = @min(first.y, second.y) - stray,
                .right = @max(first.x, second.x) + stray,
                .bottom = @max(first.y, second.y) + stray,
            };
            if (!box.overlaps(reach)) continue;
            var point_buffer: [CURVE_SEGMENTS + 1]geometry.Point = undefined;
            const points = self.edgePoints(edge, &point_buffer);
            for (points[0 .. points.len - 1], points[1..]) |from, to| {
                if (!segmentCrosses(box, from, to)) continue;
                count += 1;
                break;
            }
        }
        return count;
    }

    /// However far off; null with no systems.
    fn nearestNode(self: *const Layout, point: geometry.Point) ?NodeIndex {
        var nearest: ?NodeIndex = null;
        var nearest_distance: i64 = std.math.maxInt(i64);
        for (self.nodes[0..self.node_count], 0..) |node, index| {
            const distance = distanceSquared(point.x, point.y, node.x, node.y);
            if (distance >= nearest_distance) continue;
            nearest_distance = distance;
            nearest = .fromInt(index);
        }
        return nearest;
    }

    /// The gate between two nodes, either way round; searched linearly, as a route asks this once a jump.
    fn edgeBetween(self: *const Layout, first: NodeIndex, second: NodeIndex) ?Edge {
        for (self.edges[0..self.edge_count]) |edge| {
            if ((edge.first_index == first and edge.second_index == second) or (edge.first_index == second and edge.second_index == first)) return edge;
        }
        return null;
    }

    /// Either way round; searched linearly, as edgeBetween is.
    fn bridgeBetween(self: *const Layout, first: NodeIndex, second: NodeIndex) ?Bridge {
        for (self.bridges[0..self.bridge_count]) |bridge| {
            if ((bridge.first_index == first and bridge.second_index == second) or (bridge.first_index == second and bridge.second_index == first)) return bridge;
        }
        return null;
    }

    fn isGatheredFor(self: *const Layout, regions: Regions, area: Rect) bool {
        if (!self.has_gathered) return false;
        if (self.system_map) |*wanted| {
            const gathered = if (self.gathered_map) |*shown| shown else return false;
            if (!gathered.eql(wanted)) return false;
            // Jump Tree fills its area, so another shape spaces it out anew.
            return self.shownTree() == null or std.meta.eql(self.area.size(), area.size());
        }
        const wanted_spread = if (self.spread) |spread| spread.key else null;
        if (self.gathered_spread != wanted_spread) return false;
        // A spread map fills its area too.
        if (self.gathered_spread != null and !std.meta.eql(self.area.size(), area.size())) return false;
        return self.gathered_map == null and self.was_compact == self.is_compact and self.gathered_border.eql(&self.border) and std.mem.eql(RegionIndex, self.regions.slice(), regions.slice());
    }

    /// The systems and gates on `system_map`, or among `regions` and their border systems, and each system's place, none of which a pan or zoom changes.
    fn gather(self: *Layout, regions: Regions) void {
        self.clearNodes();
        self.regions = regions;
        self.has_gathered = true;
        self.gathered_map = self.system_map;
        self.gathered_border = self.border;
        self.was_compact = self.is_compact;
        const last_spread = self.gathered_spread;
        self.gathered_spread = null;
        self.fitted_scale = 0;
        self.offsets = @splat(.{ .x = 0, .y = 0 });
        self.bounds = .{};
        self.region_bounds = @splat(.{});
        if (self.system_map) |*shown| self.gatherSystemMap(shown) else self.gatherRegions();
        // The same spread in another area stretches its dividers with it.
        if (self.gathered_spread == null or self.gathered_spread != last_spread) self.has_traced_dividers = false;
        for (0..self.node_count) |index| {
            var links = universe.neighbours(self.nodes[index].system);
            while (links.next()) |neighbour| self.addGate(.fromInt(index), neighbour);
        }
        if (self.gathered_spread != null) self.aimExits();
        self.sortLabelOrder();
    }

    fn gatherRegions(self: *Layout) void {
        const regions = self.regions.slice();
        @memcpy(self.groups[0..regions.len], regions);
        self.group_count = regions.len;
        self.offsets[0..MAX_REGIONS].* = if (self.is_compact) packing.regionOffsets(regions) else spacedOffsets(regions);
        for (0..universe.SYSTEM_INDEX_COUNT) |index| {
            const system: SystemIndex = .fromInt(index);
            const slot = self.regions.indexOf(universe.systemInfo(system).region) orelse continue;
            self.addNode(system, slot);
        }
        self.border_start = self.node_count;
        self.gatherBorder();
        if (self.spread) |spread| self.takeSpread(spread);
    }

    /// Moves every node to its place in `spread`, stretched over the whole area.
    fn takeSpread(self: *Layout, spread: *const Spread) void {
        std.debug.assert(spread.system_count == self.node_count);
        // While they're still where describe had them.
        self.placeGroupsInSlots();
        self.gathered_spread = spread.key;
        self.fillArea();
        self.region_bounds = @splat(.{});
        const low = vectorOfPoint(.{ .x = self.bounds.min_x, .y = self.bounds.min_y });
        for (self.points[0..self.node_count], self.node_groups[0..self.node_count], spread.places[0..self.node_count]) |*point, group, place| {
            const moved = @round(low + place * self.bounds.size());
            point.* = .{ .x = @intFromFloat(moved[0]), .y = @intFromFloat(moved[1]) };
            self.region_bounds[group].include(point.*);
        }
    }

    /// Lays the map out in the area's own pixels, so the bounds that fit exactly are the area less the margin fitTo keeps.
    fn fillArea(self: *Layout) void {
        const room = self.area.size();
        self.bounds = .{};
        self.bounds.include(.{ .x = MARGIN * jump_tree.UNITS_PER_PIXEL, .y = MARGIN * jump_tree.UNITS_PER_PIXEL });
        self.bounds.include(.{ .x = (room.width - MARGIN) * jump_tree.UNITS_PER_PIXEL, .y = (room.height - MARGIN) * jump_tree.UNITS_PER_PIXEL });
    }

    /// Points each exit away from its system's gates and earlier exits, as CCP's directions mean nothing once spread.
    fn aimExits(self: *Layout) void {
        const count = self.exit_count;
        self.exit_count = 0;
        for (self.exits[0..count], self.exit_steps[0..count]) |exit, *step| {
            step.* = self.freestStep(exit.from_index);
            self.exit_count += 1;
        }
    }

    fn gatherSystemMap(self: *Layout, shown: *const SystemMap) void {
        self.groups[0] = universe.systemInfo(shown.origin()).region;
        self.group_count = 1;
        switch (shown.*) {
            .range => |*reach| self.gatherReach(reach),
            .tree => |*tree| self.gatherTree(tree),
        }
        self.border_start = self.node_count;
    }

    fn gatherReach(self: *Layout, reach: *const Reach) void {
        var buffer: [range_view.MAX_SYSTEMS + 1]range_view.Place = undefined;
        for (range_view.place(reach, &buffer)) |placed| self.addNodeAt(placed.system, placed.point, 0);
        // The whole circle fits, with its middle in the area's, however few systems it holds.
        const edge: i32 = @intFromFloat(@round(jump_range.rangeLightYears(reach.ship) * range_view.UNITS_PER_LIGHT_YEAR));
        self.bounds.include(.{ .x = -edge, .y = -edge });
        self.bounds.include(.{ .x = edge, .y = edge });
    }

    fn gatherTree(self: *Layout, tree: *const JumpTree) void {
        const room = self.area.size();
        var buffer: [jump_tree.MAX_SYSTEMS]MapPoint = undefined;
        for (tree.slice(), jump_tree.place(tree, room, &buffer)) |system, point| self.addNodeAt(system, point, 0);
        self.fillArea();
    }

    /// Null while Jump Tree is closed.
    fn shownTree(self: *const Layout) ?*const JumpTree {
        const shown = if (self.system_map) |*shown| shown else return null;
        return if (shown.* == .tree) &shown.tree else null;
    }

    /// Null while Range View is closed.
    fn shownReach(self: *const Layout) ?*const Reach {
        const shown = if (self.system_map) |*shown| shown else return null;
        return if (shown.* == .range) &shown.range else null;
    }

    /// The systems `border` names, nearest first until the limits, in pieces joined by their region's own gates, each placed in turn.
    fn gatherBorder(self: *Layout) void {
        if (self.border.jumps == 0 and self.border.peered_count == 0) return;
        var distances: universe.Distances = undefined;
        self.measureBorder(&distances);

        var is_gathered: universe.SystemSet = .empty;
        var systems: [MAX_BORDER_SYSTEMS]SystemIndex = undefined;
        var count: usize = 0;
        gathering: for (1..MAX_BORDER_JUMPS + 1) |jumps| {
            for (distances, 0..) |distance, index| {
                if (distance != jumps) continue;
                if (count == MAX_BORDER_SYSTEMS) break :gathering;
                systems[count] = .fromInt(index);
                is_gathered.set(index);
                count += 1;
            }
        }

        // Each piece starts from its nearest system, so whatever leads into it is placed first.
        var is_grouped: universe.SystemSet = .empty;
        var members: [MAX_BORDER_SYSTEMS]SystemIndex = undefined;
        for (systems[0..count]) |first| {
            if (is_grouped.isSet(first.toInt()) or self.group_count == MAX_GROUPS) continue;
            const region = universe.systemInfo(first).region;
            members[0] = first;
            is_grouped.set(first.toInt());
            var member_count: usize = 1;
            var next: usize = 0;
            while (next < member_count) : (next += 1) {
                var links = universe.neighbours(members[next]);
                while (links.next()) |neighbour| {
                    if (!is_gathered.isSet(neighbour.toInt()) or is_grouped.isSet(neighbour.toInt())) continue;
                    if (universe.systemInfo(neighbour).region != region) continue;
                    members[member_count] = neighbour;
                    is_grouped.set(neighbour.toInt());
                    member_count += 1;
                }
            }
            self.groups[self.group_count] = region;
            self.group_count += 1;
            self.placeBorderGroup(self.group_count - 1, members[0..member_count]);
        }
    }

    /// Jumps from `regions` to each system `border` shows, through the peered systems as well as any way within its jumps; UNREACHED for the rest.
    fn measureBorder(self: *const Layout, distances: *universe.Distances) void {
        var starts: [MAX_NODES]SystemIndex = undefined;
        var shown: universe.SystemSet = .empty;
        for (self.nodes[0..self.node_count], starts[0..self.node_count]) |node, *start| {
            start.* = node.system;
            shown.set(node.system.toInt());
        }
        universe.measureDistancesFrom(starts[0..self.node_count], self.border.jumps, &.empty, distances);
        if (self.border.peered_count == 0) return;

        var peered: [MAX_PEERED]SystemIndex = undefined;
        var peered_count: usize = 0;
        for (self.border.peeredSlice()) |system| {
            if (!self.regions.isJustPast(system)) continue;
            peered[peered_count] = system;
            peered_count += 1;
        }
        // Kept out of the regions, so it can't come back out by another of their gates.
        var through: universe.Distances = undefined;
        universe.measureDistancesFrom(peered[0..peered_count], MAX_BORDER_JUMPS - 1, &shown, &through);
        for (distances, through) |*distance, peered_distance| {
            if (peered_distance != universe.UNREACHED) distance.* = @min(distance.*, peered_distance + 1);
        }
    }

    /// Adds `members`, a piece of border systems, out past the systems whose gates lead in, clear of every node and piece so far.
    fn placeBorderGroup(self: *Layout, group: usize, members: []const SystemIndex) void {
        var shown: Bounds = .{};
        for (self.region_bounds[0..self.regions.count]) |region_bounds| {
            shown.include(.{ .x = region_bounds.min_x, .y = region_bounds.min_y });
            shown.include(.{ .x = region_bounds.max_x, .y = region_bounds.max_y });
        }
        var own_bounds: Bounds = .{};
        var offset_sum: Vector = @splat(0);
        var direction: Vector = @splat(0);
        var crossing_count: usize = 0;
        for (members) |system| {
            const info = universe.systemInfo(system);
            own_bounds.include(.{ .x = info.x, .y = info.y });
            var links = universe.neighbours(system);
            while (links.next()) |neighbour| {
                const from = (self.nodeOf(neighbour) orelse continue).toInt();
                const from_point = vectorOfPoint(self.points[from]);
                // Outward from the middle of the gate's region, since CCP's own directions between regions follow New Eden's layout, not this map's.
                const from_group = self.node_groups[from];
                // A piece reached through another heads away from all the regions, as from that piece's middle it can point back over them.
                const middle = if (from_group < self.regions.count) self.region_bounds[from_group].center() else shown.center();
                const outward = unitOr(from_point - middle, stepToward(universe.systemInfo(neighbour), info));
                offset_sum += from_point + outward * @as(Vector, @splat(BORDER_REACH)) - vectorOfPoint(.{ .x = info.x, .y = info.y });
                direction += outward;
                crossing_count += 1;
            }
        }
        // Its nearest system was reached from a nearer one, which is already placed.
        std.debug.assert(crossing_count > 0);
        const start = offset_sum / @as(Vector, @splat(@floatFromInt(crossing_count)));
        const unit = unitOr(direction, .{ 0, -1 });

        // Straight out of one of several compact regions can lead over the next, so each other way out is tried too.
        const way_count: usize = if (self.is_compact and self.regions.count > 1) BORDER_WAYS else 1;
        var offset = start;
        var shortest = std.math.inf(f32);
        for (0..way_count) |way| {
            const cleared = self.clearedOffset(own_bounds, start, turned(unit, 2 * std.math.pi * @as(f32, @floatFromInt(way)) / BORDER_WAYS), group);
            const distance = lengthOf(cleared - start);
            if (distance >= shortest) continue;
            offset = cleared;
            shortest = distance;
        }

        const rounded = @round(offset);
        self.offsets[group] = .{ .x = @intFromFloat(rounded[0]), .y = @intFromFloat(rounded[1]) };
        for (members) |system| self.addNode(system, group);
    }

    /// `start` pushed along `unit` until `bounds`, moved by it, clears every system and piece placed before `group`.
    fn clearedOffset(self: *const Layout, bounds: Bounds, start: Vector, unit: Vector, group: usize) Vector {
        var offset = start;
        for (0..PUSH_ROUNDS) |_| {
            var has_overlap = false;
            for (self.points[0..self.node_count]) |point| {
                if (pushClear(bounds, &offset, .{ .min_x = point.x, .min_y = point.y, .max_x = point.x, .max_y = point.y }, unit)) has_overlap = true;
            }
            for (self.region_bounds[self.regions.count..group]) |placed| {
                if (pushClear(bounds, &offset, placed, unit)) has_overlap = true;
            }
            if (!has_overlap) break;
        }
        return offset;
    }

    fn clearNodes(self: *Layout) void {
        for (self.nodes[0..self.node_count]) |node| self.node_index[node.system.toInt()] = NO_NODE;
        self.node_count = 0;
        self.edge_count = 0;
        self.exit_count = 0;
        self.portal_count = 0;
        self.bridge_count = 0;
    }

    /// At its place on CCP's map moved by `group`'s offset, widening `bounds` and the group's to hold it.
    fn addNode(self: *Layout, system: SystemIndex, group: usize) void {
        const info = universe.systemInfo(system);
        const offset = self.offsets[group];
        self.addNodeAt(system, .{ .x = @as(i32, info.x) + offset.x, .y = @as(i32, info.y) + offset.y }, group);
    }

    fn addNodeAt(self: *Layout, system: SystemIndex, point: MapPoint, group: usize) void {
        self.bounds.include(point);
        self.region_bounds[group].include(point);
        self.node_index[system.toInt()] = @intCast(self.node_count);
        self.nodes[self.node_count] = .{ .system = system, .x = 0, .y = 0 };
        self.points[self.node_count] = point;
        self.node_groups[self.node_count] = @intCast(group);
        self.node_count += 1;
    }

    fn sortLabelOrder(self: *Layout) void {
        const order = self.label_order[0..self.node_count];
        for (order, 0..) |*slot, index| slot.* = .fromInt(index);
        std.mem.sort(NodeIndex, order, self, moreConnected);
    }

    /// Clears their labels, which no longer fit where they moved to.
    fn placeNodes(self: *Layout) void {
        for (self.nodes[0..self.node_count], self.points[0..self.node_count]) |*node, point| {
            const pixel = self.fit.pixelOf(point);
            node.x = pixel.x;
            node.y = pixel.y;
            node.label = null;
        }
    }

    /// Between `regions`, keeping clear of their systems and gates, and of the border systems beside each.
    fn traceDividers(self: *Layout) void {
        self.has_traced_dividers = true;
        // A system map has nothing to divide, and its larger map units would make finding that out slow.
        if (self.system_map != null) return self.dividers.trace(&.{});
        // takeSpread has placed a spread map's groups, by where they were before it moved them.
        if (self.spread == null) self.placeGroupsInSlots();
        var sites: [dividers_mod.MAX_SITES]dividers_mod.Site = undefined;
        comptime std.debug.assert(MAX_NODES <= dividers_mod.MAX_SITES);
        var count: usize = 0;
        for (self.points[0..self.node_count], self.node_groups[0..self.node_count]) |point, group| {
            const place = if (self.spread) |spread| spread.places[count] * self.tracedSize() else vectorOfPoint(point);
            sites[count] = .{ .place = place, .slot = self.group_slots[group] };
            count += 1;
        }
        for (self.edges[0..self.edge_count]) |edge| {
            if (edge.kind == .between_regions) continue;
            const first = sites[edge.first_index.toInt()];
            const along = sites[edge.second_index.toInt()].place - first.place;
            const part_count = @ceil(lengthOf(along) / DIVIDER_SITE_SPACING);
            var part: f32 = 1;
            while (part < part_count and count < sites.len) : (part += 1) {
                sites[count] = .{ .place = first.place + along * @as(Vector, @splat(part / part_count)), .slot = first.slot };
                count += 1;
            }
        }
        self.dividers.trace(sites[0..count]);
    }

    /// The map's own units, or on a spread map ones that stretch with its area, so resizing it needs no new trace.
    fn dividerFrame(self: *const Layout) DividerFrame {
        if (self.gathered_spread == null) return .{};
        return .{ .origin = vectorOfPoint(.{ .x = self.bounds.min_x, .y = self.bounds.min_y }), .unit = self.bounds.size() / self.tracedSize() };
    }

    /// A spread map's size as its dividers are traced.
    fn tracedSize(self: *const Layout) Vector {
        return spreading.mapSize(self.node_count) * @as(Vector, @splat(DIVIDER_SYSTEM_SPACING));
    }

    /// Gives each of `regions` its own slot, and each border piece that of the region nearest it.
    fn placeGroupsInSlots(self: *Layout) void {
        for (self.group_slots[0..self.regions.count], 0..) |*slot, region_slot| slot.* = @intCast(region_slot);
        var nearest: [MAX_GROUPS]i64 = @splat(std.math.maxInt(i64));
        for (self.points[self.border_start..self.node_count], self.node_groups[self.border_start..self.node_count]) |point, group| {
            for (self.points[0..self.border_start], self.node_groups[0..self.border_start]) |other, region_slot| {
                const distance = distanceSquared(point.x, point.y, other.x, other.y);
                if (distance >= nearest[group]) continue;
                nearest[group] = distance;
                self.group_slots[group] = region_slot;
            }
        }
    }

    /// `length`: about how long to make each, in pixels.
    fn dividerPiecesOf(self: *const Layout, length: f32) DividerPieces {
        const frame = self.dividerFrame();
        const span_length = dividers_mod.POINT_SPACING * @reduce(.Max, frame.unit) * self.fit.scale * self.view.zoom;
        return .{
            .layout = self,
            .frame = frame,
            .pieces_per_span = @intFromFloat(@max(1, @ceil(span_length / length))),
            .line_index = if (self.has_dividers) 0 else self.dividers.line_count,
        };
    }

    /// Each a short step from its system, aimed on CCP's map rather than in pixels.
    fn placeExits(self: *Layout) void {
        for (self.exits[0..self.exit_count], self.exit_steps[0..self.exit_count]) |*exit, step| {
            const node = self.nodes[exit.from_index.toInt()];
            exit.x = node.x + @as(i32, @intFromFloat(@round(step[0] * EXIT_LENGTH)));
            exit.y = node.y + @as(i32, @intFromFloat(@round(step[1] * EXIT_LENGTH)));
            exit.label = null;
        }
    }

    /// Clears their labels, as placeNodes does.
    fn placeRings(self: *Layout) void {
        self.ring_count = 0;
        const reach = self.shownReach() orelse return;
        const middle = self.fit.pixelOf(.{ .x = 0, .y = 0 });
        while (range_view.ringDistance(reach.ship, self.ring_count)) |light_years| {
            self.rings[self.ring_count] = .{
                .light_years = light_years,
                .is_range = light_years == jump_range.rangeLightYears(reach.ship),
                .x = middle.x,
                .y = middle.y,
                .radius = light_years * range_view.UNITS_PER_LIGHT_YEAR * self.fit.scale * self.view.zoom,
            };
            self.ring_count += 1;
        }
    }

    /// Clears their labels, as placeNodes does.
    fn placeJumpRows(self: *Layout) void {
        self.jump_row_count = 0;
        const tree = self.shownTree() orelse return;
        const height = self.area.height();
        for (self.jump_rows[0..tree.row_count], 0..) |*row, index| {
            row.* = .{
                .jumps = index,
                .top = self.fit.pixelOf(.{ .x = 0, .y = jump_tree.rowTop(tree, height, index) }).y,
                .bottom = self.fit.pixelOf(.{ .x = 0, .y = jump_tree.rowTop(tree, height, index + 1) }).y,
            };
        }
        self.jump_row_count = tree.row_count;
    }

    fn takeMarkers(self: *const Layout, claims: *Claims) void {
        for (self.nodes[0..self.node_count]) |node| claims.add(markerBox(node.x, node.y));
        for (self.exits[0..self.exit_count]) |exit| claims.add(markerBox(exit.x, exit.y));
        for (self.portals[0..self.portal_count]) |portal| claims.add(markerBox(portal.x, portal.y));
    }

    /// Leaves out where they run off, far from any system.
    fn takeDividers(self: *const Layout, claims: *Claims) void {
        var count: usize = 0;
        var pieces = self.dividerPiecesOf(DIVIDER_BOX_LENGTH);
        while (pieces.next()) |piece| {
            if (piece.is_run_off) continue;
            const from = pixelAt(piece.from);
            const to = pixelAt(piece.to);
            const box: Rect = .{
                .left = @min(from.x, to.x) - DIVIDER_LABEL_GAP,
                .top = @min(from.y, to.y) - DIVIDER_LABEL_GAP,
                .right = @max(from.x, to.x) + DIVIDER_LABEL_GAP,
                .bottom = @max(from.y, to.y) + DIVIDER_LABEL_GAP,
            };
            if (!claims.area.overlaps(box)) continue;
            if (count == MAX_DIVIDER_BOXES) return;
            claims.add(box);
            count += 1;
        }
    }

    /// Just inside each line, else just outside it, as near the top as there's room.
    fn labelRings(self: *Layout, claims: *Claims, widths: []const i32, line_height: i32) void {
        for (self.rings[0..self.ring_count], widths[0..self.ring_count]) |*ring, width| {
            const half_size: Vector = .{ @floatFromInt(@divTrunc(width, 2)), @floatFromInt(@divTrunc(line_height, 2)) };
            const label = for (0..2 * RING_LABEL_SPOTS) |spot| {
                const step = turned(.{ 0, -1 }, 2 * std.math.pi * @as(f32, @floatFromInt(spot % RING_LABEL_SPOTS)) / RING_LABEL_SPOTS);
                const offset = @reduce(.Add, @abs(step) * half_size) + RING_LABEL_GAP;
                const reach = if (spot < RING_LABEL_SPOTS) ring.radius - offset else ring.radius + offset;
                const middle = pixelAt(vectorOfPoint(.{ .x = ring.x, .y = ring.y }) + step * @as(Vector, @splat(reach)));
                const box: Rect = .fromSized(.{ .left = middle.x - @divTrunc(width, 2), .top = middle.y - @divTrunc(line_height, 2), .width = width, .height = line_height });
                if (claims.area.contains(box) and !chipBox(box).overlapsAny(claims.taken())) break box;
            } else continue;
            ring.label = label;
            claims.add(chipBox(label));
        }
    }

    /// Halfway down what shows of each row, as near both its ends as what covers them leaves room, but never past its middle.
    fn labelJumpRows(self: *Layout, claims: *Claims, widths: []const i32, line_height: i32) void {
        const area = claims.area;
        const middle = area.center().x;
        for (self.jump_rows[0..self.jump_row_count], widths[0..self.jump_row_count]) |*row, width| {
            const top = @max(row.top, area.top);
            const bottom = @min(row.bottom, area.bottom);
            if (bottom - top < line_height) continue;
            const label_top = top + @divTrunc(bottom - top - line_height, 2);
            const furthest_in = middle - area.left - width;
            for (&row.labels, 0..) |*label, end| {
                var inset: i32 = ROW_LABEL_INSET;
                while (inset <= furthest_in) : (inset += ROW_LABEL_STEP) {
                    const left = if (end == 0) area.left + inset else area.right - inset - width;
                    const box: Rect = .fromSized(.{ .left = left, .top = label_top, .width = width, .height = line_height });
                    if (chipBox(box).overlapsAny(claims.taken())) continue;
                    label.* = box;
                    claims.add(chipBox(box));
                    break;
                }
            }
        }
    }

    fn labelNodes(self: *Layout, claims: *Claims, order: []const NodeIndex, sizes: LabelSizes, line_height: i32, clearance: i32) void {
        for (order) |node_index| {
            const index = node_index.toInt();
            const node = &self.nodes[index];
            const shape: LabelShape = if (sizes.node_shapes.len == 0) .{} else sizes.node_shapes[index];
            const height = line_height * shape.line_count;
            const room = @max(clearance, shape.clearance);
            if (self.shownTree() == null) {
                node.label = claims.claim(node.x, node.y, sizes.nodes[index], height, room);
                continue;
            }
            // Its gates mostly run up and down, through a name above or below.
            const around: LabelSpots = .around(node.x, node.y, sizes.nodes[index], height, room + TREE_LABEL_ROOM);
            var spots = [_]Rect{ around.right, around.left, around.below, around.above };
            std.mem.sort(Rect, &spots, OwnGates{ .layout = self, .index = node_index }, OwnGates.crossLess);
            node.label = claims.claimFirst(&spots);
        }
    }

    fn labelExits(self: *Layout, claims: *Claims, exit_widths: []const i32, line_height: i32) void {
        for (self.exits[0..self.exit_count], exit_widths[0..self.exit_count]) |*exit, width| {
            exit.label = claims.claim(exit.x, exit.y, width, line_height, NODE_CLEARANCE);
        }
    }

    fn addGate(self: *Layout, index: NodeIndex, neighbour: SystemIndex) void {
        const system = self.nodes[index.toInt()].system;
        const info = universe.systemInfo(system);
        const other = universe.systemInfo(neighbour);
        const second = self.nodeOf(neighbour) orelse {
            // Out of a border system or a system map, they lead further out than was asked for.
            if (self.system_map == null and !self.isBorder(index)) self.addExit(index, neighbour, info, other);
            return;
        };
        // Each gate is seen from both ends, so only the lower system's end adds it.
        if (neighbour.toInt() < system.toInt() or self.edge_count == MAX_EDGES) return;
        const kind: GateKind = if (other.region != info.region) .between_regions else if (other.constellation == info.constellation) .within_constellation else .within_region;
        self.edges[self.edge_count] = .{ .first_index = index, .second_index = second, .kind = kind };
        self.edge_count += 1;
    }

    /// On CCP's map rather than in pixels, so a line keeps its shape at every zoom.
    fn bendLines(self: *Layout, scale: f32) void {
        self.fitted_scale = scale;
        for (self.edges[0..self.edge_count]) |*edge| edge.bends = self.bendsAround(edge.first_index, edge.second_index, BEND_CLEARANCE / scale, 0);
        for (self.bridges[0..self.bridge_count]) |*bridge| bridge.bends = self.bridgeBends(bridge.first_index, bridge.second_index);
    }

    fn bridgeBends(self: *const Layout, first_index: NodeIndex, second_index: NodeIndex) [2]f32 {
        return self.bendsAround(first_index, second_index, BEND_CLEARANCE / self.fitted_scale, BRIDGE_BEND_STEPS);
    }

    /// The bends nearest an even bow of `resting_steps`, on either side, that stay `clearance` map units off other systems, or come closest to it.
    fn bendsAround(self: *const Layout, first_index: NodeIndex, second_index: NodeIndex, clearance: f32, resting_steps: i32) [2]f32 {
        var buffer: [MAX_NODES]Obstacle = undefined;
        const length = lengthOf(vectorOfPoint(self.points[second_index.toInt()]) - vectorOfPoint(self.points[first_index.toInt()]));
        if (length == 0) return @splat(0);
        const furthest = BEND_STEP * @as(f32, @floatFromInt(resting_steps + MAX_BEND_STEPS));
        const obstacles = self.obstaclesBeside(first_index, second_index, clearance, furthest, &buffer);
        const wanted = clearance / length;
        // A straight line has no other side to bow to.
        const sides: []const i32 = if (resting_steps == 0) &.{1} else &.{ 1, -1 };
        var best = bendsOf(resting_steps, resting_steps);
        var best_room = roomBeside(obstacles, best, 0);
        var size: i32 = 0;
        while (size <= MAX_BEND_STEPS and best_room < wanted) : (size += 1) {
            var first = -size;
            while (first <= size) : (first += 1) {
                var second = -size;
                while (second <= size) : (second += 1) {
                    // Ends pulling apart count as bending more, as an S looks more bent than a bow.
                    if (@max(@abs(first), @abs(second), @abs(first - second)) != size) continue;
                    for (sides) |side| {
                        const bends = bendsOf(side * (resting_steps + first), side * (resting_steps + second));
                        const room = @min(wanted, roomBeside(obstacles, bends, best_room));
                        if (room <= best_room) continue;
                        best = bends;
                        best_room = room;
                    }
                }
            }
        }
        return best;
    }

    /// The systems a line bent up to `furthest` could meet, over `clearance` map units from its ends, which must be apart.
    fn obstaclesBeside(self: *const Layout, first_index: NodeIndex, second_index: NodeIndex, clearance: f32, furthest: f32, buffer: *[MAX_NODES]Obstacle) []const Obstacle {
        const from = vectorOfPoint(self.points[first_index.toInt()]);
        const to = vectorOfPoint(self.points[second_index.toInt()]);
        const length = lengthOf(to - from);
        const unit = (to - from) / @as(Vector, @splat(length));
        const left: Vector = .{ unit[1], -unit[0] };
        const reach = furthest / 2 * length + clearance;
        var count: usize = 0;
        for (self.points[0..self.node_count], 0..) |map_point, index| {
            if (index == first_index.toInt() or index == second_index.toInt()) continue;
            const point = vectorOfPoint(map_point);
            const progress = @reduce(.Add, (point - from) * unit) / length;
            const side = @reduce(.Add, (point - from) * left);
            if (progress <= 0 or progress >= 1 or @abs(side) >= reach) continue;
            // No bend avoids one this close to an end.
            if (lengthOf(point - from) < clearance or lengthOf(point - to) < clearance) continue;
            buffer[count] = .{ .progress = progress, .side = side / length };
            count += 1;
        }
        return buffer[0..count];
    }

    /// As edgePoints, along a line with `bends`.
    fn curvePoints(self: *const Layout, first_index: NodeIndex, second_index: NodeIndex, bends: [2]f32, buffer: *[CURVE_SEGMENTS + 1]geometry.Point) []const geometry.Point {
        const first = self.nodes[first_index.toInt()];
        const second = self.nodes[second_index.toInt()];
        buffer[0] = .{ .x = first.x, .y = first.y };
        if (bends[0] == 0 and bends[1] == 0) {
            buffer[1] = .{ .x = second.x, .y = second.y };
            return buffer[0..2];
        }
        for (buffer[1..], 1..) |*point, step| {
            const place = self.curvePlace(first_index, second_index, bends, @as(f32, @floatFromInt(step)) / CURVE_SEGMENTS);
            point.* = pixelAt(place);
        }
        return buffer;
    }

    /// Where a line with `bends`, as in Edge.bends, is `progress` of the way along, from 0 to 1, in sub-pixels.
    fn curvePlace(self: *const Layout, first_index: NodeIndex, second_index: NodeIndex, bends: [2]f32, progress: f32) [2]f32 {
        const from = vectorOf(self.nodes[first_index.toInt()]);
        const along = vectorOf(self.nodes[second_index.toInt()]) - from;
        const left: Vector = .{ along[1], -along[0] };
        return from + along * @as(Vector, @splat(progress)) + left * @as(Vector, @splat(strayAt(bends, progress)));
    }

    /// Placed by placeExits.
    fn addExit(self: *Layout, from: NodeIndex, destination: SystemIndex, info: universe.SystemInfo, other: universe.SystemInfo) void {
        if (self.exit_count == MAX_EXITS) return;
        self.exit_steps[self.exit_count] = stepToward(info, other);
        self.exits[self.exit_count] = .{ .from_index = from, .destination = destination, .region = other.region, .x = 0, .y = 0 };
        self.exit_count += 1;
    }

    /// Whether the node at `index` is `system_map`'s origin.
    fn isOrigin(self: *const Layout, index: NodeIndex) bool {
        const shown = if (self.system_map) |*shown| shown else return false;
        return self.nodes[index.toInt()].system == shown.origin();
    }

    fn moreConnected(self: *const Layout, first: NodeIndex, second: NodeIndex) bool {
        if (self.isBorder(first) != self.isBorder(second)) return self.isBorder(second);
        if (self.isOrigin(first) != self.isOrigin(second)) return self.isOrigin(first);
        const first_count = gateCount(self.nodes[first.toInt()].system);
        const second_count = gateCount(self.nodes[second.toInt()].system);
        if (first_count != second_count) return first_count > second_count;
        return first.toInt() < second.toInt();
    }
};

/// A place or direction, on CCP's map or in pixels.
const Vector = @Vector(2, f32);

/// A system a gate or bridge could run past, in shares of the length between its ends.
const Obstacle = struct {
    /// Along the straight line between them, from 0 to 1.
    progress: f32,
    /// To the left of that line.
    side: f32,
};

/// The extent of systems on CCP's map.
const Bounds = struct {
    min_x: i32 = std.math.maxInt(i32),
    min_y: i32 = std.math.maxInt(i32),
    max_x: i32 = std.math.minInt(i32),
    max_y: i32 = std.math.minInt(i32),

    fn include(self: *Bounds, point: MapPoint) void {
        self.min_x = @min(self.min_x, point.x);
        self.min_y = @min(self.min_y, point.y);
        self.max_x = @max(self.max_x, point.x);
        self.max_y = @max(self.max_y, point.y);
    }

    fn center(self: Bounds) Vector {
        return .{ centerOf(self.min_x, self.max_x), centerOf(self.min_y, self.max_y) };
    }

    /// By `offset` rounded to whole units, as the points it bounds will be.
    fn shifted(self: Bounds, offset: Vector) Bounds {
        const rounded = @round(offset);
        const shift_x: i32 = @intFromFloat(rounded[0]);
        const shift_y: i32 = @intFromFloat(rounded[1]);
        return .{ .min_x = self.min_x + shift_x, .min_y = self.min_y + shift_y, .max_x = self.max_x + shift_x, .max_y = self.max_y + shift_y };
    }

    fn width(self: Bounds) i32 {
        return self.max_x - self.min_x;
    }

    fn height(self: Bounds) i32 {
        return self.max_y - self.min_y;
    }

    fn size(self: Bounds) Vector {
        return .{ @floatFromInt(self.width()), @floatFromInt(self.height()) };
    }

    /// Keeps the map's proportions, centred; a lone system sits in the middle.
    fn fitTo(self: Bounds, area: Rect) Fit {
        const room_x: f32 = @floatFromInt(@max(1, area.width() - 2 * MARGIN));
        const room_y: f32 = @floatFromInt(@max(1, area.height() - 2 * MARGIN));
        const span_x: f32 = @floatFromInt(self.width());
        const span_y: f32 = @floatFromInt(self.height());
        const scale_x = if (span_x > 0) room_x / span_x else std.math.inf(f32);
        const scale_y = if (span_y > 0) room_y / span_y else std.math.inf(f32);
        const smaller = @min(scale_x, scale_y);
        const scale = if (std.math.isInf(smaller)) 0 else smaller;
        return .{
            .scale = scale,
            .origin_x = self.min_x,
            .origin_y = self.min_y,
            .left = @as(f32, @floatFromInt(area.left)) + (@as(f32, @floatFromInt(area.width())) - span_x * scale) / 2,
            .top = @as(f32, @floatFromInt(area.top)) + (@as(f32, @floatFromInt(area.height())) - span_y * scale) / 2,
            .center_x = centerOf(area.left, area.right),
            .center_y = centerOf(area.top, area.bottom),
        };
    }
};

/// Map units to pixels.
const Fit = struct {
    scale: f32,
    origin_x: i32,
    origin_y: i32,
    left: f32,
    top: f32,
    center_x: f32,
    center_y: f32,
    view: View = .{},

    /// In sub-pixels.
    fn placeOf(self: Fit, place: Vector) Vector {
        const center: Vector = .{ self.center_x, self.center_y };
        const from_origin = place - vectorOfPoint(.{ .x = self.origin_x, .y = self.origin_y });
        const corner: Vector = .{ self.left, self.top };
        const fitted = corner + from_origin * @as(Vector, @splat(self.scale));
        return center + (fitted - center) * @as(Vector, @splat(self.view.zoom)) + Vector{ self.view.pan_x, self.view.pan_y };
    }

    fn pixelOf(self: Fit, point: MapPoint) geometry.Point {
        return pixelAt(self.placeOf(vectorOfPoint(point)));
    }

    fn boxOf(self: Fit, bounds: Bounds) Rect {
        const top_left = self.pixelOf(.{ .x = bounds.min_x, .y = bounds.min_y });
        const bottom_right = self.pixelOf(.{ .x = bounds.max_x, .y = bounds.max_y });
        return .{ .left = top_left.x, .top = top_left.y, .right = bottom_right.x, .bottom = bottom_right.y };
    }
};

/// A name's box with the room it keeps around itself.
fn chipBox(label: Rect) Rect {
    return .{
        .left = label.left - CHIP_PADDING_X,
        .top = label.top - CHIP_PADDING_Y,
        .right = label.right + CHIP_PADDING_X,
        .bottom = label.bottom + CHIP_PADDING_Y,
    };
}

/// How far to move each region, by place in `regions`, so they sit REGION_GAP apart in the directions they lie in New Eden.
fn spacedOffsets(regions: []const RegionIndex) [MAX_REGIONS]MapPoint {
    var bounds: [MAX_REGIONS]Bounds = @splat(.{});
    for (0..universe.SYSTEM_INDEX_COUNT) |index| {
        const info = universe.systemInfo(.fromInt(index));
        const slot = std.mem.findScalar(RegionIndex, regions, info.region) orelse continue;
        bounds[slot].include(.{ .x = info.x, .y = info.y });
    }
    var centers: [MAX_REGIONS]Vector = undefined;
    var middle: Vector = @splat(0);
    for (bounds[0..regions.len], centers[0..regions.len]) |shown, *region_center| {
        region_center.* = shown.center();
        middle += region_center.*;
    }
    middle /= @splat(@floatFromInt(@max(1, regions.len)));

    // Stacked to start, then pushed apart pair by pair along the line between their real places.
    var places: [MAX_REGIONS]Vector = @splat(middle);
    for (0..PUSH_ROUNDS) |_| {
        var has_overlap = false;
        for (0..regions.len) |first| {
            for (first + 1..regions.len) |second| {
                const push = separation(bounds[first], bounds[second], places[second] - places[first], centers[second] - centers[first], REGION_GAP) orelse continue;
                places[first] -= push * @as(Vector, @splat(0.5));
                places[second] += push * @as(Vector, @splat(0.5));
                has_overlap = true;
            }
        }
        if (!has_overlap) break;
    }

    var offsets: [MAX_REGIONS]MapPoint = @splat(.{ .x = 0, .y = 0 });
    for (places[0..regions.len], centers[0..regions.len], offsets[0..regions.len]) |place, region_center, *offset| {
        const shift = @round(place - region_center);
        offset.* = .{ .x = @intFromFloat(shift[0]), .y = @intFromFloat(shift[1]) };
    }
    return offsets;
}

/// The push along `direction` that clears two boxes by `gap`, `apart` being the second's place less the first's; null if they're clear.
fn separation(first: Bounds, second: Bounds, apart: Vector, direction: Vector, gap: f32) ?Vector {
    const needed = (first.size() + second.size()) * @as(Vector, @splat(0.5)) + @as(Vector, @splat(gap));
    if (@abs(apart[0]) >= needed[0] or @abs(apart[1]) >= needed[1]) return null;
    const unit = unitOr(direction, .{ 1, 0 });
    var distance = std.math.inf(f32);
    inline for (0..2) |axis| {
        if (unit[axis] != 0) distance = @min(distance, (needed[axis] - apart[axis] * std.math.sign(unit[axis])) / @abs(unit[axis]));
    }
    // A unit over, so rounding to whole units can't leave them short.
    return unit * @as(Vector, @splat(distance + 1));
}

/// Moves `offset` along `unit` until `bounds` shifted by it clears `placed` by BORDER_GAP; whether it had to.
fn pushClear(bounds: Bounds, offset: *Vector, placed: Bounds, unit: Vector) bool {
    const moved = bounds.shifted(offset.*);
    offset.* += separation(placed, moved, moved.center() - placed.center(), unit, BORDER_GAP) orelse return false;
    return true;
}

/// By `angle` radians, clockwise on screen.
fn turned(vector: Vector, angle: f32) Vector {
    return .{ vector[0] * @cos(angle) - vector[1] * @sin(angle), vector[0] * @sin(angle) + vector[1] * @cos(angle) };
}

fn centerOf(low: i32, high: i32) f32 {
    return @as(f32, @floatFromInt(low + high)) / 2;
}

fn markerBox(x: i32, y: i32) Rect {
    return .{ .left = x - NODE_CLEARANCE, .top = y - NODE_CLEARANCE, .right = x + NODE_CLEARANCE, .bottom = y + NODE_CLEARANCE };
}

/// The first MAX_COVERED of `covered`.
fn takeCovered(claims: *Claims, covered: []const Rect) void {
    for (covered[0..@min(covered.len, MAX_COVERED)]) |box| claims.add(box);
}

fn regionLabelSpots() [REGION_LABEL_SPOT_COUNT]RegionLabelSpot {
    const alignments = std.enums.values(RegionLabelSpot.Alignment);
    var spots: [REGION_LABEL_SPOT_COUNT]RegionLabelSpot = undefined;
    var count: usize = 0;
    for ([_]RegionLabelSpot.Side{ .above, .below, .left, .right }) |side| {
        for (0..REGION_LABEL_STEPS) |step| {
            for (alignments) |alignment| {
                spots[count] = .{ .side = side, .alignment = alignment, .step = @intCast(step) };
                count += 1;
            }
        }
    }
    for ([_]RegionLabelSpot.Side{ .inside_top, .inside_bottom }) |side| {
        for (alignments) |alignment| {
            spots[count] = .{ .side = side, .alignment = alignment };
            count += 1;
        }
    }
    return spots;
}

/// Whether the segment touches `box`, by Liang-Barsky clipping.
fn segmentCrosses(box: Rect, from: geometry.Point, to: geometry.Point) bool {
    const delta_x: f32 = @floatFromInt(to.x - from.x);
    const delta_y: f32 = @floatFromInt(to.y - from.y);
    // Each pair is how fast the segment heads out past one edge, and how far inside that edge it starts.
    const edges = [_][2]f32{
        .{ -delta_x, @floatFromInt(from.x - box.left) },
        .{ delta_x, @floatFromInt(box.right - from.x) },
        .{ -delta_y, @floatFromInt(from.y - box.top) },
        .{ delta_y, @floatFromInt(box.bottom - from.y) },
    };
    var enter: f32 = 0;
    var leave: f32 = 1;
    for (edges) |edge| {
        const heading = edge[0];
        const inside = edge[1];
        if (heading == 0) {
            if (inside < 0) return false;
            continue;
        }
        const ratio = inside / heading;
        if (heading < 0) enter = @max(enter, ratio) else leave = @min(leave, ratio);
        if (enter > leave) return false;
    }
    return true;
}

/// The least distance from a line with `bends` to any of `obstacles`, as a share of its length; stops looking once that's `enough` or less.
fn roomBeside(obstacles: []const Obstacle, bends: [2]f32, enough: f32) f32 {
    var room = std.math.inf(f32);
    for (obstacles) |obstacle| {
        // Measured square to the straight line, so a sloping stretch of curve passes nearer than that.
        const slope = slopeAt(bends, obstacle.progress);
        room = @min(room, @abs(obstacle.side - strayAt(bends, obstacle.progress)) / @sqrt(1 + slope * slope));
        if (room <= enough) return room;
    }
    return room;
}

fn vectorOf(node: Node) Vector {
    return .{ @floatFromInt(node.x), @floatFromInt(node.y) };
}

fn vectorOfPoint(point: MapPoint) Vector {
    return .{ @floatFromInt(point.x), @floatFromInt(point.y) };
}

/// The nearest whole pixel to a place in sub-pixels.
fn pixelAt(place: [2]f32) geometry.Point {
    return .{ .x = @intFromFloat(@round(place[0])), .y = @intFromFloat(@round(place[1])) };
}

fn lengthOf(vector: Vector) f32 {
    return @sqrt(@reduce(.Add, vector * vector));
}

fn bendsOf(first_steps: i32, second_steps: i32) [2]f32 {
    return .{ BEND_STEP * @as(f32, @floatFromInt(first_steps)), BEND_STEP * @as(f32, @floatFromInt(second_steps)) };
}

/// How far left a line's curve is of the straight one `progress` of the way along, as a share of its length.
fn strayAt(bends: [2]f32, progress: f32) f32 {
    return 2 * progress * (1 - progress) * std.math.lerp(bends[0], bends[1], progress);
}

/// How fast strayAt changes with `progress`.
fn slopeAt(bends: [2]f32, progress: f32) f32 {
    return 2 * (1 - 2 * progress) * std.math.lerp(bends[0], bends[1], progress) + 2 * progress * (1 - progress) * (bends[1] - bends[0]);
}

/// `vector` scaled to one long, or `fallback` when it has no length.
fn unitOr(vector: Vector, fallback: Vector) Vector {
    const length = lengthOf(vector);
    return if (length > 0) vector / @as(Vector, @splat(length)) else fallback;
}

fn gateCount(system: SystemIndex) usize {
    var links = universe.neighbours(system);
    var count: usize = 0;
    while (links.next() != null) count += 1;
    return count;
}

/// The index of the item in `items` nearest `x`,`y`, within HIT_RADIUS; `T` has `x` and `y` fields.
fn nearestInReach(comptime T: type, items: []const T, x: i32, y: i32) ?usize {
    var nearest: ?usize = null;
    var nearest_distance: i64 = HIT_RADIUS * HIT_RADIUS + 1;
    for (items, 0..) |item, index| {
        const distance = distanceSquared(x, y, item.x, item.y);
        if (distance < nearest_distance) {
            nearest_distance = distance;
            nearest = index;
        }
    }
    return nearest;
}

/// Wide, as a zoomed-in map puts far systems well off the area.
fn distanceSquared(from_x: i32, from_y: i32, to_x: i32, to_y: i32) i64 {
    const delta_x: i64 = from_x - to_x;
    const delta_y: i64 = from_y - to_y;
    return delta_x * delta_x + delta_y * delta_y;
}

/// A unit step from `info` toward `other` on CCP's map; up when they share a place.
fn stepToward(info: universe.SystemInfo, other: universe.SystemInfo) Vector {
    return unitOr(.{ @floatFromInt(@as(i32, other.x) - info.x), @floatFromInt(@as(i32, other.y) - info.y) }, .{ 0, -1 });
}

const testing = std.testing;

const TEST_AREA: Rect = .{ .left = 0, .top = 20, .right = 760, .bottom = 530 };
/// Spreads a region's systems too far apart to crowd each other's labels.
const ROOMY_AREA: Rect = .{ .left = 0, .top = 0, .right = 6000, .bottom = 6000 };
const WIDE_AREA: Rect = .{ .left = 0, .top = 20, .right = 1520, .bottom = 530 };
/// About a 10 px font's width for an average name.
const TEST_LABEL_WIDTH = 36;
const TEST_LINE_HEIGHT = 12;
const TEST_NODE_WIDTHS: [MAX_NODES]i32 = @splat(TEST_LABEL_WIDTH);
const TEST_ROW_WIDTHS: [MAX_JUMP_ROWS]i32 = @splat(10);
const TEST_TREE_SIZES: LabelSizes = .{ .nodes = &TEST_NODE_WIDTHS, .jump_rows = &TEST_ROW_WIDTHS, .jump_row_height = 18 };
const TEST_EXIT_WIDTHS: [MAX_EXITS]i32 = @splat(TEST_LABEL_WIDTH);

/// `moving` is BORDER_GAP clear of `placed` on one axis at least.
fn isClearOf(moving: Bounds, placed: Bounds) bool {
    return separation(placed, moving, moving.center() - placed.center(), .{ 1, 0 }, BORDER_GAP) == null;
}

fn regionNamed(name: []const u8) !RegionIndex {
    for (0..universe.REGION_COUNT) |index| {
        const region: RegionIndex = .fromInt(index);
        if (std.mem.eql(u8, universe.regionName(region), name)) return region;
    }
    return error.TestExpectedRegion;
}

fn rangeLayout(name: []const u8, ship: jump_range.Ship) !Layout {
    var layout: Layout = .{ .system_map = .{ .range = .measure(universe.findSystem(name) orelse return error.TestExpectedSystem, ship) } };
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    return layout;
}

fn treeLayout(name: []const u8, jumps: u8) !Layout {
    var layout: Layout = .{ .system_map = .{ .tree = .measure(universe.findSystem(name) orelse return error.TestExpectedSystem, jumps) } };
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    return layout;
}

/// A gate from 0,0 to `length`,0 on CCP's map with `others` around it, as its first two systems.
fn layoutWithGate(length: i32, others: []const MapPoint) Layout {
    var layout: Layout = .{};
    layout.points[0] = .{ .x = 0, .y = 0 };
    layout.points[1] = .{ .x = length, .y = 0 };
    @memcpy(layout.points[2..][0..others.len], others);
    layout.node_count = 2 + others.len;
    return layout;
}

/// Whether two segments cross, each passing between the other's ends.
fn segmentsCross(first_start: Vector, first_end: Vector, second_start: Vector, second_end: Vector) bool {
    return isLeftOf(first_start, first_end, second_start) != isLeftOf(first_start, first_end, second_end) and
        isLeftOf(second_start, second_end, first_start) != isLeftOf(second_start, second_end, first_end);
}

fn isLeftOf(start: Vector, end: Vector, point: Vector) bool {
    const along = end - start;
    const apart = point - start;
    return along[0] * apart[1] < along[1] * apart[0];
}

/// In pixels, from the gate as drawn to the nearest system it doesn't join.
fn distanceToNearest(layout: *const Layout, edge: Edge) f32 {
    var point_buffer: [CURVE_SEGMENTS + 1]geometry.Point = undefined;
    const points = layout.edgePoints(edge, &point_buffer);
    var nearest = std.math.inf(f32);
    for (layout.nodes[0..layout.node_count], 0..) |node, index| {
        if (index == edge.first_index.toInt() or index == edge.second_index.toInt()) continue;
        for (points[0 .. points.len - 1], points[1..]) |start, end| {
            const from = vectorOfPoint(.{ .x = start.x, .y = start.y });
            const along = vectorOfPoint(.{ .x = end.x, .y = end.y }) - from;
            const offset = vectorOf(node) - from;
            const squared = @reduce(.Add, along * along);
            const progress = if (squared == 0) 0 else std.math.clamp(@reduce(.Add, offset * along) / squared, 0, 1);
            nearest = @min(nearest, lengthOf(offset - along * @as(Vector, @splat(progress))));
        }
    }
    return nearest;
}

/// Spreads what `layout` was just built for; the caller frees it.
fn testSpread(layout: *Layout) !*Spread {
    const network = try testing.allocator.create(spreading.Network);
    defer testing.allocator.destroy(network);
    layout.describe(network);
    const spreader = try testing.allocator.create(spreading.Spreader);
    defer testing.allocator.destroy(spreader);
    const spread = try testing.allocator.create(Spread);
    spread.* = .{ .key = Layout.spreadKey(&layout.regions, &layout.border), .system_count = network.system_count, .places = undefined };
    spreader.spread(network, &spread.places);
    return spread;
}

/// Fails unless `layout` has dividers, each more than `least_clearance` pixels from every system and crossing no gate inside a region.
fn expectClearDividers(layout: *const Layout, least_clearance: f32) !void {
    try testing.expect(layout.dividers.line_count > 0);
    var pieces = layout.dividerPieces();
    while (pieces.next()) |piece| {
        for (layout.nodes[0..layout.node_count]) |node| {
            try testing.expect(geometry.distanceToSegment(vectorOf(node), piece.from, piece.to) > least_clearance);
        }
        for (layout.edges[0..layout.edge_count]) |edge| {
            if (edge.kind == .between_regions) continue;
            const first = vectorOf(layout.nodes[edge.first_index.toInt()]);
            const second = vectorOf(layout.nodes[edge.second_index.toInt()]);
            try testing.expect(!segmentsCross(first, second, piece.from, piece.to));
        }
    }
}

/// How many pairs of gates cross as straight lines, apart from those that share a system.
fn crossingCount(layout: *const Layout) usize {
    const edges = layout.edges[0..layout.edge_count];
    var count: usize = 0;
    for (edges, 0..) |edge, index| {
        for (edges[0..index]) |other| {
            if (edge.first_index == other.first_index or edge.first_index == other.second_index or edge.second_index == other.first_index or edge.second_index == other.second_index) continue;
            const ends = [_]NodeIndex{ edge.first_index, edge.second_index, other.first_index, other.second_index };
            var places: [ends.len]Vector = undefined;
            for (&places, ends) |*place, end| place.* = vectorOfPoint(layout.points[end.toInt()]);
            count += @intFromBool(segmentsCross(places[0], places[1], places[2], places[3]));
        }
    }
    return count;
}

test "every region's systems and gates fit their arrays, and stay inside the area" {
    var layout: Layout = .{};
    for (0..universe.REGION_COUNT) |index| {
        const region: RegionIndex = .fromInt(index);
        layout.build(.one(region), TEST_AREA);
        try testing.expect(layout.node_count > 0);

        var gate_count: usize = 0;
        var exit_count: usize = 0;
        for (layout.nodes[0..layout.node_count]) |node| {
            try testing.expect(node.x >= TEST_AREA.left and node.x < TEST_AREA.right);
            try testing.expect(node.y >= TEST_AREA.top and node.y < TEST_AREA.bottom);
            var links = universe.neighbours(node.system);
            while (links.next()) |neighbour| {
                if (universe.systemInfo(neighbour).region == region) gate_count += 1 else exit_count += 1;
            }
        }
        try testing.expect(gate_count / 2 <= MAX_REGION_EDGES);
        try testing.expect(exit_count <= MAX_REGION_EXITS);
        try testing.expectEqual(gate_count / 2, layout.edge_count);
        try testing.expectEqual(exit_count, layout.exit_count);
    }
}

test "a region's map keeps the shape of its gates" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const jita = layout.nodeOf(universe.findSystem("Jita").?).?;
    const perimeter = layout.nodeOf(universe.findSystem("Perimeter").?).?;
    const distance = distanceSquared(layout.nodes[jita.toInt()].x, layout.nodes[jita.toInt()].y, layout.nodes[perimeter.toInt()].x, layout.nodes[perimeter.toInt()].y);
    try testing.expect(distance > 0);
    try testing.expect(distance < 100 * 100);
    try testing.expect(layout.nodeOf(universe.findSystem("Amarr").?) == null);
}

test "rebuilding for a new view matches a layout built fresh for it" {
    var regions: Regions = .one(try regionNamed("Delve"));
    try testing.expect(regions.add(try regionNamed("Fountain")));
    var reused: Layout = .{};
    reused.build(regions, TEST_AREA);
    const view: View = (View{}).zoomedAt(TEST_AREA, 300, 200, 3).panned(TEST_AREA, -40, 25);
    reused.view = view;
    reused.build(regions, TEST_AREA);
    var fresh: Layout = .{ .view = view };
    fresh.build(regions, TEST_AREA);

    try testing.expectEqual(fresh.node_count, reused.node_count);
    try testing.expectEqualSlices(Node, fresh.nodes[0..fresh.node_count], reused.nodes[0..reused.node_count]);
    try testing.expectEqualSlices(Edge, fresh.edges[0..fresh.edge_count], reused.edges[0..reused.edge_count]);
    try testing.expectEqualSlices(Exit, fresh.exits[0..fresh.exit_count], reused.exits[0..reused.exit_count]);
}

test "switching regions forgets the systems no longer shown" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const jita = universe.findSystem("Jita").?;
    try testing.expect(layout.nodeOf(jita) != null);
    layout.build(.one(try regionNamed("Domain")), TEST_AREA);
    try testing.expect(layout.nodeOf(jita) == null);
    try testing.expect(layout.nodeOf(universe.findSystem("Amarr").?) != null);
}

test "a one-system region sits in the middle of the area" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("Yasna Zakh")), TEST_AREA);
    try testing.expectEqual(1, layout.node_count);
    try testing.expectEqual(TEST_AREA.center().x, layout.nodes[0].x);
    try testing.expectEqual(TEST_AREA.center().y, layout.nodes[0].y);
}

test "an exit names the region its gate leads to" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const perimeter = universe.findSystem("Perimeter").?;
    var has_exit = false;
    for (layout.exits[0..layout.exit_count]) |exit| {
        if (layout.nodes[exit.from_index.toInt()].system != perimeter) continue;
        try testing.expect(!layout.regions.contains(exit.region));
        has_exit = true;
    }
    try testing.expect(has_exit);
}

test "a lone region keeps CCP's place when regions are kept apart" {
    const offsets = spacedOffsets(&.{try regionNamed("The Forge")});
    try testing.expectEqual(MapPoint{ .x = 0, .y = 0 }, offsets[0]);
}

test "regions kept apart clear each other by the gap, on the sides they lie in New Eden" {
    const regions = [_]RegionIndex{ try regionNamed("Delve"), try regionNamed("Fountain"), try regionNamed("Querious"), try regionNamed("Period Basis") };
    const offsets = spacedOffsets(&regions);
    var bounds: [regions.len]Bounds = @splat(.{});
    for (0..universe.SYSTEM_COUNT) |index| {
        const info = universe.systemInfo(.fromInt(index));
        const slot = std.mem.findScalar(RegionIndex, &regions, info.region) orelse continue;
        bounds[slot].include(.{ .x = info.x, .y = info.y });
    }
    for (0..regions.len) |first| {
        for (first + 1..regions.len) |second| {
            const real = bounds[second].center() - bounds[first].center();
            const shift: Vector = .{ @floatFromInt(offsets[second].x - offsets[first].x), @floatFromInt(offsets[second].y - offsets[first].y) };
            const apart = real + shift;
            const needed = (bounds[first].size() + bounds[second].size()) * @as(Vector, @splat(0.5)) + @as(Vector, @splat(REGION_GAP));
            try testing.expect(@abs(apart[0]) >= needed[0] or @abs(apart[1]) >= needed[1]);
            const real_sides: [2]f32 = real;
            const apart_sides: [2]f32 = apart;
            const axis: usize = if (@abs(real_sides[0]) > @abs(real_sides[1])) 0 else 1;
            try testing.expectEqual(std.math.sign(real_sides[axis]), std.math.sign(apart_sides[axis]));
        }
    }
}

test "changing whether regions are compact gathers again, and compact ones are drawn larger" {
    var regions: Regions = .one(try regionNamed("Delve"));
    try testing.expect(regions.add(try regionNamed("Fountain")));
    try testing.expect(regions.add(try regionNamed("Querious")));
    var layout: Layout = .{ .is_compact = false };
    layout.build(regions, TEST_AREA);
    const spaced_scale = layout.fitted_scale;
    layout.is_compact = true;
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.fitted_scale > spaced_scale);
    layout.is_compact = false;
    layout.build(regions, TEST_AREA);
    try testing.expectEqual(spaced_scale, layout.fitted_scale);
}

test "spread regions fill the area with no more gates crossing, and stretch with it" {
    var regions: Regions = .one(try regionNamed("Cloud Ring"));
    try testing.expect(regions.add(try regionNamed("Fade")));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    const compact_crossing_count = crossingCount(&layout);
    const compact_first = layout.points[0];
    const spread = try testSpread(&layout);
    defer testing.allocator.destroy(spread);
    layout.spread = spread;
    layout.build(regions, TEST_AREA);
    try testing.expect(crossingCount(&layout) <= compact_crossing_count);

    for ([_]Rect{ TEST_AREA, WIDE_AREA }) |area| {
        layout.build(regions, area);
        var shown: Bounds = .{};
        for (layout.nodes[0..layout.node_count], spread.places[0..layout.node_count]) |node, place| {
            shown.include(.{ .x = node.x, .y = node.y });
            const room: Vector = .{ @floatFromInt(area.width() - 2 * MARGIN), @floatFromInt(area.height() - 2 * MARGIN) };
            const corner: Vector = .{ @floatFromInt(area.left + MARGIN), @floatFromInt(area.top + MARGIN) };
            try testing.expect(lengthOf(vectorOf(node) - corner - place * room) < 2);
        }
        try testing.expect(@as(f32, @floatFromInt(shown.width())) > 0.8 * @as(f32, @floatFromInt(area.width())));
        try testing.expect(@as(f32, @floatFromInt(shown.height())) > 0.8 * @as(f32, @floatFromInt(area.height())));
    }

    layout.spread = null;
    layout.build(regions, TEST_AREA);
    try testing.expectEqual(compact_first, layout.points[0]);
}

test "a spread map's exits point clear of their system's gates and of each other" {
    var regions: Regions = .one(try regionNamed("Cloud Ring"));
    try testing.expect(regions.add(try regionNamed("Fade")));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    const spread = try testSpread(&layout);
    defer testing.allocator.destroy(spread);
    layout.spread = spread;
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.exit_count > 0);
    for (layout.exits[0..layout.exit_count], layout.exit_steps[0..layout.exit_count], 0..) |exit, step, index| {
        const from = vectorOfPoint(layout.points[exit.from_index.toInt()]);
        for (layout.edges[0..layout.edge_count]) |edge| {
            if (edge.first_index != exit.from_index and edge.second_index != exit.from_index) continue;
            const other = if (edge.first_index == exit.from_index) edge.second_index else edge.first_index;
            const way = unitOr(vectorOfPoint(layout.points[other.toInt()]) - from, .{ 0, 0 });
            try testing.expect(@reduce(.Add, way * step) < 0.95);
        }
        for (layout.exits[0..index], layout.exit_steps[0..index]) |other, other_step| {
            if (other.from_index == exit.from_index) try testing.expect(@reduce(.Add, other_step * step) < 0.95);
        }
    }
}

test "a spread map names each region among its own systems" {
    var regions: Regions = .one(try regionNamed("Cloud Ring"));
    try testing.expect(regions.add(try regionNamed("Fade")));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    const spread = try testSpread(&layout);
    defer testing.allocator.destroy(spread);
    layout.spread = spread;
    layout.build(regions, TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    layout.placeRegionLabels(TEST_AREA, &.{}, &@as([MAX_GROUPS]i32, @splat(90)), 20);
    for (layout.region_labels[0..layout.group_count], layout.groupRegions()) |label, region| {
        const nearest = layout.nearestNode(label.?.center()).?;
        try testing.expectEqual(region, universe.systemInfo(layout.nodes[nearest.toInt()].system).region);
    }
}

test "a spread map leaves out a border piece's name rather than cover a system's" {
    var regions: Regions = .one(try regionNamed("Cloud Ring"));
    try testing.expect(regions.add(try regionNamed("Fade")));
    var layout: Layout = .{ .border = .{ .jumps = 2 } };
    layout.build(regions, TEST_AREA);
    const spread = try testSpread(&layout);
    defer testing.allocator.destroy(spread);
    layout.spread = spread;
    layout.build(regions, TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    layout.placeRegionLabels(TEST_AREA, &.{}, &@as([MAX_GROUPS]i32, @splat(90)), 20);
    var shown_count: usize = 0;
    for (layout.region_labels[regions.count..layout.group_count]) |region_label| {
        const label = region_label orelse continue;
        shown_count += 1;
        for (layout.nodes[0..layout.node_count]) |node| {
            if (node.label) |name| try testing.expect(!label.overlaps(name));
        }
    }
    try testing.expect(shown_count > 0);
}

test "a spread's key is the same whichever region was picked first, and changes with the border" {
    const first = try regionNamed("Cloud Ring");
    const second = try regionNamed("Fade");
    var regions: Regions = .one(first);
    try testing.expect(regions.add(second));
    var reversed: Regions = .one(second);
    try testing.expect(reversed.add(first));
    const key = Layout.spreadKey(&regions, &.{});
    try testing.expectEqual(key, Layout.spreadKey(&reversed, &.{}));
    try testing.expect(key != Layout.spreadKey(&regions, &.{ .jumps = 1 }));
}

test "a spread's key changes only with the peered systems just past its regions, whatever order they were peered in" {
    const regions: Regions = .one(try regionNamed("Delve"));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    const first = layout.exits[0].destination;
    const second = for (layout.exits[1..layout.exit_count]) |exit| {
        if (exit.destination != first) break exit.destination;
    } else return error.TestExpectedExit;

    const key = Layout.spreadKey(&regions, &.{});
    var elsewhere: Border = .{};
    elsewhere.addPeered(universe.findSystem("Jita").?);
    try testing.expectEqual(key, Layout.spreadKey(&regions, &elsewhere));

    var peered: Border = .{};
    for ([_]SystemIndex{ first, second }) |system| peered.addPeered(system);
    var reversed: Border = .{};
    for ([_]SystemIndex{ second, first }) |system| reversed.addPeered(system);
    try testing.expect(key != Layout.spreadKey(&regions, &peered));
    try testing.expectEqual(Layout.spreadKey(&regions, &peered), Layout.spreadKey(&regions, &reversed));
}

test "a spread map's border systems are spread too, beside the regions" {
    var regions: Regions = .one(try regionNamed("Cloud Ring"));
    try testing.expect(regions.add(try regionNamed("Fade")));
    var layout: Layout = .{ .border = .{ .jumps = 1 } };
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.border_start < layout.node_count);
    const spread = try testSpread(&layout);
    defer testing.allocator.destroy(spread);
    layout.spread = spread;
    layout.build(regions, TEST_AREA);
    for (layout.nodes[0..layout.node_count]) |node| try testing.expect(TEST_AREA.containsPoint(.{ .x = node.x, .y = node.y }));
}

test "dividers keep clear of the regions either side, crossing none of their own gates, whether or not they're compact" {
    const sets = [_][]const []const u8{
        &.{ "Scalding Pass", "Insmother", "Immensea", "Detorid" },
        &.{ "The Forge", "Lonetrek", "The Citadel", "Domain" },
        &.{ "Delve", "Querious" },
    };
    for (sets) |names| {
        var regions: Regions = .one(try regionNamed(names[0]));
        for (names[1..]) |name| _ = regions.add(try regionNamed(name));
        for ([_]bool{ true, false }) |is_compact| {
            var layout: Layout = .{ .is_compact = is_compact, .has_dividers = true };
            layout.build(regions, ROOMY_AREA);
            try expectClearDividers(&layout, 40 * layout.fitted_scale);
        }
    }
}

test "a spread map's dividers keep clear of its systems and its regions' own gates, and stretch with them" {
    var regions: Regions = .one(try regionNamed("Cloud Ring"));
    try testing.expect(regions.add(try regionNamed("Fade")));
    var layout: Layout = .{ .has_dividers = true, .border = .{ .jumps = 1 } };
    layout.build(regions, TEST_AREA);
    const spread = try testSpread(&layout);
    defer testing.allocator.destroy(spread);
    layout.spread = spread;
    layout.build(regions, TEST_AREA);
    const traced = layout.dividers;
    for ([_]Rect{ TEST_AREA, WIDE_AREA }) |area| {
        layout.build(regions, area);
        try testing.expectEqualSlices(Vector, traced.points[0..traced.point_count], layout.dividers.points[0..layout.dividers.point_count]);
        try expectClearDividers(&layout, 10);
    }

    layout.spread = null;
    layout.build(regions, TEST_AREA);
    try expectClearDividers(&layout, 10 * layout.fitted_scale);
}

test "a border piece is on the side of the region it sits beside, and dividers keep clear of it" {
    var regions: Regions = .one(try regionNamed("Delve"));
    _ = regions.add(try regionNamed("Fountain"));
    _ = regions.add(try regionNamed("Querious"));
    var layout: Layout = .{ .has_dividers = true, .border = .{ .jumps = 2 } };
    layout.build(regions, ROOMY_AREA);
    try testing.expect(layout.group_count > regions.count);
    for (layout.group_slots[0..layout.group_count]) |slot| try testing.expect(slot < regions.count);
    var pieces = layout.dividerPieces();
    while (pieces.next()) |piece| {
        for (layout.nodes[0..layout.node_count]) |node| {
            try testing.expect(geometry.distanceToSegment(vectorOf(node), piece.from, piece.to) > 10 * layout.fitted_scale);
        }
    }
}

test "dividers keep their shape as the map zooms, and one region or the setting off has none" {
    var regions: Regions = .one(try regionNamed("Delve"));
    var layout: Layout = .{ .has_dividers = true };
    layout.build(regions, TEST_AREA);
    var lone_pieces = layout.dividerPieces();
    try testing.expectEqual(null, lone_pieces.next());

    _ = regions.add(try regionNamed("Querious"));
    layout.build(regions, TEST_AREA);
    const traced = layout.dividers;
    layout.view = .{ .zoom = 4, .pan_x = 50 };
    layout.build(regions, TEST_AREA);
    try testing.expectEqualSlices(Vector, traced.points[0..traced.point_count], layout.dividers.points[0..layout.dividers.point_count]);
    layout.has_dividers = false;
    var hidden_pieces = layout.dividerPieces();
    try testing.expectEqual(null, hidden_pieces.next());
}

test "with dividers, no system's name lies over one" {
    var regions: Regions = .one(try regionNamed("Scalding Pass"));
    for ([_][]const u8{ "Insmother", "Immensea", "Detorid" }) |name| _ = regions.add(try regionNamed(name));
    var layout: Layout = .{ .has_dividers = true };
    layout.build(regions, TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    var label_count: usize = 0;
    for (layout.nodes[0..layout.node_count]) |node| {
        const label = node.label orelse continue;
        label_count += 1;
        var pieces = layout.dividerPieces();
        while (pieces.next()) |piece| try testing.expect(!segmentCrosses(label, pixelAt(piece.from), pixelAt(piece.to)));
    }
    try testing.expect(label_count > 0);
}

test "with dividers, each region's name lies on its own side of them" {
    var regions: Regions = .one(try regionNamed("Scalding Pass"));
    for ([_][]const u8{ "Insmother", "Immensea", "Detorid" }) |name| _ = regions.add(try regionNamed(name));
    var layout: Layout = .{ .has_dividers = true };
    layout.build(regions, TEST_AREA);
    layout.placeRegionLabels(TEST_AREA, &.{}, &@as([MAX_GROUPS]i32, @splat(90)), 20);
    for (layout.region_labels[0..layout.group_count], 0..) |label, group| try testing.expect(layout.isOnOwnSide(label.?, group));
}

test "a gate between two regions shown is an edge rather than an exit" {
    const dodixie = universe.findSystem("Dodixie").?;
    const meves = universe.findSystem("Meves").?;
    var regions: Regions = .one(universe.systemInfo(dodixie).region);
    try testing.expect(regions.add(universe.systemInfo(meves).region));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    for (layout.exits[0..layout.exit_count]) |exit| try testing.expect(exit.destination != meves);
    const dodixie_index = layout.nodeOf(dodixie).?;
    const meves_index = layout.nodeOf(meves).?;
    var has_edge = false;
    for (layout.edges[0..layout.edge_count]) |edge| {
        const joins = (edge.first_index == dodixie_index and edge.second_index == meves_index) or (edge.first_index == meves_index and edge.second_index == dodixie_index);
        if (!joins) continue;
        try testing.expectEqual(GateKind.between_regions, edge.kind);
        has_edge = true;
    }
    try testing.expect(has_edge);
}

test "every region's border systems at the most jumps show, with every gate among them, and no exits from them" {
    var layout: Layout = .{ .border = .{ .jumps = MAX_BORDER_JUMPS } };
    for (0..universe.REGION_COUNT) |index| {
        const region: RegionIndex = .fromInt(index);
        layout.build(.one(region), TEST_AREA);
        var starts: [universe.MAX_REGION_SYSTEMS]SystemIndex = undefined;
        var start_count: usize = 0;
        for (0..universe.SYSTEM_COUNT) |system_index| {
            if (universe.systemInfo(.fromInt(system_index)).region != region) continue;
            starts[start_count] = .fromInt(system_index);
            start_count += 1;
        }
        var distances: universe.Distances = undefined;
        universe.measureDistancesFrom(starts[0..start_count], MAX_BORDER_JUMPS, &.empty, &distances);
        var reached_count: usize = 0;
        for (distances) |distance| {
            if (distance != 0 and distance != universe.UNREACHED) reached_count += 1;
        }
        try testing.expectEqual(start_count, layout.border_start);
        try testing.expectEqual(reached_count, layout.node_count - layout.border_start);

        var gate_count: usize = 0;
        for (layout.nodes[0..layout.node_count]) |node| {
            var links = universe.neighbours(node.system);
            while (links.next()) |neighbour| {
                if (layout.nodeOf(neighbour) != null) gate_count += 1;
            }
        }
        try testing.expectEqual(gate_count / 2, layout.edge_count);
        for (layout.exits[0..layout.exit_count]) |exit| try testing.expect(!layout.isBorder(exit.from_index));
    }
}

test "a border system is joined to the region shown by its gate, and kept clear of its systems" {
    const dodixie = universe.findSystem("Dodixie").?;
    const meves = universe.findSystem("Meves").?;
    var layout: Layout = .{ .border = .{ .jumps = 1 } };
    layout.build(.one(universe.systemInfo(dodixie).region), TEST_AREA);
    const meves_index = layout.nodeOf(meves).?;
    try testing.expect(layout.isBorder(meves_index));
    try testing.expectEqual(GateKind.between_regions, layout.edgeBetween(layout.nodeOf(dodixie).?, meves_index).?.kind);
    for (layout.exits[0..layout.exit_count]) |exit| try testing.expect(exit.destination != meves);

    const group = layout.node_groups[meves_index.toInt()];
    try testing.expect(group >= layout.regions.count);
    const border = layout.region_bounds[group];
    for (layout.points[0..layout.border_start]) |point| try testing.expect(isClearOf(border, .{ .min_x = point.x, .min_y = point.y, .max_x = point.x, .max_y = point.y }));
}

test "a region's border systems sit near the gates into them, rather than where their regions lie in New Eden" {
    var layout: Layout = .{ .border = .{ .jumps = 1 } };
    layout.build(.one(try regionNamed("Delve")), TEST_AREA);
    var crossing_count: usize = 0;
    for (layout.edges[0..layout.edge_count]) |edge| {
        if (edge.kind != .between_regions) continue;
        const apart = vectorOfPoint(layout.points[edge.first_index.toInt()]) - vectorOfPoint(layout.points[edge.second_index.toInt()]);
        try testing.expect(lengthOf(apart) < 3 * BORDER_REACH);
        crossing_count += 1;
    }
    try testing.expect(crossing_count > 0);
}

test "a border piece between several regions sits beside its gate rather than past the next region" {
    var regions: Regions = .one(try regionNamed("Delve"));
    try testing.expect(regions.add(try regionNamed("Fountain")));
    try testing.expect(regions.add(try regionNamed("Querious")));
    var layout: Layout = .{ .border = .{ .jumps = 2 } };
    layout.build(regions, TEST_AREA);
    var crossing_count: usize = 0;
    for (layout.edges[0..layout.edge_count]) |edge| {
        if (layout.isBorder(edge.first_index) == layout.isBorder(edge.second_index)) continue;
        const apart = vectorOfPoint(layout.points[edge.first_index.toInt()]) - vectorOfPoint(layout.points[edge.second_index.toInt()]);
        try testing.expect(lengthOf(apart) < 4 * BORDER_REACH);
        crossing_count += 1;
    }
    try testing.expect(crossing_count > 0);
}

test "border groups clear the systems placed before them, and each other" {
    var layout: Layout = .{ .border = .{ .jumps = MAX_BORDER_JUMPS } };
    for (0..universe.REGION_COUNT) |index| {
        layout.build(.one(.fromInt(index)), TEST_AREA);
        var placed_count = layout.border_start;
        for (layout.regions.count..layout.group_count) |group| {
            const border = layout.region_bounds[group];
            for (layout.points[0..placed_count]) |point| try testing.expect(isClearOf(border, .{ .min_x = point.x, .min_y = point.y, .max_x = point.x, .max_y = point.y }));
            for (layout.region_bounds[layout.regions.count..group]) |placed| try testing.expect(isClearOf(border, placed));
            // Each group's nodes follow the last's.
            while (placed_count < layout.node_count and layout.node_groups[placed_count] == group) placed_count += 1;
        }
    }
}

test "the systems of the regions shown are named before their border systems" {
    var layout: Layout = .{ .border = .{ .jumps = 2 } };
    layout.build(.one(try regionNamed("Delve")), TEST_AREA);
    try testing.expect(layout.node_count > layout.border_start);
    for (layout.label_order[0..layout.border_start]) |node_index| try testing.expect(!layout.isBorder(node_index));
}

test "changing the border jumps gathers again, and none shows only the regions" {
    var layout: Layout = .{ .border = .{ .jumps = 2 } };
    const regions: Regions = .one(try regionNamed("Delve"));
    layout.build(regions, TEST_AREA);
    const border_count = layout.node_count - layout.border_start;
    layout.border.jumps = 3;
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.node_count - layout.border_start > border_count);
    layout.border.jumps = 0;
    layout.build(regions, TEST_AREA);
    try testing.expectEqual(layout.border_start, layout.node_count);
    try testing.expectEqual(1, layout.group_count);
}

test "a peered system shows what lies up to the most jumps past the region through it alone" {
    const regions: Regions = .one(try regionNamed("Delve"));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    const peered = layout.exits[0].destination;
    try testing.expect(layout.regions.isJustPast(peered));
    layout.border.addPeered(peered);
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.isBorder(layout.nodeOf(peered).?));

    var shown: universe.SystemSet = .empty;
    for (layout.nodes[0..layout.border_start]) |node| shown.set(node.system.toInt());
    var through: universe.Distances = undefined;
    universe.measureDistancesFrom(&.{peered}, MAX_BORDER_JUMPS - 1, &shown, &through);
    var reached_count: usize = 0;
    for (through) |distance| reached_count += @intFromBool(distance != universe.UNREACHED);
    try testing.expectEqual(reached_count, layout.node_count - layout.border_start);
    for (layout.nodes[layout.border_start..layout.node_count]) |node| try testing.expect(through[node.system.toInt()] != universe.UNREACHED);
}

test "a peered system that isn't just past the regions shows nothing, and unpeering gathers again" {
    const regions: Regions = .one(try regionNamed("Delve"));
    var layout: Layout = .{};
    layout.border.addPeered(universe.findSystem("Jita").?);
    layout.build(regions, TEST_AREA);
    try testing.expectEqual(layout.border_start, layout.node_count);

    layout.border.peered_count = 0;
    layout.border.addPeered(layout.exits[0].destination);
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.node_count > layout.border_start);
    layout.border.peered_count = 0;
    layout.build(regions, TEST_AREA);
    try testing.expectEqual(layout.border_start, layout.node_count);
}

test "a lone region with border systems names every group" {
    const region_widths: [MAX_GROUPS]i32 = @splat(60);
    var layout: Layout = .{ .border = .{ .jumps = 1 } };
    layout.build(.one(try regionNamed("Delve")), TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    layout.placeRegionLabels(TEST_AREA, &.{}, &region_widths, TEST_LINE_HEIGHT);
    try testing.expect(layout.group_count > 1);
    for (layout.region_labels[0..layout.group_count]) |region_label| try testing.expect(region_label != null);
}

test "a gate with nothing in its way stays straight" {
    const layout = layoutWithGate(100, &.{.{ .x = 50, .y = 40 }});
    try testing.expectEqual([2]f32{ 0, 0 }, layout.bendsAround(.fromInt(0), .fromInt(1), 8, 0));
}

test "a gate bends around a system in its way, by no more than it must" {
    const layout = layoutWithGate(100, &.{.{ .x = 50, .y = 0 }});
    const bends = layout.bendsAround(.fromInt(0), .fromInt(1), 8, 0);
    // The curve's middle is half its bend off the line, so 0.16 of 100 puts it 8 away.
    try testing.expect(@abs(strayAt(bends, 0.5)) * 100 >= 7.99);
    try testing.expect(@max(@abs(bends[0]), @abs(bends[1])) <= 0.16 + 2 * BEND_STEP);
}

test "a gate bent around one system keeps off another that was clear of its straight line" {
    // The two at the sides are clear of the line, but each is where a bow round the middle one would go.
    const others = [_]MapPoint{ .{ .x = 100, .y = 0 }, .{ .x = 100, .y = 12 }, .{ .x = 100, .y = -12 } };
    const layout = layoutWithGate(200, &others);
    const bends = layout.bendsAround(.fromInt(0), .fromInt(1), 8, 0);
    for (others) |other| {
        const side: f32 = @floatFromInt(-other.y);
        try testing.expect(@abs(strayAt(bends, 0.5) * 200 - side) >= 7.99);
    }
}

test "no gate between two neighbouring regions runs through a system it doesn't join" {
    const area: Rect = .{ .left = 0, .top = 0, .right = 1040, .bottom = 840 };
    var layout: Layout = .{};
    var is_checked: [universe.REGION_COUNT][universe.REGION_COUNT]bool = @splat(@splat(false));
    for (0..universe.SYSTEM_COUNT) |system_index| {
        const system: SystemIndex = .fromInt(system_index);
        const region = universe.systemInfo(system).region;
        var links = universe.neighbours(system);
        while (links.next()) |neighbour| {
            const other = universe.systemInfo(neighbour).region;
            if (other.toInt() <= region.toInt() or is_checked[region.toInt()][other.toInt()]) continue;
            is_checked[region.toInt()][other.toInt()] = true;
            var regions: Regions = .one(region);
            try testing.expect(regions.add(other));
            for ([_]bool{ true, false }) |is_compact| {
                layout.is_compact = is_compact;
                layout.build(regions, area);
                for (layout.edges[0..layout.edge_count]) |edge| try testing.expect(distanceToNearest(&layout, edge) > 3.5);
            }
        }
    }
}

test "an Ansiblex arc with nothing in its way keeps its usual bow" {
    const layout = layoutWithGate(100, &.{.{ .x = 50, .y = 40 }});
    try testing.expectEqual(bendsOf(BRIDGE_BEND_STEPS, BRIDGE_BEND_STEPS), layout.bendsAround(.fromInt(0), .fromInt(1), 8, BRIDGE_BEND_STEPS));
}

test "an Ansiblex arc bows the other way when that's the least change that clears a system" {
    // The usual bow's middle would run through the first, and one bent a little more through the second.
    const layout = layoutWithGate(100, &.{ .{ .x = 50, .y = -10 }, .{ .x = 50, .y = -20 } });
    const bends = layout.bendsAround(.fromInt(0), .fromInt(1), 8, BRIDGE_BEND_STEPS);
    try testing.expectEqual(bendsOf(-BRIDGE_BEND_STEPS, -BRIDGE_BEND_STEPS), bends);
}

test "one Ansiblex gate each way makes a single arc, and one with an end not shown makes none" {
    const jita = universe.findSystem("Jita").?;
    const obe = universe.findSystem("Obe").?;
    const amarr = universe.findSystem("Amarr").?;
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    layout.setBridges(&.{ .{ .from = jita, .to = obe }, .{ .from = jita, .to = amarr }, .{ .from = obe, .to = jita } });
    try testing.expectEqual(2, layout.bridge_count);
    try testing.expectEqual(layout.bridges[0], layout.bridges[1]);
    layout.build(.one(try regionNamed("Domain")), TEST_AREA);
    try testing.expectEqual(0, layout.bridge_count);
}

test "a route's jump follows an Ansiblex arc either way round, and runs straight with none" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("Insmother")), TEST_AREA);
    const from = universe.findSystem("RERZ-L").?;
    const to = universe.findSystem("1TG7-W").?;
    const from_index = layout.nodeOf(from).?;
    const to_index = layout.nodeOf(to).?;
    var there_buffer: [CURVE_SEGMENTS + 1]geometry.Point = undefined;
    var back_buffer: [CURVE_SEGMENTS + 1]geometry.Point = undefined;
    try testing.expectEqual(2, layout.jumpPoints(from_index, to_index, &there_buffer).len);

    layout.setBridges(&.{.{ .from = from, .to = to }});
    const there = layout.jumpPoints(from_index, to_index, &there_buffer);
    try testing.expectEqualSlices(geometry.Point, there, layout.jumpPoints(to_index, from_index, &back_buffer));
    try testing.expectEqual(CURVE_SEGMENTS + 1, there.len);
    const middle = layout.bridgePlace(layout.bridges[0], 0.5);
    try testing.expectApproxEqAbs(middle[0], @as(f32, @floatFromInt(there[CURVE_SEGMENTS / 2].x)), 0.5);
    try testing.expectApproxEqAbs(middle[1], @as(f32, @floatFromInt(there[CURVE_SEGMENTS / 2].y)), 0.5);
}

test "an Ansiblex arc bends again when the map's fit changes" {
    var layout: Layout = .{};
    const regions: Regions = .one(try regionNamed("Insmother"));
    const bridges = [_]evestars.Bridge{.{ .from = universe.findSystem("RERZ-L").?, .to = universe.findSystem("1TG7-W").? }};
    layout.build(regions, TEST_AREA);
    layout.setBridges(&bridges);
    const small_bends = layout.bridges[0].bends;
    layout.build(regions, ROOMY_AREA);
    var fresh: Layout = .{};
    fresh.build(regions, ROOMY_AREA);
    fresh.setBridges(&bridges);
    try testing.expectEqual(fresh.bridges[0], layout.bridges[0]);
    try testing.expect(!std.meta.eql(small_bends, layout.bridges[0].bends));
}

test "a gate keeps its bends as the map zooms" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("Everyshore")), TEST_AREA);
    var bends: [MAX_EDGES][2]f32 = undefined;
    var has_bent = false;
    for (layout.edges[0..layout.edge_count], bends[0..layout.edge_count]) |edge, *before| {
        before.* = edge.bends;
        if (edge.bends[0] != 0 or edge.bends[1] != 0) has_bent = true;
    }
    try testing.expect(has_bent);
    layout.view = (View{}).zoomedAt(TEST_AREA, 100, 100, 4);
    layout.build(layout.regions, TEST_AREA);
    for (layout.edges[0..layout.edge_count], bends[0..layout.edge_count]) |edge, before| try testing.expectEqual(before, edge.bends);
}

test "a segment crosses a box it passes through, and not one it misses" {
    const box: Rect = .{ .left = 10, .top = 10, .right = 20, .bottom = 20 };
    try testing.expect(segmentCrosses(box, .{ .x = 0, .y = 15 }, .{ .x = 30, .y = 15 }));
    try testing.expect(segmentCrosses(box, .{ .x = 12, .y = 12 }, .{ .x = 14, .y = 14 }));
    try testing.expect(!segmentCrosses(box, .{ .x = 0, .y = 0 }, .{ .x = 30, .y = 5 }));
    try testing.expect(segmentCrosses(box, .{ .x = 0, .y = 30 }, .{ .x = 30, .y = 0 }));
    try testing.expect(!segmentCrosses(box, .{ .x = 0, .y = 15 }, .{ .x = 5, .y = 15 }));
}

test "region names stay inside the area and clear of each other, and a lone region has none" {
    const region_widths: [MAX_REGIONS]i32 = @splat(90);
    var regions: Regions = .one(try regionNamed("Delve"));
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    layout.placeRegionLabels(TEST_AREA, &.{}, &region_widths, 24);
    try testing.expect(layout.region_labels[0] == null);

    try testing.expect(regions.add(try regionNamed("Fountain")));
    try testing.expect(regions.add(try regionNamed("Querious")));
    layout.build(regions, TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    layout.placeRegionLabels(TEST_AREA, &.{}, &region_widths, 24);
    for (layout.region_labels[0..regions.count], 0..) |region_label, index| {
        const label = region_label.?;
        try testing.expect(TEST_AREA.contains(label));
        for (layout.region_labels[index + 1 .. regions.count]) |other| try testing.expect(!label.overlaps(other.?));
        for (layout.nodes[0..layout.node_count]) |node| {
            if (node.label) |name| try testing.expect(!label.overlaps(name));
        }
    }
}

test "the four largest regions together fit the arrays and the area" {
    var sizes: [universe.REGION_COUNT]usize = @splat(0);
    for (0..universe.SYSTEM_COUNT) |index| sizes[universe.systemInfo(.fromInt(index)).region.toInt()] += 1;
    var regions: Regions = .{};
    for (0..MAX_REGIONS) |_| {
        var largest: RegionIndex = .fromInt(0);
        for (sizes, 0..) |count, index| {
            if (count > sizes[largest.toInt()] and !regions.contains(.fromInt(index))) largest = .fromInt(index);
        }
        try testing.expect(regions.add(largest));
        sizes[largest.toInt()] = 0;
    }
    var layout: Layout = .{};
    layout.build(regions, TEST_AREA);
    for (layout.nodes[0..layout.node_count]) |node| {
        try testing.expect(node.x >= TEST_AREA.left and node.x < TEST_AREA.right);
        try testing.expect(node.y >= TEST_AREA.top and node.y < TEST_AREA.bottom);
    }
}

test "toggling a region adds it and takes it out, but never the last one" {
    var regions: Regions = .one(.fromInt(0));
    try testing.expectEqual(Toggle.last, regions.toggle(.fromInt(0)));
    try testing.expectEqual(Toggle.added, regions.toggle(.fromInt(1)));
    try testing.expectEqual(Toggle.added, regions.toggle(.fromInt(2)));
    try testing.expectEqual(Toggle.removed, regions.toggle(.fromInt(1)));
    try testing.expectEqualSlices(RegionIndex, &.{ .fromInt(0), .fromInt(2) }, regions.slice());
}

test "toggling a region into a full set drops the earliest pick" {
    var regions: Regions = .one(.fromInt(0));
    for (1..MAX_REGIONS) |region| _ = regions.toggle(.fromInt(region));
    try testing.expectEqual(Toggle{ .replaced = .fromInt(0) }, regions.toggle(.fromInt(9)));
    try testing.expectEqualSlices(RegionIndex, &.{ .fromInt(1), .fromInt(2), .fromInt(3), .fromInt(9) }, regions.slice());
}

test "placed labels never overlap each other or a marker, and stay inside the area" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("Domain")), TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);

    var placed_count: usize = 0;
    for (layout.nodes[0..layout.node_count], 0..) |node, index| {
        const label = node.label orelse continue;
        placed_count += 1;
        try testing.expect(TEST_AREA.contains(label));
        for (layout.nodes[0..layout.node_count], 0..) |other, other_index| {
            try testing.expect(!label.overlaps(markerBox(other.x, other.y)));
            if (other_index != index) {
                if (other.label) |other_label| try testing.expect(!label.overlaps(other_label));
            }
        }
    }
    // The tightest region: most names still fit, and hover covers the rest.
    try testing.expect(placed_count * 2 > layout.node_count);
}

test "a label sits at the clearance it's given" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), ROOMY_AREA);
    const first = &layout.nodes[layout.label_order[0].toInt()];
    layout.placeLabels(ROOMY_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, 20);
    try testing.expectEqual(first.y + 20, first.label.?.top);
}

test "a label's shape gives it more lines and more room from its system" {
    var layout: Layout = .{};
    const shapes: [MAX_NODES]LabelShape = @splat(.{ .line_count = 2, .clearance = 30 });
    layout.build(.one(try regionNamed("The Forge")), ROOMY_AREA);
    const first = &layout.nodes[layout.label_order[0].toInt()];
    layout.placeLabels(ROOMY_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS, .node_shapes = &shapes }, TEST_LINE_HEIGHT, 20);
    const label = first.label.?;
    try testing.expectEqual(first.y + 30, label.top);
    try testing.expectEqual(2 * TEST_LINE_HEIGHT, label.height());
}

test "a label keeps clear of what covers the map" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), ROOMY_AREA);
    const first = &layout.nodes[layout.label_order[0].toInt()];
    layout.placeLabels(ROOMY_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, 20);
    const first_spot = first.label.?;
    layout.placeLabels(ROOMY_AREA, &.{first_spot}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, 20);
    try testing.expect(!first.label.?.overlaps(first_spot));
}

test "edgeBetween finds a gate either way round, and none between systems it doesn't join" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const jita = layout.nodeOf(universe.findSystem("Jita").?).?;
    const perimeter = layout.nodeOf(universe.findSystem("Perimeter").?).?;
    const urlen = layout.nodeOf(universe.findSystem("Urlen").?).?;
    try testing.expect(layout.edgeBetween(jita, perimeter) != null);
    try testing.expect(layout.edgeBetween(perimeter, jita) != null);
    try testing.expect(layout.edgeBetween(jita, urlen) == null);
}

test "Range View shows what's in reach around its middle, inside the ship's ring, with no exits" {
    const layout = try rangeLayout("1DQ1-A", .titan);
    const reach = layout.shownReach().?;
    try testing.expectEqual(reach.count + 1, layout.node_count);
    try testing.expectEqual(0, layout.exit_count);
    try testing.expect(layout.edge_count > 0);
    const center = TEST_AREA.center();
    const middle = layout.nodes[layout.nodeOf(reach.origin).?.toInt()];
    try testing.expect(@abs(middle.x - center.x) <= 1 and @abs(middle.y - center.y) <= 1);
    const edge = layout.rings[layout.ring_count - 1];
    const radius: i32 = @intFromFloat(edge.radius);
    try testing.expect(edge.is_range);
    try testing.expect(TEST_AREA.contains(.{ .left = edge.x - radius, .top = edge.y - radius, .right = edge.x + radius, .bottom = edge.y + radius }));
    for (layout.nodes[0..layout.node_count]) |node| {
        const distance = @sqrt(@as(f32, @floatFromInt(distanceSquared(node.x, node.y, edge.x, edge.y))));
        try testing.expect(distance <= edge.radius + 1);
    }
}

test "opening Range View, moving it and closing it each gather again" {
    const forge = try regionNamed("The Forge");
    var layout: Layout = .{};
    layout.build(.one(forge), TEST_AREA);
    const region_count = layout.node_count;
    try testing.expectEqual(0, layout.ring_count);
    const origin = universe.findSystem("1DQ1-A").?;
    for ([_]jump_range.Ship{ .titan, .black_ops }) |ship| {
        layout.system_map = .{ .range = .measure(origin, ship) };
        layout.build(.one(forge), TEST_AREA);
        try testing.expectEqual(layout.shownReach().?.count + 1, layout.node_count);
    }
    try testing.expectEqual(null, layout.nodeOf(universe.findSystem("Jita").?));
    layout.system_map = null;
    layout.build(.one(forge), TEST_AREA);
    try testing.expectEqual(region_count, layout.node_count);
    try testing.expectEqual(0, layout.ring_count);
}

test "Range View drops the dividers of the regions shown before it" {
    var regions: Regions = .one(try regionNamed("Delve"));
    try testing.expect(regions.add(try regionNamed("Querious")));
    var layout: Layout = .{ .has_dividers = true };
    layout.build(regions, TEST_AREA);
    try testing.expect(layout.dividers.line_count > 0);
    layout.system_map = .{ .range = .measure(universe.findSystem("1DQ1-A").?, .titan) };
    layout.build(regions, TEST_AREA);
    try testing.expectEqual(0, layout.dividers.line_count);
}

test "the most crowded Range View fits its arrays, and names its middle and rings clear of each other" {
    var layout = try rangeLayout("W-KXEX", .jump_freighter);
    const reach = layout.shownReach().?;
    try testing.expectEqual(reach.count + 1, layout.node_count);
    const ring_widths: [MAX_RINGS]i32 = @splat(TEST_LABEL_WIDTH);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .rings = &ring_widths }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    try testing.expect(layout.nodes[layout.nodeOf(reach.origin).?.toInt()].label != null);
    for (layout.rings[0..layout.ring_count]) |ring| {
        const ring_label = ring.label orelse return error.TestExpectedLabel;
        for (layout.nodes[0..layout.node_count]) |node| {
            if (node.label) |label| try testing.expect(!label.overlaps(ring_label));
        }
    }
}

test "Jump Tree puts each system in the row for its jumps, filling the area, with no exits" {
    const layout = try treeLayout("C-J6MT", 2);
    const tree = layout.shownTree().?;
    try testing.expectEqual(tree.slice().len, layout.node_count);
    try testing.expectEqual(0, layout.exit_count);
    try testing.expectEqual(0, layout.ring_count);
    try testing.expectEqual(3, layout.jump_row_count);
    try testing.expect(@abs(layout.jump_rows[0].top - TEST_AREA.top) <= 1);
    try testing.expect(@abs(layout.jump_rows[2].bottom - TEST_AREA.bottom) <= 1);
    var distances: universe.Distances = undefined;
    universe.measureDistances(tree.origin, 2, &distances);
    for (layout.nodes[0..layout.node_count]) |node| {
        const row = layout.jump_rows[distances[node.system.toInt()]];
        try testing.expect(node.y > row.top and node.y < row.bottom);
        try testing.expect(node.x > TEST_AREA.left and node.x < TEST_AREA.right);
    }
}

test "Jump Tree is spaced anew for another area, but not for a pan" {
    var layout = try treeLayout("Jita", 3);
    const points = layout.points;
    layout.view.pan_x = 40;
    layout.build(layout.regions, TEST_AREA);
    try testing.expectEqualSlices(MapPoint, points[0..layout.node_count], layout.points[0..layout.node_count]);
    layout.build(layout.regions, .{ .left = 0, .top = 20, .right = 1200, .bottom = 900 });
    try testing.expect(layout.points[1].y != points[1].y);
    layout.system_map = null;
    layout.build(layout.regions, TEST_AREA);
    try testing.expectEqual(0, layout.jump_row_count);
}

test "Jump Tree's rows are numbered at both ends, moving in past a card, and names keep clear of them" {
    var layout = try treeLayout("Jita", 3);
    const card: Rect = .{ .left = 0, .top = 20, .right = 100, .bottom = 200 };
    layout.placeLabels(TEST_AREA, &.{card}, TEST_TREE_SIZES, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    try testing.expect(layout.jump_rows[0].labels[0].?.left > card.right);
    try testing.expectEqual(TEST_AREA.left + ROW_LABEL_INSET, layout.jump_rows[3].labels[0].?.left);
    for (layout.jump_rows[0..layout.jump_row_count]) |row| {
        for (row.labels) |row_label| {
            const number = row_label orelse return error.TestExpectedLabel;
            try testing.expect(number.top >= row.top and number.bottom <= row.bottom);
            for (layout.nodes[0..layout.node_count]) |node| {
                if (node.label) |label| try testing.expect(!label.overlaps(number));
            }
        }
    }
}

test "Jump Tree names systems clear of their own gates, and beside them where it can" {
    var layout = try treeLayout("1DQ1-A", 3);
    layout.placeLabels(TEST_AREA, &.{}, TEST_TREE_SIZES, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    for (layout.nodes[0..layout.node_count], 0..) |node, index| {
        const label = node.label orelse return error.TestExpectedLabel;
        const gates: OwnGates = .{ .layout = &layout, .index = .fromInt(index) };
        try testing.expectEqual(0, gates.crossings(label));
    }
    const leaf = layout.nodes[layout.nodeOf(universe.findSystem("Y-OMTZ").?).?.toInt()];
    try testing.expect(leaf.label.?.left > leaf.x);
}

test "in Jump Tree a portal points clear of the gates as they're drawn there" {
    var layout = try treeLayout("Obe", 2);
    const obe = universe.findSystem("Obe").?;
    layout.setPortals(&.{ .{ .system = obe, .target = .{ .hub = .thera } }, .{ .system = obe, .target = .{ .system = universe.findSystem("Amarr").? } } });
    try testing.expectEqual(2, layout.portal_count);
    // Its own gates all lead down to the next row.
    for (layout.portal_steps[0..2]) |step| try testing.expect(step[1] < 0.5);
}

test "nodeAt finds a system within reach and nothing further off" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const node = layout.nodes[0];
    try testing.expectEqual(NodeIndex.fromInt(0), layout.nodeAt(node.x + 2, node.y - 2));
    try testing.expect(layout.nodeAt(TEST_AREA.left, TEST_AREA.top) == null);
}

test "regionNear gives the region of the system nearest the cursor, however far off" {
    var layout: Layout = .{};
    const forge = try regionNamed("The Forge");
    const domain = try regionNamed("Domain");
    layout.build(.one(forge), TEST_AREA);
    try testing.expectEqual(forge, layout.regionNear(TEST_AREA.left, TEST_AREA.top));
    var regions: Regions = .one(forge);
    _ = regions.add(domain);
    layout.build(regions, TEST_AREA);
    for (layout.nodes[0..layout.node_count]) |node| {
        try testing.expectEqual(universe.systemInfo(node.system).region, layout.regionNear(node.x, node.y));
    }
}

test "zooming keeps the map's point under the cursor" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const node = layout.nodes[0];
    layout.view = layout.view.zoomedAt(TEST_AREA, node.x, node.y, 2);
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    try testing.expect(@abs(layout.nodes[0].x - node.x) <= 1);
    try testing.expect(@abs(layout.nodes[0].y - node.y) <= 1);
}

test "the view stops at full fit and at its largest zoom" {
    try testing.expect((View{}).zoomedAt(TEST_AREA, 100, 100, 0.5).isFitted());
    try testing.expectEqual(MAX_ZOOM, (View{ .zoom = 7 }).zoomedAt(TEST_AREA, 100, 100, 4).zoom);
}

test "zooming back out to full fit keeps the map within half the area of its place" {
    const zoomed = (View{}).zoomedAt(TEST_AREA, 40, 60, 4);
    const fitted = zoomed.zoomedAt(TEST_AREA, 700, 500, 0.25);
    try testing.expect(fitted.isFitted());
    try testing.expect(@abs(fitted.pan_x) <= 380);
    try testing.expect(@abs(fitted.pan_y) <= 255);
}

test "panning reaches half the area at full fit, and more as the map zooms" {
    try testing.expectEqual(50, (View{}).panned(TEST_AREA, 50, 50).pan_x);
    try testing.expectEqual(-380, (View{}).panned(TEST_AREA, -9999, 0).pan_x);
    const zoomed: View = .{ .zoom = 2 };
    try testing.expectEqual(760, zoomed.panned(TEST_AREA, 9999, 0).pan_x);
}

test "a system zoomed off the area loses its label" {
    var layout: Layout = .{};
    layout.view = (View{}).zoomedAt(TEST_AREA, TEST_AREA.left, TEST_AREA.top, MAX_ZOOM);
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    layout.placeLabels(TEST_AREA, &.{}, .{ .nodes = &TEST_NODE_WIDTHS, .exits = &TEST_EXIT_WIDTHS }, TEST_LINE_HEIGHT, NODE_CLEARANCE);
    for (layout.nodes[0..layout.node_count]) |node| {
        if (!TEST_AREA.contains(.{ .left = node.x, .top = node.y, .right = node.x, .bottom = node.y })) try testing.expect(node.label == null);
    }
}

test "exitLabelAt finds an exit by its padded name, and not past it" {
    var layout: Layout = .{};
    layout.exits[0] = .{ .from_index = .fromInt(0), .destination = .fromInt(1), .region = .fromInt(0), .x = 0, .y = 0 };
    layout.exits[1] = .{
        .from_index = .fromInt(0),
        .destination = .fromInt(2),
        .region = .fromInt(0),
        .x = 0,
        .y = 0,
        .label = .{ .left = 10, .top = 10, .right = 50, .bottom = 20 },
    };
    layout.exit_count = 2;
    try testing.expectEqual(ExitIndex.fromInt(1), layout.exitLabelAt(10 - CHIP_PADDING_X, 20 + CHIP_PADDING_Y - 1));
    try testing.expectEqual(ExitIndex.fromInt(1), layout.exitLabelAt(50 + CHIP_PADDING_X - 1, 10 - CHIP_PADDING_Y));
    try testing.expect(layout.exitLabelAt(50 + CHIP_PADDING_X, 15) == null);
    try testing.expect(layout.exitLabelAt(30, 20 + CHIP_PADDING_Y) == null);
}

test "labelAt finds a system by its name, and not past the label" {
    var layout: Layout = .{};
    layout.nodes[0] = .{ .system = .fromInt(0), .x = 0, .y = 0 };
    layout.nodes[1] = .{ .system = .fromInt(1), .x = 0, .y = 0, .label = .{ .left = 10, .top = 10, .right = 50, .bottom = 20 } };
    layout.node_count = 2;
    try testing.expectEqual(NodeIndex.fromInt(1), layout.labelAt(10, 19));
    try testing.expect(layout.labelAt(50, 15) == null);
}

test "a portal points between its system's gates, once a hub, and only for a system shown" {
    var layout: Layout = .{};
    layout.build(.one(try regionNamed("The Forge")), TEST_AREA);
    const obe = universe.findSystem("Obe").?;
    layout.setPortals(&.{
        .{ .system = obe, .target = .{ .hub = .thera } },
        .{ .system = obe, .target = .{ .hub = .thera } },
        .{ .system = universe.findSystem("Amarr").?, .target = .{ .hub = .thera } },
    });
    try testing.expectEqual(1, layout.portal_count);
    const step = layout.portal_steps[0];
    const info = universe.systemInfo(obe);
    var links = universe.neighbours(obe);
    while (links.next()) |neighbour| {
        // Pointing at a gate would draw the stub over it.
        try testing.expect(@reduce(.Add, stepToward(info, universe.systemInfo(neighbour)) * step) < 0.95);
    }
    layout.build(.one(try regionNamed("Domain")), TEST_AREA);
    try testing.expectEqual(0, layout.portal_count);
}

test "the nearest item in reach is picked, and one past the hit radius isn't" {
    const Place = struct { x: i32, y: i32 };
    const places = [_]Place{ .{ .x = 0, .y = 0 }, .{ .x = 4, .y = 0 }, .{ .x = 100, .y = 100 } };
    try testing.expectEqual(1, nearestInReach(Place, &places, 3, 0));
    try testing.expectEqual(0, nearestInReach(Place, &places, -1, 0));
    try testing.expectEqual(null, nearestInReach(Place, &places, 100 + HIT_RADIUS + 1, 100));
}

test "an item far off a zoomed-in map is out of reach rather than an overflow" {
    const Place = struct { x: i32, y: i32 };
    const places = [_]Place{ .{ .x = 60_000, .y = -60_000 }, .{ .x = 5, .y = 5 } };
    try testing.expectEqual(1, nearestInReach(Place, &places, 4, 5));
}
